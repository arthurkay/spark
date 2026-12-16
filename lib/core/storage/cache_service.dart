import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

// Top-level so they can run in an isolate via compute().
String _encodeJson(Map<String, dynamic> value) => jsonEncode(value);

Map<String, dynamic>? _decodeJson(String raw) {
  try {
    final decoded = jsonDecode(raw);
    return decoded is Map<String, dynamic> ? decoded : null;
  } catch (_) {
    return null;
  }
}

class CacheService {
  CacheService._();
  static final CacheService instance = CacheService._();

  Directory? _root;
  String _scope = '_none';

  /// Which server's cache reads and writes go to. Every cached payload
  /// (projects, sessions, messages, files) belongs to one server; without
  /// this, an unreachable server would show the previous server's data.
  set scope(String? serverId) => _scope = (serverId == null || serverId.isEmpty)
      ? '_none'
      : serverId.replaceAll(RegExp(r'[^A-Za-z0-9_.-]'), '_');

  Future<Directory> get _base async {
    if (_root != null) return _root!;
    final appDir = await getApplicationDocumentsDirectory();
    _root = Directory('${appDir.path}/cache/servers');
    final legacy = Directory('${appDir.path}/cache/v2');
    if (await legacy.exists()) {
      try {
        await legacy.delete(recursive: true);
      } catch (_) {}
    }
    return _root!;
  }

  Future<Directory> get _dir async {
    final dir = Directory('${(await _base).path}/$_scope');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// Deletes everything cached for [serverId] — when that server is removed.
  Future<void> deleteScope(String serverId) async {
    final previous = _scope;
    scope = serverId;
    final name = _scope;
    _scope = previous;
    try {
      final dir = Directory('${(await _base).path}/$name');
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {}
  }

  Future<void> write(String key, Map<String, dynamic> data) async {
    final dir = await _dir;
    final file = File('${dir.path}/$key');
    await file.parent.create(recursive: true);
    final envelope = {
      'timestamp': DateTime.now().millisecondsSinceEpoch,
      'data': data,
    };
    // Encode off the UI isolate: serialising a whole message list (including
    // every tool output blob) is easily a multi-frame stall on the main isolate,
    // and this runs while responses are streaming.
    final encoded = await compute(_encodeJson, envelope);
    await file.writeAsString(encoded);
  }

  Future<Map<String, dynamic>?> read(
    String key, {
    Duration maxAge = const Duration(hours: 24),
  }) async {
    try {
      final dir = await _dir;
      final file = File('${dir.path}/$key');
      if (!await file.exists()) return null;
      final raw = await file.readAsString();
      // Decode inline: compute() isolate spawn costs 1-2s on low-end devices,
      // which dominates even for large payloads. Inline jsonDecode of ~1MB
      // takes ~200ms — far better than 1800ms via compute().
      final envelope = _decodeJson(raw);
      if (envelope == null) return null;
      final ts = envelope['timestamp'] as int?;
      if (ts != null) {
        final age = DateTime.now().millisecondsSinceEpoch - ts;
        if (age > maxAge.inMilliseconds) return null;
      }
      return envelope['data'] as Map<String, dynamic>?;
    } catch (_) {
      return null;
    }
  }

  Future<void> delete(String key) async {
    try {
      final dir = await _dir;
      final file = File('${dir.path}/$key');
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  Future<void> clear() async {
    try {
      final dir = await _dir;
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {}
  }
}

/// Cache first, network second — the offline-first read path.
///
/// Emits the cached value immediately when one exists (no loading state where
/// stale data would do), then fetches and emits the fresh value. A fetch
/// failure is silent when something was already served — the stale data stays
/// up and the offline banner explains why — and is an error only when there was
/// nothing to show. An empty cached list counts as no cache: flashing an empty
/// state and then filling it reads worse than a loader.
Stream<List<T>> cacheFirstThenFetch<T>({
  required Future<List<T>?> Function() readCache,
  required Future<List<T>> Function() fetch,
}) async* {
  List<T>? cached;
  try {
    cached = await readCache();
  } catch (_) {
    // A corrupt cache must never block the network path.
  }
  final served = cached != null && cached.isNotEmpty;
  if (cached != null && cached.isNotEmpty) yield cached;
  try {
    yield await fetch();
  } catch (_) {
    if (!served) rethrow;
  }
}
