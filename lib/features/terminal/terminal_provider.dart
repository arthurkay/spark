import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:xterm/xterm.dart' as xterm;

import '../../core/api/opencode_client.dart';
import '../../core/api/providers.dart';
import '../../core/api/pty_ws.dart';
import '../../core/models/terminal.dart';
import '../../shared/utf8_chunker.dart';

class PtyConnectionState {
  const PtyConnectionState({
    this.session,
    this.connecting = false,
    this.connected = false,
    this.error,
  });

  final PtySession? session;
  final bool connecting;
  final bool connected;
  final String? error;

  PtyConnectionState copyWith({
    PtySession? session,
    bool? connecting,
    bool? connected,
    String? error,
  }) {
    return PtyConnectionState(
      session: session ?? this.session,
      connecting: connecting ?? this.connecting,
      connected: connected ?? this.connected,
      error: error,
    );
  }
}

/// Which terminal to open: the one for a chat session when [sessionId] is
/// set, otherwise a plain shell in [directory].
@immutable
class TerminalTarget {
  const TerminalTarget({this.directory, this.sessionId});

  final String? directory;
  final String? sessionId;

  @override
  bool operator ==(Object other) =>
      other is TerminalTarget &&
      other.directory == directory &&
      other.sessionId == sessionId;

  @override
  int get hashCode => Object.hash(directory, sessionId);
}

class PtyController extends ChangeNotifier {
  PtyController({
    required this.client,
    required this.directory,
    required this.terminal,
    this.sessionId,
  });

  final OpencodeClient client;
  final String? directory;

  /// The chat session this terminal belongs to. With one, the terminal comes
  /// from the server's persistent terminal service: it is shared with the
  /// session's other clients, and its agent can read it.
  final String? sessionId;
  final xterm.Terminal terminal;

  PtyConnectionState _state = const PtyConnectionState();
  PtyConnectionState get state => _state;

  /// Whether the shell was ended with [kill]; such a controller is discarded
  /// the next time a terminal opens (see [discardEndedTerminal]).
  bool get ended => _exited;

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _subscription;
  Timer? _reconnectTimer;
  Timer? _flushTimer;
  Timer? _resizeDebounce;
  final List<int> _pendingBytes = [];
  int _reconnectAttempts = 0;
  bool _disposed = false;
  bool _exited = false;

  static const _maxReconnectAttempts = 6;

  /// The session's running terminal if it has one (so the phone and the
  /// desktop share a shell), else a new session terminal; a plain `/api/pty`
  /// shell when there is no session or the server lacks the terminal service.
  Future<PtySession> _openShell() async {
    final sid = sessionId;
    if (sid != null) {
      try {
        final existing = await client.listSessionTerminals(sid);
        for (final t in existing) {
          if (t.status == 'running') return t;
        }
        return await client.createSessionTerminal(
          sid,
          cwd: directory,
          cols: terminal.viewWidth,
          rows: terminal.viewHeight,
        );
      } on OpencodeApiException catch (e) {
        final unsupported = e.statusCode == 404 || e.statusCode == 501;
        if (!unsupported) rethrow;
      }
    }
    return client.createPty(title: 'Terminal', directory: directory);
  }

  Future<void> init() async {
    if (_disposed) return;
    _cleanup();
    _reconnectAttempts = 0;
    _setState(connecting: true);
    try {
      final session = await _openShell();
      _setState(session: session, connecting: false);
      _connectWebSocket(session.id);
    } catch (e) {
      _setState(connecting: false, error: 'Failed to create terminal: $e');
    }
  }

  void _setState({
    PtySession? session,
    bool? connecting,
    bool? connected,
    String? error,
  }) {
    _state = _state.copyWith(
      session: session,
      connecting: connecting,
      connected: connected,
      error: error,
    );
    notifyListeners();
  }

  Future<void> _connectWebSocket(String ptyId) async {
    if (_disposed) return;
    _cleanup();

    try {
      final persistent = _state.session?.persistent ?? false;
      final url = await ptyWebSocketUri(
        client: client,
        ptyId: ptyId,
        directory: directory,
        persistent: persistent,
        cursor: persistent ? _outputOffset : 0,
      );
      _replaying = persistent;
      if (_disposed) return;
      _channel = WebSocketChannel.connect(url);
      _reconnectAttempts = 0;

      _subscription = _channel!.stream.listen(
        (data) {
          if (_disposed) return;
          if (data is List<int>) {
            if (data.isNotEmpty && data[0] == 0x00) {
              return;
            }
            if (!_replaying) _outputOffset += data.length;
            _bufferOutput(data);
          } else if (data is String) {
            if (_state.session?.persistent ?? false) {
              _onControlMessage(data);
              return;
            }
            _flushPendingBytes();
            terminal.write(data);
          }
        },
        onDone: () {
          if (!_disposed && !_exited) {
            _setState(connected: false);
            _scheduleReconnect(ptyId);
          }
        },
        onError: (Object e) {
          if (!_disposed && !_exited) {
            _setState(connected: false, error: 'Connection error: $e');
            _scheduleReconnect(ptyId);
          }
        },
      );

      _setState(connecting: false, connected: true, error: null);

      terminal.onOutput = (data) {
        if (_disposed || _channel == null) return;
        if (_controlLost) {
          _pendingInput.write(data);
          if (!_retakingControl) {
            _retakingControl = true;
            _connectWebSocket(ptyId);
          }
          return;
        }
        _channel!.sink.add(data);
      };

      terminal.onResize = (w, h, pw, ph) {
        if (_disposed) return;
        // Debounced: the terminal sheet's height is derived from viewInsets, so
        // opening the keyboard fires a resize per animation frame — each of
        // which used to issue its own HTTP request.
        _resizeDebounce?.cancel();
        _resizeDebounce = Timer(const Duration(milliseconds: 150), () {
          if (!_disposed) _resizePty(w, h);
        });
      };
    } on OpencodeApiException catch (e) {
      if (e.statusCode == 404) {
        _setState(connected: false, error: 'Terminal session ended');
        return;
      }
      _setState(connected: false, error: 'WebSocket error: $e');
      _scheduleReconnect(ptyId);
    } catch (e) {
      _setState(connected: false, error: 'WebSocket error: $e');
      _scheduleReconnect(ptyId);
    }
  }

  /// A persistent terminal's JSON control message (`attached`,
  /// `replay_complete`, `controller_changed`, ...). Output
  /// arrives only as binary frames, so these are never terminal text.
  void _onControlMessage(String raw) {
    try {
      final message = jsonDecode(raw);
      if (message is! Map) return;
      switch (message['type']) {
        case 'attached':
          _attachmentId = message['attachmentID'] as String?;
        case 'replay_complete':
          _replaying = false;
          final end = message['endOffset'];
          if (end is int) _outputOffset = end;
        case 'controller_changed':
          _controlLost = message['attachmentID'] != _attachmentId;
          if (!_controlLost) {
            _retakingControl = false;
            if (_pendingInput.isNotEmpty) {
              _channel?.sink.add(_pendingInput.toString());
              _pendingInput.clear();
            }
          }
      }
    } on FormatException {
      // Not JSON: nothing to act on.
    }
  }

  /// Persistent terminals only: how much output this terminal has shown, so a
  /// reconnect replays just what it missed.
  int _outputOffset = 0;
  bool _replaying = false;

  /// Persistent terminals only: this socket's attachment, and whether another
  /// client has since taken control. Typing then takes control back, holding
  /// the keystrokes until the server confirms.
  String? _attachmentId;
  bool _controlLost = false;
  bool _retakingControl = false;
  final _pendingInput = StringBuffer();

  /// Coalesces PTY output into one write per frame.
  ///
  /// Each WebSocket frame used to become its own `terminal.write`, and each
  /// write notifies the view — a command producing a lot of output could force
  /// hundreds of parses and repaints per second. Buffering to a ~16ms tick
  /// bounds that to one per frame.
  void _bufferOutput(List<int> data) {
    _pendingBytes.addAll(data);
    _flushTimer ??= Timer(const Duration(milliseconds: 16), _flushPendingBytes);
  }

  void _flushPendingBytes() {
    _flushTimer?.cancel();
    _flushTimer = null;
    if (_pendingBytes.isEmpty || _disposed) return;

    // Decode with the previous frame's trailing bytes prepended: a multi-byte
    // UTF-8 sequence split across frames would otherwise decode to replacement
    // characters. Any incomplete trailing sequence is held back for next time.
    final bytes = Uint8List.fromList(_pendingBytes);
    _pendingBytes.clear();
    final split = splitTrailingIncompleteUtf8(bytes);
    if (split.complete.isNotEmpty) {
      terminal.write(utf8.decode(split.complete, allowMalformed: true));
    }
    _pendingBytes.addAll(split.incomplete);
  }

  Future<void> _resizePty(int cols, int rows) async {
    final session = _state.session;
    if (session == null || _disposed) return;
    try {
      if (session.persistent) {
        await client.resizePersistentPty(session.id, cols: cols, rows: rows);
        return;
      }
      await client.resizePty(
        session.id,
        cols: cols,
        rows: rows,
        directory: directory,
      );
    } catch (_) {}
  }

  void _scheduleReconnect(String ptyId) {
    if (_disposed || _exited) return;
    _reconnectTimer?.cancel();
    if (_reconnectAttempts >= _maxReconnectAttempts) {
      _setState(connected: false, error: 'Connection lost');
      return;
    }
    final delay = Duration(
      milliseconds: 500 * (1 << _reconnectAttempts.clamp(0, 4)),
    );
    _reconnectAttempts++;
    _reconnectTimer = Timer(delay, () {
      if (_state.session?.id == ptyId) _connectWebSocket(ptyId);
    });
  }

  void _cleanup() {
    _subscription?.cancel();
    _subscription = null;
    _channel?.sink.close();
    _channel = null;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    terminal.onOutput = null;
    terminal.onResize = null;
  }

  Future<void> kill() async {
    if (_exited) return;
    _exited = true;
    final session = _state.session;
    if (session != null) {
      try {
        if (session.persistent) {
          await client.removePersistentPty(session.id);
        } else {
          await client.removePty(session.id, directory: directory);
        }
      } catch (_) {}
    }
    _cleanup();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _flushTimer?.cancel();
    _resizeDebounce?.cancel();
    if (_state.session?.persistent ?? false) {
      _cleanup();
    } else {
      kill();
    }
    super.dispose();
  }
}

/// Deliberately NOT autoDispose: the controller (terminal buffer, PTY,
/// websocket) outlives the sheet, so closing the sheet just hides it and
/// reopening reattaches to the same shell with its scrollback intact. Ending
/// the session is an explicit action in the sheet, which kills the PTY and
/// invalidates this provider so the next open starts fresh.
final terminalProvider =
    ChangeNotifierProvider.family<PtyController?, TerminalTarget>((
      ref,
      target,
    ) {
      final client = ref.watch(opencodeClientProvider);
      if (client == null) return null;

      final controller = PtyController(
        client: client,
        directory: target.directory,
        sessionId: target.sessionId,
        terminal: xterm.Terminal(),
      );

      ref.onDispose(controller.dispose);

      controller.init();

      return controller;
    });

/// Drops the controller for [target] if its shell was ended, so the next
/// watch builds a fresh one. Call before watching, never instead of closing:
/// invalidating a watched controller rebuilds it at once and spawns a shell.
void discardEndedTerminal(WidgetRef ref, TerminalTarget target) {
  final provider = terminalProvider(target);
  if (ref.exists(provider) && ref.read(provider)?.ended == true) {
    ref.invalidate(provider);
  }
}
