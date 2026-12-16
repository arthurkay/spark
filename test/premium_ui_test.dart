import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spark/features/chat/file_mentions.dart';
import 'package:spark/features/connection/connection_screen.dart';
import 'package:spark/features/sessions/sessions_screen.dart';

void main() {
  group('file mentions', () {
    test('finds the mention at the cursor', () {
      final m = activeMention('look at @lib/ma', 15);
      expect(m?.start, 8);
      expect(m?.query, 'lib/ma');
      expect(activeMention('@', 1)?.query, '');
    });

    test('ignores emails and finished words', () {
      expect(activeMention('mail me@example.com', 19), isNull);
      expect(activeMention('see @file now', 13), isNull);
      expect(activeMention('plain text', 5), isNull);
    });

    test('inserts the picked path and moves the cursor', () {
      const value = TextEditingValue(
        text: 'open @ma please',
        selection: TextSelection.collapsed(offset: 8),
      );
      final next = applyMention(
        value,
        activeMention(value.text, 8)!,
        'lib/main.dart',
      );
      expect(next.text, 'open @lib/main.dart  please');
      expect(next.selection.baseOffset, 'open @lib/main.dart '.length);
    });
  });

  group('server address parsing', () {
    test('reads a full URL with credentials', () {
      final p = parseServerUrl('https://me:s%40cret@box.local:8443')!;
      expect(p.host, 'box.local');
      expect(p.port, 8443);
      expect(p.useHttps, isTrue);
      expect(p.username, 'me');
      expect(p.password, 's@cret');
    });

    test('reads a bare host and port', () {
      final p = parseServerUrl(' 192.168.1.10:4096 ')!;
      expect(p.host, '192.168.1.10');
      expect(p.port, 4096);
      expect(p.useHttps, isFalse);
      expect(p.username, isNull);
    });

    test('defaults the port and rejects junk', () {
      expect(parseServerUrl('http://box.local')!.port, 4096);
      expect(parseServerUrl('https://box.local')!.port, 443);
      expect(parseServerUrl(''), isNull);
      expect(parseServerUrl('hello world'), isNull);
      expect(parseServerUrl('ftp://box.local'), isNull);
    });
  });

  test('relative session times', () {
    final now = DateTime(2026, 1, 10, 12);
    int ago(Duration d) => now.subtract(d).millisecondsSinceEpoch;
    expect(sessionTimeAgo(null, now: now), '');
    expect(
      sessionTimeAgo(ago(const Duration(seconds: 20)), now: now),
      'just now',
    );
    expect(sessionTimeAgo(ago(const Duration(minutes: 5)), now: now), '5m ago');
    expect(sessionTimeAgo(ago(const Duration(hours: 3)), now: now), '3h ago');
    expect(sessionTimeAgo(ago(const Duration(days: 2)), now: now), '2d ago');
    expect(sessionTimeAgo(ago(const Duration(days: 15)), now: now), '2w ago');
  });
}
