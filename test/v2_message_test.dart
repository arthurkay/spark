import 'package:flutter_test/flutter_test.dart';
import 'package:spark/core/models/message.dart';
import 'package:spark/features/chat/chat_provider.dart';

MessageWithParts _v2(Map<String, dynamic> json) =>
    MessageWithParts.fromV2(json, sessionId: 'ses_1');

void main() {
  group('MessageWithParts.fromV2', () {
    test('user item becomes a text part plus file parts', () {
      final m = _v2({
        'id': 'msg_u',
        'type': 'user',
        'text': 'hello',
        'time': {'created': 1},
        'files': [
          {
            'data': 'AAAA',
            'mime': 'image/png',
            'name': 'a.png',
            'source': {'type': 'inline'},
          },
        ],
      });
      expect(m.info.role, 'user');
      expect(m.info.sessionID, 'ses_1');
      expect(m.parts.map((p) => p.type), ['text', 'file']);
      expect(m.parts.first.text, 'hello');
      expect(m.parts.first.id, 'msg_u:text');
      expect(m.parts.last.raw['url'], 'data:image/png;base64,AAAA');
    });

    test('assistant blocks get per-type ordinals matching v2BlockId', () {
      final m = _v2({
        'id': 'msg_a',
        'type': 'assistant',
        'time': {'created': 1, 'completed': 2},
        'model': {'id': 'gpt', 'providerID': 'openai'},
        'agent': 'build',
        'finish': 'stop',
        'content': [
          {'type': 'reasoning', 'text': 'think'},
          {'type': 'text', 'text': 'one'},
          {
            'type': 'tool',
            'id': 'call_1',
            'name': 'shell',
            'state': {
              'status': 'completed',
              'input': {'command': 'ls'},
              'content': [
                {'type': 'text', 'text': 'a.txt'},
              ],
              'metadata': {'exit': 0},
            },
          },
          {'type': 'text', 'text': 'two'},
        ],
      });
      expect(m.info.role, 'assistant');
      expect(m.info.modelID, 'gpt');
      expect(m.info.providerID, 'openai');
      expect(m.info.timeCompleted, 2);
      expect(m.info.finish, 'stop');
      expect(m.parts.map((p) => p.id), [
        v2BlockId('msg_a', 'reasoning', 0),
        v2BlockId('msg_a', 'text', 0),
        'call_1',
        v2BlockId('msg_a', 'text', 1),
      ]);
      final tool = m.parts[2];
      expect(tool.toolName, 'bash');
      final state = tool.raw['state'] as Map<String, dynamic>;
      expect(state['status'], 'completed');
      expect(state['input'], {'command': 'ls'});
      expect(state['output'], 'a.txt');
      expect(tool.raw['callID'], 'call_1');
      expect(tool.raw['messageID'], 'msg_a');
    });

    test('streaming tool state maps to pending; errors flatten to text', () {
      final streaming = v2ToolPartJson(
        callId: 'c',
        name: 'subagent',
        messageId: 'm',
        state: {'status': 'streaming'},
      );
      expect(streaming['tool'], 'task');
      expect((streaming['state'] as Map)['status'], 'pending');

      final failed = v2ToolPartJson(
        callId: 'c',
        name: 'write',
        messageId: 'm',
        state: {
          'status': 'error',
          'input': {'path': 'x'},
          'error': {'type': 'denied', 'message': 'Permission denied'},
        },
      );
      expect((failed['state'] as Map)['error'], 'Permission denied');
    });

    test('aborted assistant is not generating and reads as aborted', () {
      final m = _v2({
        'id': 'msg_a',
        'type': 'assistant',
        'time': {'created': 1},
        'content': [],
        'error': {'type': 'aborted', 'message': 'Aborted'},
      });
      expect(m.info.wasAborted, isTrue);
      expect(isTailGenerating([m]), isFalse);
    });

    test('a finished shell item without time.completed is not in progress', () {
      final m = _v2({
        'id': 'msg_s',
        'type': 'shell',
        'shellID': 'shl_1',
        'command': 'ls',
        'status': 'exited',
        'exit': 0,
        'time': {'created': 5},
        'output': {'output': 'a.txt', 'cursor': 0, 'size': 5},
      });
      expect(m.info.timeCompleted, isNotNull);
      expect(isTailGenerating([m]), isFalse);
      expect(m.parts.single.toolName, 'bash');
      expect((m.parts.single.raw['state'] as Map)['output'], 'a.txt');
    });

    test('a running shell item is in progress', () {
      final m = _v2({
        'id': 'msg_s',
        'type': 'shell',
        'command': 'sleep 9',
        'status': 'running',
        'time': {'created': 5},
      });
      expect(m.info.timeCompleted, isNull);
      expect(isTailGenerating([m]), isTrue);
    });

    test('non-turn items keep their v2 type as role and have no parts', () {
      final idle = _v2({
        'id': 'msg_i',
        'type': 'idle',
        'outcome': 'succeeded',
        'time': {'created': 3},
      });
      expect(idle.info.role, 'idle');
      expect(idle.info.isTurn, isFalse);
      expect(idle.info.outcome, 'succeeded');
      expect(idle.parts, isEmpty);
    });
  });

  group('v2Error', () {
    test('maps type/message/status to name/data', () {
      final e = v2Error({
        'type': 'api',
        'message': 'Rate limited',
        'status': 429,
        'retryAfterMs': 1000,
      })!;
      expect(e['name'], 'api');
      expect(e['data'], {
        'message': 'Rate limited',
        'statusCode': 429,
        'retryAfterMs': 1000,
      });
    });

    test('a 429 or 5xx is retryable', () {
      MessageInfo withStatus(int status) => MessageInfo(
        id: 'm',
        role: 'assistant',
        error: v2Error({'type': 'api', 'status': status}),
      );
      expect(withStatus(429).hasRetryableError, isTrue);
      expect(withStatus(503).hasRetryableError, isTrue);
      expect(withStatus(400).hasRetryableError, isFalse);
    });

    test('non-map input is null', () {
      expect(v2Error(null), isNull);
      expect(v2Error('boom'), isNull);
    });
  });

  test('v2ToolOutput joins text and names files', () {
    expect(
      v2ToolOutput([
        {'type': 'text', 'text': 'done'},
        {'type': 'file', 'uri': 'file:///x', 'name': 'x.png'},
      ]),
      'done\nx.png',
    );
    expect(v2ToolOutput(null), '');
  });
}
