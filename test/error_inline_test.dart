import 'package:flutter_test/flutter_test.dart';
import 'package:spark/core/models/message.dart';
import 'package:spark/features/chat/chat_provider.dart';

const _limit = 'Free usage limit reached.';

MessageWithParts _user(String id) => MessageWithParts(
  info: MessageInfo(id: id, role: 'user'),
  parts: const [],
);

MessageWithParts _failed(String id) => MessageWithParts(
  info: MessageInfo(
    id: id,
    role: 'assistant',
    error: const {
      'name': 'provider.free-limit',
      'data': {'message': _limit, 'statusCode': 429},
    },
  ),
  parts: const [],
);

void main() {
  test('the failed reply already shows the error inline', () {
    final messages = [_user('msg_a'), _failed('msg_b')];
    expect(errorShownInline(messages, _limit, null), isTrue);
    expect(
      errorShownInline(messages, 'other text', 'provider.free-limit'),
      isTrue,
    );
  });

  test('errors without an inline card stay in the composer', () {
    final failedThenSent = [_user('msg_a'), _failed('msg_b'), _user('msg_c')];
    expect(errorShownInline(failedThenSent, _limit, null), isFalse);
    final messages = [_user('msg_a'), _failed('msg_b')];
    expect(errorShownInline(messages, 'Could not send', 'SendError'), isFalse);
    expect(errorShownInline(messages, null, null), isFalse);
  });
}
