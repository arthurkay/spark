import 'package:flutter_test/flutter_test.dart';
import 'package:spark/core/models/message_id.dart';
import 'package:spark/core/storage/message_queue.dart';

void main() {
  test('matches the server encoding of time', () {
    final at = DateTime.fromMillisecondsSinceEpoch(1797447201994);
    final id = newMessageId(now: at);
    expect(id, matches(RegExp(r'^msg_28033b4ca00[0-9a-f][0-9A-Za-z]{14}$')));
  });

  test('ids ascend, even within one millisecond', () {
    final at = DateTime.fromMillisecondsSinceEpoch(1797447201994);
    final ids = [for (var i = 0; i < 5; i++) newMessageId(now: at)];
    final hex = [for (final id in ids) id.substring(4, 16)];
    expect([...hex]..sort(), hex);
    expect(hex.toSet(), hasLength(5));
    final later = newMessageId(now: at.add(const Duration(milliseconds: 1)));
    expect(later.substring(4, 16).compareTo(hex.last), greaterThan(0));
  });

  test('a queued message keeps its prompt id across a reload', () {
    final msg = QueuedMessage(sessionId: 's', text: 't', timestamp: 1)
      ..promptId = 'msg_abc';
    expect(QueuedMessage.fromJson(msg.toJson()).promptId, 'msg_abc');
    final fresh = QueuedMessage(sessionId: 's', text: 't', timestamp: 1);
    expect(QueuedMessage.fromJson(fresh.toJson()).promptId, isNull);
  });
}
