import 'dart:async';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../../core/api/connectivity_provider.dart';
import '../../core/api/opencode_client.dart';
import '../../core/api/providers.dart';
import '../../core/api/sse_client.dart';
import '../../core/models/message_id.dart';
import '../../core/models/attachment.dart';
import '../../core/models/message.dart';
import '../../core/models/provider.dart';
import '../../core/models/session.dart';
import '../../core/storage/cache_service.dart';
import '../../core/storage/message_queue.dart';
import '../../core/storage/settings_store.dart';
import '../../shared/chunked_async.dart';
import '../sessions/sessions_provider.dart';
import 'tts_provider.dart';

/// The chat screen currently on screen, if any.
///
/// Lets the global session-error reporter avoid double-reporting an error the
/// open chat is already showing in its banner (it notifies instead when the
/// failing session is *not* the one being viewed).
final activeChatSessionProvider = StateProvider<String?>((ref) => null);

const _rabbitHolePrompt = '''
Before answering, think deeply and thoroughly about the problem. Do not assume \
— validate your reasoning by using the available tools:

- Run tests to confirm your changes work
- Use debugging tools (adb, xcodebuild, etc.) to inspect runtime state
- Check for edge cases and error paths
- Verify assumptions against the actual codebase, not memory

Write testable code with good coverage. Prefer correctness over speed.''';

class RabbitHoleNotifier extends StateNotifier<bool> {
  RabbitHoleNotifier() : super(false) {
    _load();
  }

  Future<void> _load() async {
    state = await SettingsStore().loadRabbitHole();
  }

  Future<void> toggle() async {
    state = !state;
    await SettingsStore().saveRabbitHole(state);
  }
}

final rabbitHoleProvider = StateNotifierProvider<RabbitHoleNotifier, bool>(
  (ref) => RabbitHoleNotifier(),
);

Future<List<MessageWithParts>> parseMessagesFromCache(
  Map<String, dynamic> cached, {
  int limit = 50,
}) async {
  final items = cached['items'] as List<dynamic>? ?? [];
  final maps = items.whereType<Map<String, dynamic>>().toList();
  final trimmed = maps.length > limit
      ? maps.sublist(maps.length - limit)
      : maps;
  return chunkedMap(trimmed, MessageWithParts.fromJson);
}

final sessionDirectoryProvider = FutureProvider.family<String?, String>((
  ref,
  sessionId,
) async {
  final client = ref.watch(opencodeClientProvider);
  if (client == null) return null;
  final session = await client.getSession(sessionId);
  return session?.directory;
});

class RetryAction {
  const RetryAction({
    required this.reason,
    required this.provider,
    required this.title,
    required this.message,
    required this.label,
    this.link,
  });

  final String reason;
  final String provider;
  final String title;
  final String message;
  final String label;
  final String? link;

  factory RetryAction.fromJson(Map<String, dynamic> json) {
    return RetryAction(
      reason: (json['reason'] ?? '').toString(),
      provider: (json['provider'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      message: (json['message'] ?? '').toString(),
      label: (json['label'] ?? '').toString(),
      link: json['link'] as String?,
    );
  }
}

class ChatState {
  const ChatState({
    this.messages = const [],
    this.loading = true,
    this.loadingOlder = false,
    this.hasMoreOlder = true,
    this.sending = false,
    this.working = false,
    this.error,
    this.errorType,
    this.statusCode,
    this.retryMessage,
    this.retryAction,
    this.retryNext,
    this.awaitingReply = false,
    this.revertMessageId,
  });

  final List<MessageWithParts> messages;
  final bool loading;
  final bool loadingOlder;
  final bool hasMoreOlder;
  final bool sending;
  final bool working;
  final bool awaitingReply;
  final String? error;
  final String? errorType;
  final int? statusCode;
  final String? retryMessage;
  final RetryAction? retryAction;
  final int? retryNext;

  /// Start of a staged undo: this message and everything after it are hidden.
  final String? revertMessageId;

  ChatState copyWith({
    List<MessageWithParts>? messages,
    bool? loading,
    bool? loadingOlder,
    bool? hasMoreOlder,
    bool? sending,
    bool? working,
    String? error,
    bool clearError = false,
    String? errorType,
    int? statusCode,
    String? retryMessage,
    bool clearRetry = false,
    RetryAction? retryAction,
    int? retryNext,
    bool? awaitingReply,
    String? revertMessageId,
    bool clearRevert = false,
  }) {
    return ChatState(
      messages: messages ?? this.messages,
      loading: loading ?? this.loading,
      loadingOlder: loadingOlder ?? this.loadingOlder,
      hasMoreOlder: hasMoreOlder ?? this.hasMoreOlder,
      sending: sending ?? this.sending,
      working: working ?? this.working,
      awaitingReply: awaitingReply ?? this.awaitingReply,
      error: clearError ? null : (error ?? this.error),
      errorType: clearError ? null : (errorType ?? this.errorType),
      statusCode: clearError ? null : (statusCode ?? this.statusCode),
      retryMessage: clearRetry ? null : (retryMessage ?? this.retryMessage),
      retryAction: clearRetry ? null : (retryAction ?? this.retryAction),
      retryNext: clearRetry ? null : (retryNext ?? this.retryNext),
      revertMessageId: clearRevert
          ? null
          : (revertMessageId ?? this.revertMessageId),
    );
  }
}

/// The last item that says something about the conversation's progress: a
/// user or assistant turn, or the `idle` marker v2 writes when a turn ends.
/// Model/agent switches and other bookkeeping items are skipped.
MessageInfo? lastTurnItem(List<MessageWithParts> messages) {
  for (var i = messages.length - 1; i >= 0; i--) {
    final info = messages[i].info;
    if (info.isTurn || info.role == 'idle') return info;
  }
  return null;
}

/// Whether the tail of [messages] is a turn the model is still generating.
///
/// Busy only while an assistant message at the tail is unfinished. A turn that
/// ended — an `idle` marker, an error, a completion stamp — is not working, nor
/// is an incomplete assistant message another turn follows.
bool isTailGenerating(List<MessageWithParts> messages) {
  final info = lastTurnItem(messages);
  if (info == null || info.role != 'assistant') return false;
  if (info.hasError) return false;
  return info.timeCompleted == null;
}

/// Whether two messages have identical content (parts text, type, state, and
/// the message's own completion/error state).
///
/// Used by `_mergeTail` to decide whether a server-fetched message is the
/// same object we already hold (reuse for identity equality / one-bubble
/// rebuilds) or has been updated and must replace the cached version.
@visibleForTesting
bool sameMessages(MessageWithParts a, MessageWithParts b) {
  if (a.info.timeCompleted != b.info.timeCompleted ||
      a.info.hasError != b.info.hasError ||
      a.info.finish != b.info.finish) {
    return false;
  }
  if (a.parts.length != b.parts.length) return false;
  for (var i = 0; i < a.parts.length; i++) {
    final pa = a.parts[i];
    final pb = b.parts[i];
    if (pa.text != pb.text || pa.type != pb.type || pa.state != pb.state) {
      return false;
    }
    if (pa.type == 'tool') {
      final sa = pa.raw['state'];
      final sb = pb.raw['state'];
      final oa = sa is Map ? sa['output'] : null;
      final ob = sb is Map ? sb['output'] : null;
      if (oa != ob) return false;
    }
  }
  return true;
}

/// The working-state logic extracted for testability.
///
/// [running] is the server's word that the session's agent loop is executing
/// (`session.execution.*` events, `GET /api/session/active`); it covers the
/// gaps between steps, when no assistant message is open.
@visibleForTesting
bool computeWorkingState({
  required bool aborting,
  required bool optimisticBusy,
  required List<MessageWithParts> messages,
  bool running = false,
}) {
  if (aborting) return false;
  if (optimisticBusy || running) return true;
  return isTailGenerating(messages);
}

/// Whether the transcript ends in a turn that *succeeded* — the positive
/// evidence that clears a sticky banner left by an earlier failure.
@visibleForTesting
bool tailSucceeded(List<MessageWithParts> messages) {
  final info = lastTurnItem(messages);
  if (info == null) return false;
  if (info.role == 'idle') return info.outcome == 'succeeded';
  return info.role == 'assistant' &&
      !info.hasError &&
      info.timeCompleted != null &&
      info.finish != 'tool-calls';
}

/// The failed turn at the tail worth explaining in the banner, if any. A
/// user-initiated stop is terminal but not an error.
MessageInfo? tailErrorInfo(List<MessageWithParts> messages) {
  final info = lastTurnItem(messages);
  if (info == null || !info.hasError || info.wasAborted) return null;
  if (info.role == 'assistant') return info;
  if (info.role == 'idle' && info.outcome == 'failed') {
    for (var i = messages.length - 1; i >= 0; i--) {
      final m = messages[i].info;
      if (m.role == 'user') break;
      if (m.role == 'assistant' && m.hasError) {
        return m.wasAborted ? null : m;
      }
    }
    return info;
  }
  return null;
}

/// Whether [error] is the failure the transcript already shows as an inline
/// card on its last turn, so the composer need not repeat it.
@visibleForTesting
bool errorShownInline(
  List<MessageWithParts> messages,
  String? error,
  String? errorType,
) {
  if (error == null) return false;
  final tail = tailErrorInfo(messages);
  if (tail == null || tail.role != 'assistant') return false;
  return tail.errorMessage == error ||
      (errorType != null && tail.errorName == errorType);
}

/// How a fresh [ChatController.load] should leave the error banner.
///
/// Priority: a structured error on the tail turn beats everything (it is
/// durable server state); a successful tail clears. Otherwise a *sticky*
/// error — set by a live failure event or a failed send — must survive the
/// load, even when the tail carries nothing: a model-rejected prompt can fail
/// before any assistant message exists. With neither, the banner clears.
@visibleForTesting
({String? error, String? errorType, int? statusCode, bool clear})
resolveBannerOnLoad({
  required List<MessageWithParts> messages,
  required bool sticky,
  required String? currentError,
  required String? currentErrorType,
  required int? currentStatusCode,
}) {
  final tail = tailErrorInfo(messages);
  if (tail != null) {
    return (
      error: tail.errorMessage,
      errorType: tail.errorName,
      statusCode: tail.errorStatusCode,
      clear: false,
    );
  }
  if (tailSucceeded(messages)) {
    return (error: null, errorType: null, statusCode: null, clear: true);
  }
  if (currentErrorType == 'NoReplyStarted') {
    return (error: null, errorType: null, statusCode: null, clear: true);
  }
  if (sticky && currentError != null) {
    return (
      error: currentError,
      errorType: currentErrorType,
      statusCode: currentStatusCode,
      clear: false,
    );
  }
  return (error: null, errorType: null, statusCode: null, clear: true);
}

/// [messages] with its streaming tail marked finished as of [completedAt].
///
/// "Still going" is read off the message itself, not off [ChatState]: the
/// word-by-word reveal keys on `time.completed` being unset and a tool pill on
/// a `running` status. Clearing `working` alone therefore leaves the text
/// trickling out and the pills spinning after the user has stopped the turn, so
/// an abort stamps the tail locally and the next reload replaces it with the
/// server's own account.
List<MessageWithParts> frozenTail(
  List<MessageWithParts> messages,
  int completedAt,
) {
  if (messages.isEmpty) return messages;
  final tail = messages.last;
  if (tail.info.role != 'assistant') return messages;
  final info = tail.info.timeCompleted != null
      ? tail.info
      : tail.info.copyWith(
          time: {...?tail.info.time, 'completed': completedAt},
        );
  // 'stopped' is not a server status, so it falls through the tool badge's
  // switch to a muted label — which is what a tool cut off mid-run was.
  final parts = [
    for (final part in tail.parts)
      if (part.state == 'running' || part.state == 'pending')
        MessagePart.fromJson({
          ...part.raw,
          'state': {
            ...?(part.raw['state'] as Map<String, dynamic>?),
            'status': 'stopped',
          },
        })
      else
        part,
  ];
  return [
    ...messages.sublist(0, messages.length - 1),
    MessageWithParts(info: info, parts: parts),
  ];
}

class ChatController extends ChangeNotifier {
  ChatController(this.ref, this.sessionId) {
    _init();
  }

  final Ref ref;
  final String sessionId;
  Timer? _reloadTimer;
  Timer? _deltaFlushTimer;
  Timer? _pollTimer;
  Timer? _stuckTimer;
  Timer? _abortTimer;
  final List<Timer> _settlingTimers = [];

  /// Streamed text not yet painted, keyed by part id. Deltas arrive per token;
  /// they are coalesced and applied at most once per [_deltaFlushInterval].
  final Map<String, ({String messageId, String kind, StringBuffer text})>
  _pendingDeltas = {};
  static const Duration _deltaFlushInterval = Duration(milliseconds: 50);

  bool _paused = false;
  bool _aborting = false;
  bool _optimisticBusy = false;

  /// The server's word that this session's agent loop is executing.
  bool _running = false;
  DateTime? _sentAt;
  bool _stuck = false;
  bool _stickyError = false;
  DateTime? _awaitingReplyAt;

  /// Whether the rabbit-hole instruction is currently installed on the
  /// session; null until this controller first sets it.
  bool? _appliedRabbitHole;

  bool get aborting => _aborting;
  DateTime? _lastSseActivity;
  DateTime? _lastContentChange;
  Map<String, int> _messageIndex = {};
  String? _lastCacheKey;
  String? _olderCursor;

  static const Duration _stuckThreshold = Duration(seconds: 60);
  static const Duration _contentIdleThreshold = Duration(minutes: 5);
  static const Duration _stuckCheckInterval = Duration(seconds: 10);
  static const Duration _replyStartThreshold = Duration(seconds: 20);
  static const String _rabbitHoleKey = 'spark-rabbit-hole';

  static const int initialLimit = 40;
  static const int olderChunkSize = 40;
  static const int _cacheLimit = 50;
  int _tailWindow = initialLimit;
  bool _loadingOlder = false;

  /// Latched when the first [load] round-trip settles, whatever the outcome.
  ///
  /// The cache hydrate clears `loading` immediately, so `loading == false`
  /// does not mean the transcript is complete — the network merge can still
  /// prepend older messages and shift everything down. The chat screen waits
  /// on this before revealing the list so it never presents a half-loaded
  /// transcript.
  bool _initialLoadDone = false;
  bool get initialLoadDone => _initialLoadDone;

  ChatState _state = const ChatState();
  ChatState get state => _state;
  set state(ChatState value) {
    _state = value;
    notifyListeners();
  }

  MessageWithParts? messageById(String id) {
    final index = _messageIndex[id];
    final messages = _state.messages;
    if (index == null || index >= messages.length) return null;
    final m = messages[index];
    return m.info.id == id ? m : null;
  }

  OpencodeClient? get _client => ref.read(opencodeClientProvider);

  String get _cacheKey => 'messages/$sessionId.json';

  /// Renders the cached transcript before the first network round-trip.
  ///
  /// Cache-first: a session you have opened before shows its messages
  /// immediately — no spinner — while `load()` refreshes in the background.
  /// `working` stays false: the cache is a snapshot, and a stale streaming
  /// tail must not pin the header to "working" while offline.
  Future<void> _hydrateFromCache() async {
    final cached = await CacheService.instance.read(
      _cacheKey,
      maxAge: const Duration(days: 30),
    );
    if (cached == null || state.messages.isNotEmpty || !state.loading) return;
    final messages = await parseMessagesFromCache(cached);
    if (messages.isEmpty) return;
    _rebuildMessageIndex(messages);
    state = state.copyWith(messages: messages, loading: false, working: false);
    final items = cached['items'] as List<dynamic>? ?? [];
    if (items.length > _cacheLimit) {
      final trimmed = items.whereType<Map<String, dynamic>>().toList();
      final tail = trimmed.sublist(trimmed.length - _cacheLimit);
      CacheService.instance.write(_cacheKey, {'items': tail});
    }
  }

  Future<void> _init() async {
    _paused = ref.read(appPausedProvider);
    ref.listen<bool>(appPausedProvider, (prev, next) {
      setPaused(next);
    });
    try {
      await _hydrateFromCache();
    } catch (_) {}
    await load();
    _subscribeEvents();
    _startPolling();
    _startStuckTimer();
  }

  void _startStuckTimer() {
    _stuckTimer?.cancel();
    _stuckTimer = Timer.periodic(_stuckCheckInterval, (_) => _checkStuck());
  }

  void _startPolling() {
    _pollTimer?.cancel();
    // A safety net for a silent event stream, not a refresh loop: while SSE is
    // delivering, a full reload every 8s re-parses every message and rewrites
    // the cache for nothing — during streaming that competes with the frames
    // we're trying to keep smooth.
    _pollTimer = Timer.periodic(const Duration(seconds: 8), (_) {
      if (_paused) return;
      final last = _lastSseActivity;
      final sseIsQuiet =
          last == null ||
          DateTime.now().difference(last) > const Duration(seconds: 8);
      if (sseIsQuiet) load();
    });
  }

  void _checkStuck() {
    if (_stuck || _aborting) return;
    final awaiting = _awaitingReplyAt;
    if (awaiting != null &&
        !state.working &&
        state.error == null &&
        !state.awaitingReply &&
        DateTime.now().difference(awaiting) >= _replyStartThreshold) {
      _optimisticBusy = false;
      _awaitingReplyAt = null;
      state = state.copyWith(working: false, awaitingReply: true);
      return;
    }
    if (!state.working) return;
    final last = _lastSseActivity;
    final since = last == null
        ? const Duration(days: 365)
        : DateTime.now().difference(last);
    if (since >= _stuckThreshold) {
      _stuck = true;
      _optimisticBusy = false;
      _running = false;
      _clearAbort();
      state = state.copyWith(
        working: false,
        error: 'Session appears unresponsive. You can dismiss this.',
      );
      return;
    }
    final contentLast = _lastContentChange;
    final contentIdle = contentLast == null
        ? const Duration(days: 365)
        : DateTime.now().difference(contentLast);
    if (contentIdle >= _contentIdleThreshold && state.working) {
      _stuck = true;
      _optimisticBusy = false;
      _running = false;
      _clearAbort();
      state = state.copyWith(
        working: false,
        error: 'No output for 5 minutes. The session may be waiting for input.',
      );
    }
  }

  void dismissStuck() {
    if (!_stuck && state.error == null && !state.awaitingReply) return;
    _stuck = false;
    _stickyError = false;
    _awaitingReplyAt = null;
    _lastSseActivity = DateTime.now();
    state = state.copyWith(
      working: false,
      clearError: true,
      clearRetry: true,
      awaitingReply: false,
    );
  }

  /// Whether the server currently runs this session, or null when it couldn't
  /// be asked.
  Future<bool?> _fetchRunning(OpencodeClient client) async {
    try {
      final active = await client.activeSessions();
      return active.contains(sessionId);
    } catch (_) {
      return null;
    }
  }

  /// The session's staged-undo boundary, as a one-field record so "no undo"
  /// (`(null,)`) differs from "couldn't tell" (`null`, keep the current one).
  Future<(String?,)?> _fetchRevert(OpencodeClient client) async {
    try {
      final session = await client.getSession(sessionId);
      return session == null ? null : (session.revertMessageId,);
    } catch (_) {
      return null;
    }
  }

  /// Undoes [messageId] and everything after it, restoring the files those
  /// turns changed. Returns an error message, or null on success.
  Future<String?> undoFrom(String messageId) async {
    final client = _client;
    if (client == null) return 'Not connected';
    try {
      await client.stageRevert(sessionId, messageId);
      state = state.copyWith(revertMessageId: messageId);
      return null;
    } on OpencodeApiException catch (e) {
      return e.statusCode == 409
          ? 'Wait for the current turn to finish, or stop it first.'
          : e.message;
    }
  }

  /// Brings back what [undoFrom] hid, files included.
  Future<String?> redo() async {
    final client = _client;
    if (client == null) return 'Not connected';
    try {
      await client.clearRevert(sessionId);
      state = state.copyWith(clearRevert: true);
      return null;
    } on OpencodeApiException catch (e) {
      return e.message;
    }
  }

  /// Deletes what [undoFrom] hid, for good.
  Future<String?> discardUndone() async {
    final client = _client;
    if (client == null) return 'Not connected';
    try {
      await client.commitRevert(sessionId);
      state = state.copyWith(clearRevert: true);
      await load();
      return null;
    } on OpencodeApiException catch (e) {
      return e.message;
    }
  }

  /// A new session with this one's history: everything before [before], or
  /// all of it.
  Future<Session> fork({String? before}) async {
    final client = _client;
    if (client == null) {
      throw OpencodeApiException('Not connected');
    }
    final forked = await client.forkSession(sessionId, before: before);
    ref.read(sessionsRefreshProvider.notifier).state++;
    return forked;
  }

  Future<void> load() async {
    final client = _client;
    if (client == null) {
      state = state.copyWith(loading: false, error: 'Not connected');
      _initialLoadDone = true;
      return;
    }
    try {
      final window = _tailWindow;
      final results = await Future.wait<Object?>([
        client.listMessages(sessionId, limit: window),
        _fetchRunning(client),
        _fetchRevert(client),
      ]);
      final page = results[0] as MessagePage;
      final running = results[1] as bool?;
      final revert = results[2] as (String?,)?;
      _flushDeltas(notify: false);
      if (_olderCursor == null || window == initialLimit) {
        _olderCursor = page.olderCursor;
      }
      final fetched = page.messages;
      final merged = _aborting
          ? frozenTail(
              _mergeTail(fetched),
              DateTime.now().millisecondsSinceEpoch,
            )
          : _mergeTail(fetched);
      if (running != null) {
        _running = running;
        final tail = lastTurnItem(merged);
        final sentAt = _sentAt?.millisecondsSinceEpoch;
        if (!running &&
            tail != null &&
            tail.role == 'idle' &&
            sentAt != null &&
            (tail.timeCreated ?? 0) >= sentAt) {
          _optimisticBusy = false;
        }
      }
      final working = _computeWorking(merged);
      if (!working) _stuck = false;
      if (merged.isNotEmpty && merged != state.messages) {
        _lastContentChange = DateTime.now();
      }
      ref.read(sessionActivityProvider.notifier).setBusy(sessionId, working);
      final banner = resolveBannerOnLoad(
        messages: merged,
        sticky: _stickyError,
        currentError: state.error,
        currentErrorType: state.errorType,
        currentStatusCode: state.statusCode,
      );
      final lastTurn = lastTurnItem(merged);
      final replied = lastTurn != null && lastTurn.role != 'user';
      if (tailErrorInfo(merged) != null) {
        _stickyError = true;
        _awaitingReplyAt = null;
      } else if (tailSucceeded(merged)) {
        _stickyError = false;
        _awaitingReplyAt = null;
      } else if (replied) {
        _awaitingReplyAt = null;
      } else if (banner.clear) {
        _stickyError = false;
      }
      final clearAwaitingReply = working || replied;
      state = state.copyWith(
        messages: merged,
        loading: false,
        clearError: banner.clear,
        error: banner.error,
        errorType: banner.errorType,
        statusCode: banner.statusCode,
        working: working,
        hasMoreOlder: _olderCursor != null,
        awaitingReply: clearAwaitingReply ? false : state.awaitingReply,
        revertMessageId: revert?.$1,
        clearRevert: revert != null && revert.$1 == null,
      );
      final cacheKey = merged.isEmpty
          ? ''
          : '${merged.length}|${merged.last.info.id}';
      if (cacheKey != _lastCacheKey) {
        _lastCacheKey = cacheKey;
        final toCache = merged.length > _cacheLimit
            ? merged.sublist(merged.length - _cacheLimit)
            : merged;
        try {
          final jsonItems = await chunkedMap(toCache, (m) => m.toJson());
          await CacheService.instance.write(_cacheKey, {'items': jsonItems});
        } catch (_) {
          _lastCacheKey = null;
        }
      }
    } on OpencodeApiException catch (e) {
      // Stale transcript already on screen (the cache hydrate ran before the
      // first load): fail quietly — the offline banner explains the situation,
      // and re-raising an error toast on every 8s poll would be noise.
      if (state.messages.isNotEmpty) {
        state = state.copyWith(loading: false, working: false);
      } else {
        state = state.copyWith(
          loading: false,
          error: e.message,
          working: false,
        );
      }
    } catch (_) {
      // Any other failure (bad payload shape, serialization surprise) must
      // still clear loading: a stuck spinner is worse than a quiet retry on
      // the next poll.
      state = state.copyWith(loading: false, working: false);
    } finally {
      _initialLoadDone = true;
    }
  }

  Future<void> loadOlder() async {
    if (_loadingOlder || !state.hasMoreOlder || state.loading) return;
    final client = _client;
    final cursor = _olderCursor;
    if (client == null) return;
    if (cursor == null) {
      state = state.copyWith(hasMoreOlder: false);
      return;
    }
    _loadingOlder = true;
    state = state.copyWith(loadingOlder: true);
    try {
      final page = await client.listMessages(
        sessionId,
        limit: olderChunkSize,
        cursor: cursor,
      );
      final existingIds = {for (final m in state.messages) m.info.id};
      final newOnes = page.messages
          .where((m) => !existingIds.contains(m.info.id))
          .toList();
      _olderCursor = page.olderCursor;
      if (newOnes.isEmpty) {
        state = state.copyWith(
          loadingOlder: false,
          hasMoreOlder: _olderCursor != null,
        );
        return;
      }
      _tailWindow += newOnes.length;
      final merged = [...newOnes, ...state.messages];
      _rebuildMessageIndex(merged);
      state = state.copyWith(
        messages: merged,
        loadingOlder: false,
        hasMoreOlder: _olderCursor != null,
      );
    } on OpencodeApiException catch (e) {
      if (e.statusCode == 400) {
        _olderCursor = null;
        state = state.copyWith(loadingOlder: false, hasMoreOlder: false);
      } else {
        state = state.copyWith(loadingOlder: false, error: e.message);
      }
    } finally {
      _loadingOlder = false;
    }
  }

  List<MessageWithParts> _mergeTail(List<MessageWithParts> incoming) {
    final prev = state.messages;
    if (prev.isEmpty) {
      _tailWindow = incoming.length > initialLimit
          ? incoming.length
          : initialLimit;
      _rebuildMessageIndex(incoming);
      return incoming;
    }
    final incomingIds = {for (final m in incoming) m.info.id};
    final oldestIncoming = incoming.isEmpty
        ? null
        : incoming.first.info.timeCreated;
    // Older history the tail window no longer covers stays; locally created
    // messages the server has not returned yet (newer than its page) are
    // dropped — the server's account replaces them.
    final keptOlder = prev
        .where(
          (m) =>
              !incomingIds.contains(m.info.id) &&
              (oldestIncoming == null ||
                  (m.info.timeCreated ?? 0) < oldestIncoming),
        )
        .toList();
    final byId = {for (final m in prev) m.info.id: m};
    final merged = <MessageWithParts>[];
    for (final m in incoming) {
      final old = byId[m.info.id];
      if (old != null && _sameMessages(old, m)) {
        merged.add(old);
      } else {
        merged.add(m);
      }
    }
    final result = [...keptOlder, ...merged];
    _rebuildMessageIndex(result);
    return result;
  }

  void _rebuildMessageIndex(List<MessageWithParts> messages) {
    _messageIndex = {
      for (var i = 0; i < messages.length; i++) messages[i].info.id: i,
    };
  }

  void setPaused(bool paused) {
    _paused = paused;
    if (!paused) load();
  }

  bool _sameMessages(MessageWithParts a, MessageWithParts b) =>
      sameMessages(a, b);

  void _subscribeEvents() {
    ref.listen<AsyncValue<OpencodeEvent>>(eventStreamProvider, (prev, next) {
      final event = next.value;
      if (event != null) _onEvent(event);
    });
  }

  // ---- Live transcript mutation -------------------------------------------

  /// Replaces (or with [append], adds) one message, preserving the identity of
  /// every other message so only its bubble rebuilds.
  void _putMessage(MessageWithParts message, {bool notify = true}) {
    final messages = List<MessageWithParts>.from(state.messages);
    final index = _messageIndex[message.info.id];
    if (index != null &&
        index < messages.length &&
        messages[index].info.id == message.info.id) {
      messages[index] = message;
    } else {
      messages.add(message);
      _messageIndex[message.info.id] = messages.length - 1;
    }
    _lastContentChange = DateTime.now();
    final startWorking =
        !_aborting && !state.working && message.info.role == 'assistant';
    if (startWorking) {
      ref.read(sessionActivityProvider.notifier).setBusy(sessionId, true);
    }
    final next = state.copyWith(
      messages: messages,
      working: startWorking ? true : null,
    );
    if (notify) {
      state = next;
    } else {
      _state = next;
    }
  }

  /// Applies [update] to the part [partId] of assistant message [messageId],
  /// creating the part with [create] when it does not exist yet. Reloads when
  /// the message itself is unknown.
  void _updatePart(
    String messageId,
    String partId, {
    required MessagePart Function(MessagePart? current) update,
    bool notify = true,
  }) {
    final message = messageById(messageId);
    if (message == null) {
      _debouncedReload();
      return;
    }
    final parts = List<MessagePart>.from(message.parts);
    final i = parts.indexWhere((p) => p.id == partId);
    if (i == -1) {
      parts.add(update(null));
    } else {
      parts[i] = update(parts[i]);
    }
    _putMessage(
      MessageWithParts(info: message.info, parts: parts),
      notify: notify,
    );
  }

  void _ensureAssistant(Map<String, dynamic> d) {
    final id = d['assistantMessageID'] as String?;
    if (id == null || messageById(id) != null) return;
    final model = d['model'] is Map ? d['model'] as Map : null;
    final started = d['started'];
    _putMessage(
      MessageWithParts(
        info: MessageInfo(
          id: id,
          role: 'assistant',
          sessionID: sessionId,
          agent: d['agent'] as String?,
          modelID: model?['id'] as String?,
          providerID: model?['providerID'] as String?,
          time: {
            'created': started is int
                ? started
                : DateTime.now().millisecondsSinceEpoch,
          },
        ),
        parts: const [],
      ),
    );
  }

  MessagePart _textPart(String id, String kind, String text) =>
      MessagePart.fromJson({'id': id, 'type': kind, 'text': text});

  void _onBlockStarted(Map<String, dynamic> d, String kind) {
    final messageId = d['assistantMessageID'] as String?;
    final ordinal = d['ordinal'];
    if (messageId == null || ordinal is! int) return;
    _flushDeltas();
    _ensureAssistant(d);
    final id = v2BlockId(messageId, kind, ordinal);
    _updatePart(messageId, id, update: (cur) => cur ?? _textPart(id, kind, ''));
  }

  void _onBlockDelta(Map<String, dynamic> d, String kind) {
    if (_aborting) return;
    final messageId = d['assistantMessageID'] as String?;
    final ordinal = d['ordinal'];
    final delta = d['delta'];
    if (messageId == null || ordinal is! int || delta is! String) return;
    final id = v2BlockId(messageId, kind, ordinal);
    _pendingDeltas
        .putIfAbsent(
          id,
          () => (messageId: messageId, kind: kind, text: StringBuffer()),
        )
        .text
        .write(delta);
    _deltaFlushTimer ??= Timer(_deltaFlushInterval, _flushDeltas);
  }

  void _onBlockEnded(Map<String, dynamic> d, String kind) {
    final messageId = d['assistantMessageID'] as String?;
    final ordinal = d['ordinal'];
    final text = d['text'];
    if (messageId == null || ordinal is! int || text is! String) return;
    final id = v2BlockId(messageId, kind, ordinal);
    _pendingDeltas.remove(id);
    _flushDeltas();
    _updatePart(
      messageId,
      id,
      update: (cur) => MessagePart.fromJson({
        ...?cur?.raw,
        'id': id,
        'type': kind,
        'text': text,
      }),
    );
  }

  /// Paints every buffered delta in one state change.
  void _flushDeltas({bool notify = true}) {
    _deltaFlushTimer?.cancel();
    _deltaFlushTimer = null;
    if (_pendingDeltas.isEmpty) return;
    final pending = Map.of(_pendingDeltas);
    _pendingDeltas.clear();
    if (_aborting) return;
    var changed = false;
    for (final entry in pending.entries) {
      final v = entry.value;
      if (messageById(v.messageId) == null) {
        _debouncedReload();
        continue;
      }
      _updatePart(
        v.messageId,
        entry.key,
        notify: false,
        update: (cur) =>
            _textPart(entry.key, v.kind, '${cur?.text ?? ''}${v.text}'),
      );
      changed = true;
    }
    if (changed && notify) notifyListeners();
  }

  void _onTool(String type, Map<String, dynamic> d) {
    final messageId = d['assistantMessageID'] as String?;
    final callId = d['id'] as String?;
    if (messageId == null || callId == null) return;
    if (_aborting && type != 'session.tool.input.started') return;
    _flushDeltas();
    _ensureAssistant(d);
    _updatePart(
      messageId,
      callId,
      update: (cur) {
        final raw = cur?.raw;
        final prevState = raw?['state'] is Map<String, dynamic>
            ? raw!['state'] as Map<String, dynamic>
            : const <String, dynamic>{};
        final name = (d['name'] ?? raw?['tool'] ?? '').toString();
        final state = <String, dynamic>{
          'status': prevState['status'] ?? 'streaming',
          'input': prevState['input'],
          'metadata': prevState['metadata'],
        };
        switch (type) {
          case 'session.tool.called':
            state['status'] = 'running';
            state['input'] = d['input'];
          case 'session.tool.progress':
            state['metadata'] = {
              ...?(prevState['metadata'] as Map<String, dynamic>?),
              ...?(d['metadata'] as Map<String, dynamic>?),
            };
          case 'session.tool.success':
            state['status'] = 'completed';
            state['content'] = d['content'];
            state['metadata'] = d['metadata'] ?? prevState['metadata'];
          case 'session.tool.failed':
            state['status'] = 'error';
            state['error'] = d['error'];
            state['content'] = d['content'];
            state['metadata'] = d['metadata'] ?? prevState['metadata'];
        }
        if (state['content'] == null && prevState['output'] != null) {
          state['content'] = [
            {'type': 'text', 'text': prevState['output']},
          ];
        }
        return MessagePart.fromJson(
          v2ToolPartJson(
            callId: callId,
            name: raw == null ? name : (raw['tool'] ?? name).toString(),
            messageId: messageId,
            sessionId: sessionId,
            state: state,
          ),
        );
      },
    );
  }

  void _onStepFinished(Map<String, dynamic> d, {required bool failed}) {
    final messageId = d['assistantMessageID'] as String?;
    if (messageId == null) return;
    _flushDeltas();
    final message = messageById(messageId);
    if (message != null) {
      _putMessage(
        MessageWithParts(
          info: message.info.copyWith(
            time: {
              ...?message.info.time,
              'completed': DateTime.now().millisecondsSinceEpoch,
            },
            finish: d['finish'] as String?,
            error: failed ? v2Error(d['error']) : null,
          ),
          parts: message.parts,
        ),
      );
    }
    _debouncedReload();
  }

  void _onExecutionStarted() {
    _running = true;
    if (_aborting) return;
    _awaitingReplyAt = null;
    ref.read(sessionActivityProvider.notifier).setBusy(sessionId, true);
    state = state.copyWith(working: true, clearRetry: true);
  }

  void _onExecutionEnded({Map<String, dynamic>? error}) {
    _running = false;
    _clearAbort();
    _optimisticBusy = false;
    _awaitingReplyAt = null;
    _flushDeltas();
    ref.read(sessionActivityProvider.notifier).setBusy(sessionId, false);
    if (error != null) {
      final info = v2Error(error)!;
      final data = info['data'] as Map<String, dynamic>;
      developer.log('execution failed: $error', name: 'ChatController');
      _stickyError = true;
      state = state.copyWith(
        working: false,
        clearRetry: true,
        awaitingReply: false,
        error: (data['message'] ?? info['name']).toString(),
        errorType: info['name'] as String?,
        statusCode: data['statusCode'] as int?,
      );
    } else {
      state = state.copyWith(working: false, clearRetry: true);
    }
    load();
  }

  void _onEvent(OpencodeEvent event) {
    final d = event.properties;
    final sid = d['sessionID'] as String?;
    if (sid == sessionId || sid == null) {
      _lastSseActivity = DateTime.now();
    }
    if (event.type == 'server.reconnected') {
      _verifySessionStatus();
      return;
    }
    if (sid != sessionId) return;
    switch (event.type) {
      case 'session.execution.started':
        _onExecutionStarted();
      case 'session.execution.succeeded':
      case 'session.execution.interrupted':
        _onExecutionEnded();
      case 'session.execution.failed':
        final error = d['error'];
        _onExecutionEnded(
          error: error is Map<String, dynamic>
              ? error
              : const {'type': 'error', 'message': 'The turn failed.'},
        );
      case 'session.step.started':
        if (!_aborting) _ensureAssistant(d);
      case 'session.step.ended':
        _onStepFinished(d, failed: false);
      case 'session.step.failed':
        _onStepFinished(d, failed: true);
      case 'session.text.started':
        if (!_aborting) _onBlockStarted(d, 'text');
      case 'session.reasoning.started':
        if (!_aborting) _onBlockStarted(d, 'reasoning');
      case 'session.text.delta':
        _onBlockDelta(d, 'text');
      case 'session.reasoning.delta':
        _onBlockDelta(d, 'reasoning');
      case 'session.text.ended':
        if (!_aborting) _onBlockEnded(d, 'text');
      case 'session.reasoning.ended':
        if (!_aborting) _onBlockEnded(d, 'reasoning');
      case 'session.tool.input.started':
      case 'session.tool.called':
      case 'session.tool.progress':
      case 'session.tool.success':
      case 'session.tool.failed':
        _onTool(event.type, d);
      case 'session.retry.scheduled':
        if (_aborting) break;
        final error = d['error'] is Map ? d['error'] as Map : null;
        final at = d['at'];
        state = state.copyWith(
          working: true,
          retryMessage:
              (error?['message'] as String?) ??
              'Retrying (attempt ${d['attempt'] ?? '?'})',
          retryNext: at is num ? at.toInt() : null,
        );
      case 'session.compaction.ended':
      case 'session.compaction.failed':
        _tailWindow = initialLimit;
        _olderCursor = null;
        load();
      case 'session.inbox.delivered':
      case 'session.synthetic':
      case 'session.skill.activated':
      case 'session.shell.started':
      case 'session.shell.ended':
      case 'session.model.selected':
      case 'session.agent.selected':
      case 'session.revert.staged':
        final id =
            (d['revert'] is Map ? d['revert']['messageID'] : null) ??
            d['messageID'];
        if (id is String) state = state.copyWith(revertMessageId: id);
        _debouncedReload();
      case 'session.revert.cleared':
      case 'session.revert.committed':
        state = state.copyWith(clearRevert: true);
        _debouncedReload();
      case 'session.compaction.started':
        _debouncedReload();
      case 'session.status':
        final status = d['status'];
        final type = status is Map ? status['type'] : status;
        if (type == 'busy') {
          _onExecutionStarted();
        } else if (type == 'idle') {
          _onExecutionEnded();
        }
      case 'session.idle':
        _onExecutionEnded();
    }
  }

  bool _computeWorking(List<MessageWithParts> messages) {
    return computeWorkingState(
      aborting: _aborting,
      optimisticBusy: _optimisticBusy,
      running: _running,
      messages: messages,
    );
  }

  Future<void> _verifySessionStatus() async {
    _clearAbort();
    _stuck = false;
    _optimisticBusy = false;
    _lastSseActivity = DateTime.now();
    _lastContentChange = DateTime.now();
    load();
  }

  void _debouncedReload() {
    _reloadTimer?.cancel();
    _reloadTimer = Timer(const Duration(milliseconds: 200), load);
  }

  ModelSelection? _sessionModel() {
    for (final m in state.messages.reversed) {
      final modelID = m.info.modelID;
      final providerID = m.info.providerID;
      if (modelID != null && providerID != null) {
        return ModelSelection(providerID: providerID, modelID: modelID);
      }
    }
    return null;
  }

  String? _sessionAgent() {
    for (final m in state.messages.reversed) {
      final agent = m.info.agent;
      if (agent != null && agent.isNotEmpty) return agent;
    }
    return null;
  }

  /// Brings the session's model, agent and standing instructions in line with
  /// what the composer shows, before a prompt goes out. v2 keeps these on the
  /// session instead of taking them per prompt.
  Future<void> _applySessionSettings(
    OpencodeClient client, {
    ModelSelection? model,
    String? agent,
  }) async {
    if (model != null &&
        model.providerID.isNotEmpty &&
        model != _sessionModel()) {
      await client.setSessionModel(sessionId, model);
    }
    if (agent != null && agent.isNotEmpty && agent != _sessionAgent()) {
      await client.setSessionAgent(sessionId, agent);
    }
    final rabbitHole = ref.read(rabbitHoleProvider);
    if (_appliedRabbitHole != rabbitHole) {
      try {
        await client.setSessionInstruction(
          sessionId,
          _rabbitHoleKey,
          rabbitHole ? _rabbitHolePrompt : null,
        );
        _appliedRabbitHole = rabbitHole;
      } on OpencodeApiException catch (e) {
        if (!rabbitHole && e.statusCode == 404) _appliedRabbitHole = false;
      }
    }
  }

  Future<void> send(
    String text, {
    ModelSelection? model,
    String? agent,
    List<Attachment> attachments = const [],
  }) async {
    final client = _client;
    if (client == null || text.trim().isEmpty) return;
    ref.read(ttsStateProvider.notifier).stop();
    final connected = ref.read(connectivityProvider);
    if (!connected) {
      await MessageQueue.instance.enqueue(
        QueuedMessage(
          sessionId: sessionId,
          text: text.trim(),
          timestamp: DateTime.now().millisecondsSinceEpoch,
          model: model,
          agent: agent,
          attachmentData: attachments.isEmpty
              ? null
              : [for (final a in attachments) queuedAttachmentJson(a)],
        ),
      );
      state = state.copyWith(error: 'Offline — message queued for later');
      return;
    }
    _aborting = false;
    _optimisticBusy = true;
    _stickyError = false;
    _sentAt = DateTime.now();
    _awaitingReplyAt = DateTime.now();
    ref.read(sessionActivityProvider.notifier).setBusy(sessionId, true);
    state = state.copyWith(
      sending: true,
      working: true,
      clearError: true,
      clearRetry: true,
      awaitingReply: false,
    );
    try {
      await _applySessionSettings(client, model: model, agent: agent);
      await client.prompt(
        sessionId: sessionId,
        text: text.trim(),
        attachments: attachments,
        id: newMessageId(),
      );
      await load();
      _scheduleSettlingReloads();
    } catch (e) {
      final message = e is OpencodeApiException ? e.message : e.toString();
      _optimisticBusy = false;
      _awaitingReplyAt = null;
      _stickyError = true;
      state = state.copyWith(error: message, working: false);
    } finally {
      state = state.copyWith(sending: false);
    }
  }

  void _scheduleSettlingReloads() {
    for (final delay in const [500, 2000]) {
      _settlingTimers.add(
        Timer(Duration(milliseconds: delay), () {
          if (!_aborting) load();
        }),
      );
    }
  }

  void _clearAbort() {
    _abortTimer?.cancel();
    _abortTimer = null;
    _aborting = false;
  }

  /// Stops the turn for the user before the server has been asked to stop it.
  ///
  /// The POST is a round trip and the server unwinds on its own schedule, so
  /// anything sequenced behind either one makes the tap look ignored.
  /// Everything the user can see or hear is torn down synchronously here; the
  /// request and the server's `session.execution.interrupted` only catch up
  /// afterwards.
  Future<void> abort() async {
    final client = _client;
    if (client == null) return;
    _aborting = true;
    _optimisticBusy = false;
    _stuck = false;

    _deltaFlushTimer?.cancel();
    _deltaFlushTimer = null;
    _pendingDeltas.clear();
    _reloadTimer?.cancel();
    for (final t in _settlingTimers) {
      t.cancel();
    }
    _settlingTimers.clear();

    ref.read(ttsStateProvider.notifier).stop();
    ref.read(sessionActivityProvider.notifier).setBusy(sessionId, false);

    final frozen = frozenTail(
      state.messages,
      DateTime.now().millisecondsSinceEpoch,
    );
    _rebuildMessageIndex(frozen);
    state = state.copyWith(
      messages: frozen,
      working: false,
      clearError: true,
      clearRetry: true,
    );

    try {
      await client.interrupt(sessionId);
    } catch (e) {
      // A new turn started while this was in flight — send() already cleared
      // `_aborting` and owns the state now, so a stale failure must not paint
      // an error over it.
      if (!_aborting) return;
      // Never leave it *looking* stopped while the server generates on: the
      // `_aborting` guard would swallow every event that says otherwise.
      _clearAbort();
      state = state.copyWith(
        error: e is OpencodeApiException
            ? 'Could not stop the session: ${e.message}'
            : 'Could not stop the session',
      );
      return;
    }

    if (!_aborting) return;
    // The UI is already idle. `_aborting` stays set until the server reports
    // the execution ended, which is what keeps the tail of in-flight events
    // from reviving it; this is only the backstop for an end that never comes.
    _abortTimer?.cancel();
    _abortTimer = Timer(const Duration(seconds: 30), _clearAbort);
  }

  @override
  void dispose() {
    _reloadTimer?.cancel();
    _deltaFlushTimer?.cancel();
    _pollTimer?.cancel();
    _stuckTimer?.cancel();
    _abortTimer?.cancel();
    for (final t in _settlingTimers) {
      t.cancel();
    }
    _settlingTimers.clear();
    super.dispose();
  }
}

final chatControllerProvider = ChangeNotifierProvider.family
    .autoDispose<ChatController, String>((ref, sessionId) {
      return ChatController(ref, sessionId);
    });

/// Whether a message renders anything at all. Messages with no visible parts
/// are hidden from the transcript — unless they are a failed assistant turn,
/// which still has the inline error card to show.
bool messageHasVisibleContent(MessageWithParts m) {
  if (m.info.role == 'assistant' && m.info.hasError && !m.info.wasAborted) {
    return true;
  }
  return m.parts.any(
    (p) =>
        (p.type == 'text' && (p.text?.trim().isNotEmpty ?? false)) ||
        p.type == 'tool' ||
        p.type == 'reasoning' ||
        p.type == 'file',
  );
}

/// The ordered ids of messages that currently render something.
///
/// This exists so the chat screen can depend on the *shape* of the transcript
/// (which rows exist, in what order) without depending on message content. A
/// streamed token grows the tail message's text but leaves this list identical,
/// so the screen — and therefore every other bubble — does not rebuild.
class VisibleMessageIds {
  const VisibleMessageIds(this.ids);

  final List<String> ids;

  int get length => ids.length;

  @override
  bool operator ==(Object other) {
    if (other is! VisibleMessageIds) return false;
    if (other.ids.length != ids.length) return false;
    for (var i = 0; i < ids.length; i++) {
      if (other.ids[i] != ids[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll(ids);
}

final visibleMessageIdsProvider = Provider.family
    .autoDispose<VisibleMessageIds, String>((ref, sessionId) {
      final controller = ref.watch(chatControllerProvider(sessionId));
      final state = controller.state;
      return VisibleMessageIds([
        for (final m in messagesBeforeRevert(
          state.messages,
          state.revertMessageId,
        ))
          if (messageHasVisibleContent(m)) m.info.id,
      ]);
    });

/// [messages] up to, not including, [revertMessageId]: the part of the
/// transcript a staged undo leaves visible.
List<MessageWithParts> messagesBeforeRevert(
  List<MessageWithParts> messages,
  String? revertMessageId,
) {
  if (revertMessageId == null) return messages;
  final index = messages.indexWhere((m) => m.info.id == revertMessageId);
  return index < 0 ? messages : messages.sublist(0, index);
}

/// A staged undo in [sessionId]: how many visible messages it hides, or null
/// when there is none.
final chatUndoneCountProvider = Provider.family.autoDispose<int?, String>((
  ref,
  sessionId,
) {
  final state = ref.watch(chatControllerProvider(sessionId)).state;
  final boundary = state.revertMessageId;
  if (boundary == null) return null;
  final index = state.messages.indexWhere((m) => m.info.id == boundary);
  if (index < 0) return 0;
  return state.messages.skip(index).where(messageHasVisibleContent).length;
});

/// A single message by id.
///
/// [MessageWithParts] has no `==`, so it compares by identity — and the
/// controller preserves the identity of every message it did not touch when
/// applying a delta. That makes this provider notify exactly one bubble: the
/// one whose content actually changed.
final chatMessageProvider = Provider.family
    .autoDispose<MessageWithParts?, ChatMessageRef>((ref, key) {
      final controller = ref.watch(chatControllerProvider(key.sessionId));
      return controller.messageById(key.messageId);
    });

/// Family key for [chatMessageProvider].
class ChatMessageRef {
  const ChatMessageRef(this.sessionId, this.messageId);

  final String sessionId;
  final String messageId;

  @override
  bool operator ==(Object other) =>
      other is ChatMessageRef &&
      other.sessionId == sessionId &&
      other.messageId == messageId;

  @override
  int get hashCode => Object.hash(sessionId, messageId);
}

/// The coarse chat state the screen chrome depends on: loading/error/retry
/// flags plus the transcript shape. Deliberately excludes message content.
///
/// Records have structural equality, so watching this via `select` means a
/// streamed token — which changes none of these fields — does not rebuild the
/// screen, the app bar, or the composer.
typedef ChatChrome = ({
  bool loading,
  bool loadingOlder,
  bool hasMoreOlder,
  bool sending,
  bool working,
  bool hasMessages,
  bool initialLoadDone,
  bool awaitingReply,
  String? error,
  String? errorType,
  int? statusCode,
  bool errorShownInline,
  String? retryMessage,
  RetryAction? retryAction,
  int? retryNext,
});

ChatChrome chatChromeOf(ChatState s, {required bool initialLoadDone}) => (
  loading: s.loading,
  loadingOlder: s.loadingOlder,
  hasMoreOlder: s.hasMoreOlder,
  sending: s.sending,
  working: s.working,
  hasMessages: s.messages.isNotEmpty,
  initialLoadDone: initialLoadDone,
  awaitingReply: s.awaitingReply,
  error: s.error,
  errorType: s.errorType,
  statusCode: s.statusCode,
  errorShownInline: errorShownInline(s.messages, s.error, s.errorType),
  retryMessage: s.retryMessage,
  retryAction: s.retryAction,
  retryNext: s.retryNext,
);
