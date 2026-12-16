import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spark/core/storage/cache_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('spark_cache_test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => tmp.path,
        );
  });

  tearDown(() async {
    CacheService.instance.scope = null;
    await tmp.delete(recursive: true);
  });

  test('each server reads only its own cache', () async {
    final cache = CacheService.instance;
    cache.scope = 'server-a';
    await cache.write('projects/list.json', {'from': 'a'});
    cache.scope = 'server-b';
    expect(await cache.read('projects/list.json'), isNull);
    await cache.write('projects/list.json', {'from': 'b'});
    cache.scope = 'server-a';
    expect(await cache.read('projects/list.json'), {'from': 'a'});
  });

  test('removing a server deletes only its cache', () async {
    final cache = CacheService.instance;
    cache.scope = 'server-a';
    await cache.write('k.json', {'v': 1});
    cache.scope = 'server-b';
    await cache.write('k.json', {'v': 2});
    await cache.deleteScope('server-a');
    expect(await cache.read('k.json'), {'v': 2});
    cache.scope = 'server-a';
    expect(await cache.read('k.json'), isNull);
  });
}
