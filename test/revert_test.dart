import 'package:flutter_test/flutter_test.dart';
import 'package:spark/core/models/message.dart';
import 'package:spark/core/models/session.dart';
import 'package:spark/features/chat/chat_provider.dart';

MessageWithParts _msg(String id, String role) => MessageWithParts(
  info: MessageInfo(id: id, role: role),
  parts: const [],
);

void main() {
  test('a staged revert is read from the session', () {
    final s = Session.fromJson({
      'id': 'ses_1',
      'revert': {'messageID': 'msg_b', 'snapshot': 'abc', 'files': []},
    });
    expect(s.revertMessageId, 'msg_b');
    expect(Session.fromJson(s.toJson()).revertMessageId, 'msg_b');
    expect(Session.fromJson({'id': 'ses_1'}).revertMessageId, isNull);
  });

  test('the transcript stops before the undone message', () {
    final all = [
      _msg('msg_a', 'user'),
      _msg('msg_a2', 'assistant'),
      _msg('msg_b', 'user'),
      _msg('msg_b2', 'assistant'),
    ];
    expect(messagesBeforeRevert(all, 'msg_b').map((m) => m.info.id), [
      'msg_a',
      'msg_a2',
    ]);
    expect(messagesBeforeRevert(all, null), all);
    expect(messagesBeforeRevert(all, 'msg_unknown'), all);
  });
}
