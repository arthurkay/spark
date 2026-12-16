/// An input request from the agent (opencode v2 `Form.Info`). The agent's
/// `question` tool arrives as a form whose `metadata.kind` is `question`.
class FormRequest {
  const FormRequest({
    required this.id,
    required this.sessionID,
    required this.title,
    this.fields = const [],
    this.metadata = const {},
    this.directory,
  });

  final String id;
  final String sessionID;
  final String title;
  final List<FormFieldSpec> fields;
  final Map<String, dynamic> metadata;

  /// Project directory the form was listed under; null when it came off the
  /// event stream.
  final String? directory;

  bool get isQuestion => metadata['kind'] == 'question';

  Map<dynamic, dynamic>? get _tool =>
      metadata['tool'] is Map ? metadata['tool'] as Map : null;

  /// The assistant message whose tool call raised this form, if any.
  String? get toolMessageID => _tool?['messageID'] as String?;

  /// The tool call that raised this form, if any.
  String? get toolCallID => _tool?['id'] as String?;

  FormRequest copyWith({String? directory}) => FormRequest(
    id: id,
    sessionID: sessionID,
    title: title,
    fields: fields,
    metadata: metadata,
    directory: directory ?? this.directory,
  );

  factory FormRequest.fromJson(Map<String, dynamic> json, {String? directory}) {
    return FormRequest(
      id: (json['id'] ?? '').toString(),
      sessionID: (json['sessionID'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      fields: (json['fields'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(FormFieldSpec.fromJson)
          .toList(),
      metadata: json['metadata'] is Map
          ? Map<String, dynamic>.from(json['metadata'] as Map)
          : const {},
      directory: directory,
    );
  }
}

class FormOption {
  const FormOption({
    required this.value,
    required this.label,
    this.description,
  });

  final String value;
  final String label;
  final String? description;

  factory FormOption.fromJson(Map<String, dynamic> json) {
    final value = (json['value'] ?? json['label'] ?? '').toString();
    return FormOption(
      value: value,
      label: (json['label'] ?? value).toString(),
      description: json['description'] as String?,
    );
  }
}

/// A `when` clause: the field applies only if the answer for [key] equals
/// (`eq`) or differs from (`neq`) [value].
class FormCondition {
  const FormCondition({required this.key, required this.op, this.value});

  final String key;
  final String op;
  final Object? value;

  bool holds(Map<String, Object?> answers) {
    final current = answers[key];
    final equal = current == value;
    return op == 'neq' ? !equal : equal;
  }

  factory FormCondition.fromJson(Map<String, dynamic> json) => FormCondition(
    key: (json['key'] ?? '').toString(),
    op: (json['op'] ?? 'eq').toString(),
    value: json['value'],
  );
}

/// One field of a [FormRequest]. [type] is `string`, `number`, `integer`,
/// `boolean`, `multiselect` or `external`.
class FormFieldSpec {
  const FormFieldSpec({
    required this.key,
    required this.type,
    this.title,
    this.description,
    this.required = false,
    this.hidden = false,
    this.when = const [],
    this.options = const [],
    this.custom = false,
    this.format,
    this.placeholder,
    this.pattern,
    this.minLength,
    this.maxLength,
    this.minimum,
    this.maximum,
    this.minItems,
    this.maxItems,
    this.defaultValue,
    this.url,
  });

  final String key;
  final String type;
  final String? title;
  final String? description;
  final bool required;
  final bool hidden;
  final List<FormCondition> when;
  final List<FormOption> options;

  /// Whether a free-text answer is allowed alongside [options].
  final bool custom;
  final String? format;
  final String? placeholder;
  final String? pattern;
  final int? minLength;
  final int? maxLength;
  final num? minimum;
  final num? maximum;
  final int? minItems;
  final int? maxItems;
  final Object? defaultValue;

  /// For `external` fields: where the user completes this step.
  final String? url;

  bool get isChoice => type == 'string' && options.isNotEmpty;

  bool visibleFor(Map<String, Object?> answers) =>
      !hidden && when.every((c) => c.holds(answers));

  factory FormFieldSpec.fromJson(Map<String, dynamic> json) {
    num? number(dynamic v) => v is num ? v : null;
    int? integer(dynamic v) => v is num ? v.toInt() : null;
    return FormFieldSpec(
      key: (json['key'] ?? '').toString(),
      type: (json['type'] ?? 'string').toString(),
      title: json['title'] as String?,
      description: json['description'] as String?,
      required: json['required'] == true,
      hidden: json['hidden'] == true,
      when: (json['when'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(FormCondition.fromJson)
          .toList(),
      options: (json['options'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(FormOption.fromJson)
          .toList(),
      custom: json['custom'] == true,
      format: json['format'] as String?,
      placeholder: json['placeholder'] as String?,
      pattern: json['pattern'] as String?,
      minLength: integer(json['minLength']),
      maxLength: integer(json['maxLength']),
      minimum: number(json['minimum']),
      maximum: number(json['maximum']),
      minItems: integer(json['minItems']),
      maxItems: integer(json['maxItems']),
      defaultValue: json['default'],
      url: json['url'] as String?,
    );
  }
}

/// Why [value] is not an acceptable answer for [field], or null when it is.
/// An absent value is only an error for a required field.
String? validateFormValue(FormFieldSpec field, Object? value) {
  if (field.type == 'external') {
    return value == true ? null : 'Open the link to continue';
  }
  final empty =
      value == null ||
      (value is String && value.trim().isEmpty) ||
      (value is List && value.isEmpty);
  if (empty) return field.required ? 'Required' : null;
  switch (field.type) {
    case 'string':
      final s = value as String;
      if (field.minLength != null && s.length < field.minLength!) {
        return 'At least ${field.minLength} characters';
      }
      if (field.maxLength != null && s.length > field.maxLength!) {
        return 'At most ${field.maxLength} characters';
      }
      if (field.pattern != null) {
        try {
          if (!RegExp(field.pattern!).hasMatch(s)) return 'Invalid format';
        } on FormatException {
          // A pattern Dart can't compile is the server's to enforce.
        }
      }
      if (field.isChoice &&
          !field.custom &&
          !field.options.any((o) => o.value == s)) {
        return 'Pick one of the options';
      }
      return null;
    case 'number':
    case 'integer':
      if (value is! num) return 'Enter a number';
      if (field.type == 'integer' && value != value.roundToDouble()) {
        return 'Enter a whole number';
      }
      if (field.minimum != null && value < field.minimum!) {
        return 'At least ${field.minimum}';
      }
      if (field.maximum != null && value > field.maximum!) {
        return 'At most ${field.maximum}';
      }
      return null;
    case 'multiselect':
      final list = value as List;
      if (field.minItems != null && list.length < field.minItems!) {
        return 'Pick at least ${field.minItems}';
      }
      if (field.maxItems != null && list.length > field.maxItems!) {
        return 'Pick at most ${field.maxItems}';
      }
      return null;
    default:
      return null;
  }
}

/// The answer map to send for [form]: only fields currently visible and
/// answered. The server requires every visible `external` field to be
/// acknowledged with `true`, which the sheet records when its link is opened.
Map<String, Object> buildFormAnswer(
  FormRequest form,
  Map<String, Object?> values,
) {
  final out = <String, Object>{};
  for (final field in form.fields) {
    if (!field.visibleFor(values)) continue;
    if (field.type == 'external') {
      if (values[field.key] == true) out[field.key] = true;
      continue;
    }
    final v = values[field.key];
    if (v == null) continue;
    if (v is String && v.trim().isEmpty) continue;
    if (v is List && v.isEmpty) continue;
    out[field.key] = v is String ? v.trim() : v;
  }
  return out;
}
