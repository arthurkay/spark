import 'package:flutter_test/flutter_test.dart';
import 'package:spark/core/api/form_provider.dart';
import 'package:spark/core/models/form.dart';

FormRequest _form(
  List<Map<String, dynamic>> fields, {
  Map<String, dynamic>? metadata,
}) => FormRequest.fromJson({
  'id': 'frm_1',
  'sessionID': 'ses_1',
  'title': 'Setup',
  'metadata': metadata ?? {},
  'fields': fields,
});

FormFieldSpec _field(Map<String, dynamic> json) =>
    FormFieldSpec.fromJson({'key': 'k', ...json});

void main() {
  group('FormRequest.fromJson', () {
    test('question form exposes its tool link', () {
      final form = _form(
        [
          {
            'key': 'q0',
            'type': 'string',
            'title': 'Color',
            'description': 'Pick a color',
            'custom': true,
            'options': [
              {'value': 'blue', 'label': 'Blue', 'description': 'calm'},
              {'value': 'red', 'label': 'Red'},
            ],
          },
        ],
        metadata: {
          'kind': 'question',
          'tool': {'messageID': 'msg_1', 'id': 'call_1'},
        },
      );
      expect(form.isQuestion, isTrue);
      expect(form.toolMessageID, 'msg_1');
      expect(form.toolCallID, 'call_1');
      final f = form.fields.single;
      expect(f.isChoice, isTrue);
      expect(f.custom, isTrue);
      expect(f.options.map((o) => o.value), ['blue', 'red']);
      expect(f.options.first.description, 'calm');
    });

    test('plain form is not a question', () {
      final form = _form([
        {'key': 'a', 'type': 'boolean'},
      ]);
      expect(form.isQuestion, isFalse);
      expect(form.toolCallID, isNull);
    });
  });

  group('validateFormValue', () {
    test('required vs optional empties', () {
      final req = _field({'type': 'string', 'required': true});
      final opt = _field({'type': 'string'});
      expect(validateFormValue(req, null), 'Required');
      expect(validateFormValue(req, '  '), 'Required');
      expect(validateFormValue(opt, null), isNull);
      expect(
        validateFormValue(_field({'type': 'multiselect', 'options': []}), []),
        isNull,
      );
    });

    test('string length and pattern', () {
      final f = _field({
        'type': 'string',
        'minLength': 2,
        'maxLength': 4,
        'pattern': r'^[a-z]+$',
      });
      expect(validateFormValue(f, 'a'), isNotNull);
      expect(validateFormValue(f, 'abcde'), isNotNull);
      expect(validateFormValue(f, 'AB'), 'Invalid format');
      expect(validateFormValue(f, 'abc'), isNull);
    });

    test('an uncompilable pattern is left to the server', () {
      final f = _field({'type': 'string', 'pattern': '(?<'});
      expect(validateFormValue(f, 'anything'), isNull);
    });

    test('choice without custom must be one of the options', () {
      final options = [
        {'value': 'a', 'label': 'A'},
      ];
      final strict = _field({'type': 'string', 'options': options});
      final loose = _field({
        'type': 'string',
        'options': options,
        'custom': true,
      });
      expect(validateFormValue(strict, 'zzz'), isNotNull);
      expect(validateFormValue(strict, 'a'), isNull);
      expect(validateFormValue(loose, 'zzz'), isNull);
    });

    test('number and integer bounds', () {
      final n = _field({'type': 'number', 'minimum': 1, 'maximum': 10});
      final i = _field({'type': 'integer'});
      expect(validateFormValue(n, 'x'), 'Enter a number');
      expect(validateFormValue(n, 0), isNotNull);
      expect(validateFormValue(n, 11), isNotNull);
      expect(validateFormValue(n, 2.5), isNull);
      expect(validateFormValue(i, 2.5), 'Enter a whole number');
      expect(validateFormValue(i, 2), isNull);
    });

    test('multiselect item counts', () {
      final f = _field({
        'type': 'multiselect',
        'options': [],
        'minItems': 1,
        'maxItems': 2,
      });
      expect(validateFormValue(f, ['a', 'b', 'c']), isNotNull);
      expect(validateFormValue(f, ['a']), isNull);
    });
  });

  group('visibility and buildFormAnswer', () {
    final form = _form([
      {'key': 'mode', 'type': 'string'},
      {
        'key': 'detail',
        'type': 'string',
        'when': [
          {'key': 'mode', 'op': 'eq', 'value': 'advanced'},
        ],
      },
      {
        'key': 'skip',
        'type': 'boolean',
        'when': [
          {'key': 'mode', 'op': 'neq', 'value': 'advanced'},
        ],
      },
      {'key': 'secret', 'type': 'string', 'hidden': true},
      {'key': 'docs', 'type': 'external', 'url': 'https://example.com'},
      {'key': 'tags', 'type': 'multiselect', 'options': []},
    ]);

    test('when conditions gate visibility', () {
      final detail = form.fields[1];
      final skip = form.fields[2];
      expect(detail.visibleFor({'mode': 'advanced'}), isTrue);
      expect(detail.visibleFor({'mode': 'basic'}), isFalse);
      expect(skip.visibleFor({'mode': 'basic'}), isTrue);
      expect(form.fields[3].visibleFor({}), isFalse);
    });

    test('only visible, answered fields are sent', () {
      final answer = buildFormAnswer(form, {
        'mode': '  basic ',
        'detail': 'ignored because hidden by when',
        'skip': false,
        'secret': 'x',
        'tags': <String>[],
      });
      expect(answer, {'mode': 'basic', 'skip': false});
    });

    test('an opened external field is acknowledged with true', () {
      expect(buildFormAnswer(form, {'docs': true}), {'docs': true});
      expect(buildFormAnswer(form, {'docs': 'clicked'}), isEmpty);
    });

    test('an external field must be opened before submitting', () {
      final docs = form.fields.firstWhere((f) => f.type == 'external');
      expect(validateFormValue(docs, null), isNotNull);
      expect(validateFormValue(docs, true), isNull);
    });
  });

  group('formForTool', () {
    FormRequest q(String id, String msg, String call) => FormRequest.fromJson({
      'id': id,
      'sessionID': 's',
      'title': 'Questions',
      'metadata': {
        'kind': 'question',
        'tool': {'messageID': msg, 'id': call},
      },
      'fields': [
        {'key': 'q0', 'type': 'string'},
      ],
    });

    test('prefers an exact call id over a message id match', () {
      final pending = {
        'frm_a': q('frm_a', 'msg_1', 'call_a'),
        'frm_b': q('frm_b', 'msg_1', 'call_b'),
      };
      expect(
        formForTool(pending, messageID: 'msg_1', callID: 'call_b')?.id,
        'frm_b',
      );
      expect(
        formForTool(pending, messageID: 'msg_1', callID: 'nope')?.id,
        'frm_a',
      );
      expect(formForTool(pending, messageID: 'x', callID: 'y'), isNull);
    });
  });
}
