import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../models/server_config.dart';
import '../models/server_connection.dart';
import '../storage/cache_service.dart';
import '../storage/connection_store.dart';
import 'opencode_client.dart';
import 'sse_client.dart';

final connectionStoreProvider = Provider<ConnectionStore>((ref) {
  return ConnectionStore();
});

class ServerManagerState {
  const ServerManagerState({
    this.configs = const [],
    this.activeId,
    this.password,
  });

  final List<ServerConfig> configs;
  final String? activeId;
  final String? password;

  bool get isConfigured => activeConfig != null;

  ServerConfig? get activeConfig {
    if (activeId == null) return null;
    return configs.where((c) => c.id == activeId).firstOrNull;
  }

  ServerConnection? get connection => activeConfig?.connection;

  ServerManagerState copyWith({
    List<ServerConfig>? configs,
    String? activeId,
    String? password,
  }) {
    return ServerManagerState(
      configs: configs ?? this.configs,
      activeId: activeId ?? this.activeId,
      password: password ?? this.password,
    );
  }
}

class ServerManagerController extends Notifier<ServerManagerState> {
  @override
  ServerManagerState build() {
    listenSelf((previous, next) {
      if (previous?.activeId != next.activeId) {
        CacheService.instance.scope = next.activeId;
      }
    });
    return const ServerManagerState();
  }

  ConnectionStore get _store => ref.read(connectionStoreProvider);

  Future<void> restore() async {
    final configs = await _store.loadAll();
    final activeId = await _store.loadActiveId();
    String? password;
    if (activeId != null) {
      password = await _store.loadPassword(activeId);
    }
    state = ServerManagerState(
      configs: configs,
      activeId: activeId,
      password: password,
    );
  }

  Future<void> addServer(ServerConfig config, String? password) async {
    await _store.addServer(config, password);
    state = ServerManagerState(
      configs: await _store.loadAll(),
      activeId: config.id,
      password: password,
    );
  }

  Future<void> updateServer(ServerConfig config, String? password) async {
    await _store.updateServer(config, password);
    final isActive = state.activeId == config.id;
    state = ServerManagerState(
      configs: await _store.loadAll(),
      activeId: state.activeId,
      password: isActive ? password : state.password,
    );
  }

  Future<void> removeServer(String serverId) async {
    await _store.removeServer(serverId);
    await CacheService.instance.deleteScope(serverId);
    final configs = await _store.loadAll();
    final activeId = await _store.loadActiveId();
    String? password;
    if (activeId != null) {
      password = await _store.loadPassword(activeId);
    }
    state = ServerManagerState(
      configs: configs,
      activeId: activeId,
      password: password,
    );
  }

  Future<void> setActive(String serverId, {String? password}) async {
    await _store.setActiveId(serverId);
    final pw = password ?? await _store.loadPassword(serverId);
    state = state.copyWith(activeId: serverId, password: pw);
  }

  Future<void> connect(ServerConfig config, String? password) async {
    await _store.addServer(config, password);
    state = ServerManagerState(
      configs: await _store.loadAll(),
      activeId: config.id,
      password: password,
    );
  }

  /// Adds or updates [config] without the forced-activate that [connect]
  /// applies. When [activate] is false the previous active server (if any) is
  /// restored, so a background registration — e.g. the local server coming up
  /// while the user is on a remote one — cannot hijack the connection.
  Future<void> upsertServer(
    ServerConfig config,
    String? password, {
    required bool activate,
  }) async {
    final configs = await _store.loadAll();
    final exists = configs.any((c) => c.id == config.id);
    final previousActive = await _store.loadActiveId();
    if (exists) {
      await _store.updateServer(config, password);
    } else {
      await _store.saveAll([...configs, config]);
      await _store.savePassword(config.id, password);
    }
    if (activate) {
      await _store.setActiveId(config.id);
    } else if (previousActive != null) {
      await _store.setActiveId(previousActive);
    }
    final activeId = await _store.loadActiveId();
    String? passwordOut;
    if (activeId != null) {
      passwordOut = await _store.loadPassword(activeId);
    }
    state = ServerManagerState(
      configs: await _store.loadAll(),
      activeId: activeId,
      password: passwordOut,
    );
  }

  Future<void> disconnect() async {
    if (state.activeId == null) return;
    await _store.removeServer(state.activeId!);
    await CacheService.instance.deleteScope(state.activeId!);
    final configs = await _store.loadAll();
    final activeId = configs.isNotEmpty ? configs.first.id : null;
    String? password;
    if (activeId != null) {
      password = await _store.loadPassword(activeId);
    }
    state = ServerManagerState(
      configs: configs,
      activeId: activeId,
      password: password,
    );
  }
}

final serverManagerProvider =
    NotifierProvider<ServerManagerController, ServerManagerState>(
      ServerManagerController.new,
    );

final opencodeClientProvider = Provider<OpencodeClient?>((ref) {
  final state = ref.watch(serverManagerProvider);
  final connection = state.connection;
  if (connection == null) return null;
  final client = OpencodeClient(
    connection: connection,
    password: state.password,
  );
  ref.onDispose(client.close);
  return client;
});

final eventStreamProvider = StreamProvider<OpencodeEvent>((ref) {
  final client = ref.watch(opencodeClientProvider);
  if (client == null) {
    return const Stream.empty();
  }
  final sse = SseClient(client.dio);
  ref.onDispose(sse.dispose);
  return sse.connect();
});

final appPausedProvider = StateProvider<bool>((ref) => false);

class SessionActivityController extends Notifier<Set<String>> {
  @override
  Set<String> build() {
    ref.listen<AsyncValue<OpencodeEvent>>(eventStreamProvider, (prev, next) {
      final event = next.value;
      if (event == null) return;
      _onEvent(event);
    });
    Future.microtask(_syncFromServer);
    return const <String>{};
  }

  /// Replaces the busy set with the server's list of running sessions — the
  /// ground truth after a (re)connect, when start/end events may have been
  /// missed.
  Future<void> _syncFromServer() async {
    final client = ref.read(opencodeClientProvider);
    if (client == null) return;
    try {
      final active = await client.activeSessions();
      if (!ref.mounted) return;
      state = active;
    } catch (_) {}
  }

  void _onEvent(OpencodeEvent event) {
    final sid = event.properties['sessionID'];
    switch (event.type) {
      case 'session.execution.started':
        if (sid is String) setBusy(sid, true);
      case 'session.execution.succeeded':
      case 'session.execution.failed':
      case 'session.execution.interrupted':
      case 'session.idle':
      case 'session.deleted':
        if (sid is String) setBusy(sid, false);
      case 'session.status':
        final status = event.properties['status'];
        final type = status is Map ? status['type'] : status;
        if (sid is String && type == 'busy') setBusy(sid, true);
        if (sid is String && type == 'idle') setBusy(sid, false);
      case 'server.reconnected':
        _syncFromServer();
    }
  }

  void setBusy(String id, bool busy) {
    if (busy == state.contains(id)) return;
    if (busy) {
      state = {...state, id};
    } else {
      state = {...state}..remove(id);
    }
  }
}

final sessionActivityProvider =
    NotifierProvider<SessionActivityController, Set<String>>(
      SessionActivityController.new,
    );

final sessionBusyProvider = Provider.family<bool, String>((ref, sessionId) {
  final busy = ref.watch(sessionActivityProvider);
  return busy.contains(sessionId);
});
