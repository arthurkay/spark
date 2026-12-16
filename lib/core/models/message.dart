class MessageInfo {
  const MessageInfo({
    required this.id,
    required this.role,
    this.sessionID,
    this.modelID,
    this.providerID,
    this.agent,
    this.mode,
    this.time,
    this.error,
    this.finish,
    this.outcome,
  });

  final String id;

  /// `user` or `assistant` for conversation turns. Other v2 transcript items
  /// keep their own type here (`idle`, `model-switched`, `synthetic`, …) and
  /// render nothing.
  final String role;
  final String? sessionID;
  final String? modelID;
  final String? providerID;
  final String? agent;
  final String? mode;
  final Map<String, dynamic>? time;
  final Map<String, dynamic>? error;

  /// Why an assistant step stopped: `stop`, `tool-calls`, `length`, `error`…
  final String? finish;

  /// For an `idle` item: how the turn ended — `succeeded`, `failed` or
  /// `interrupted`.
  final String? outcome;

  bool get isTurn => role == 'user' || role == 'assistant';

  int? get timeCreated {
    final t = time?['created'];
    return t is int ? t : null;
  }

  int? get timeCompleted {
    final t = time?['completed'];
    return t is int ? t : null;
  }

  String? get errorMessage {
    if (error == null) return null;
    final data = error!['data'];
    if (data is Map<String, dynamic>) {
      final message = data['message'];
      if (message is String && message.isNotEmpty) return message;
    }
    return error!['name']?.toString();
  }

  bool get hasRetryableError {
    if (error == null) return false;
    final status = errorStatusCode;
    return status == 429 || (status != null && status >= 500);
  }

  /// The server's error tag, e.g. `provider.free-limit`, `aborted`.
  String? get errorName => error?['name']?.toString();

  int? get errorStatusCode {
    final data = error?['data'];
    if (data is Map<String, dynamic> && data['statusCode'] is int) {
      return data['statusCode'] as int;
    }
    return null;
  }

  /// An errored turn is over, whatever the reason.
  bool get hasError => error != null;

  /// The user pressed stop. Terminal, but not worth an error banner.
  bool get wasAborted =>
      errorName == 'aborted' || errorName == 'MessageAbortedError';

  MessageInfo copyWith({
    Map<String, dynamic>? time,
    Map<String, dynamic>? error,
    String? finish,
  }) {
    return MessageInfo(
      id: id,
      role: role,
      sessionID: sessionID,
      modelID: modelID,
      providerID: providerID,
      agent: agent,
      mode: mode,
      time: time ?? this.time,
      error: error ?? this.error,
      finish: finish ?? this.finish,
      outcome: outcome,
    );
  }

  factory MessageInfo.fromJson(Map<String, dynamic> json) {
    String? modelID = json['modelID'] as String?;
    String? providerID = json['providerID'] as String?;
    final modelObj = json['model'];
    if (modelObj is Map<String, dynamic>) {
      modelID ??= modelObj['modelID'] as String?;
      providerID ??= modelObj['providerID'] as String?;
    }
    final time = json['time'];
    final error = json['error'];
    return MessageInfo(
      id: (json['id'] ?? '').toString(),
      role: (json['role'] ?? 'assistant').toString(),
      sessionID: json['sessionID'] as String?,
      modelID: modelID,
      providerID: providerID,
      agent: json['agent'] as String?,
      mode: json['mode'] as String?,
      time: time is Map<String, dynamic> ? time : null,
      error: error is Map<String, dynamic> ? error : null,
      finish: json['finish'] as String?,
      outcome: json['outcome'] as String?,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'role': role,
    if (sessionID != null) 'sessionID': sessionID,
    if (modelID != null) 'modelID': modelID,
    if (providerID != null) 'providerID': providerID,
    if (agent != null) 'agent': agent,
    if (mode != null) 'mode': mode,
    if (time != null) 'time': time,
    if (error != null) 'error': error,
    if (finish != null) 'finish': finish,
    if (outcome != null) 'outcome': outcome,
  };
}

class MessagePart {
  const MessagePart({
    required this.id,
    required this.type,
    this.text,
    this.toolName,
    this.state,
    this.raw = const {},
  });

  final String id;
  final String type;
  final String? text;
  final String? toolName;
  final String? state;
  final Map<String, dynamic> raw;

  factory MessagePart.fromJson(Map<String, dynamic> json) {
    final stateObj = json['state'];
    String? state;
    if (stateObj is Map<String, dynamic>) {
      state = stateObj['status'] as String?;
    } else if (stateObj is String) {
      state = stateObj;
    }
    return MessagePart(
      id: (json['id'] ?? json['partID'] ?? '').toString(),
      type: (json['type'] ?? 'unknown').toString(),
      text: json['text'] as String?,
      toolName: json['tool'] as String? ?? json['toolName'] as String?,
      state: state,
      raw: json,
    );
  }

  Map<String, dynamic> toJson() => raw;
}

class MessageWithParts {
  MessageWithParts({required this.info, required this.parts});

  final MessageInfo info;
  final List<MessagePart> parts;

  /// Reads the app's own cached form (what [toJson] writes).
  factory MessageWithParts.fromJson(Map<String, dynamic> json) {
    final partsJson = (json['parts'] as List<dynamic>? ?? [])
        .whereType<Map<String, dynamic>>()
        .map(MessagePart.fromJson)
        .toList();
    return MessageWithParts(
      info: MessageInfo.fromJson(json['info'] as Map<String, dynamic>),
      parts: partsJson,
    );
  }

  /// Converts one opencode v2 transcript item into the app's message shape.
  factory MessageWithParts.fromV2(
    Map<String, dynamic> json, {
    String? sessionId,
  }) {
    final id = (json['id'] ?? '').toString();
    final type = (json['type'] ?? '').toString();
    final time = json['time'] is Map<String, dynamic>
        ? json['time'] as Map<String, dynamic>
        : null;
    final model = json['model'] is Map<String, dynamic>
        ? json['model'] as Map<String, dynamic>
        : null;
    final error = v2Error(json['error']);

    MessageInfo info({required String role}) => MessageInfo(
      id: id,
      role: role,
      sessionID: sessionId,
      modelID: model?['id'] as String?,
      providerID: model?['providerID'] as String?,
      agent: json['agent'] as String?,
      time: time,
      error: error,
      finish: json['finish'] as String?,
      outcome: json['outcome'] as String?,
    );

    switch (type) {
      case 'user':
        return MessageWithParts(
          info: info(role: 'user'),
          parts: [
            MessagePart.fromJson({
              'id': '$id:text',
              'type': 'text',
              'text': (json['text'] ?? '').toString(),
            }),
            for (final (i, f)
                in (json['files'] as List<dynamic>? ?? const [])
                    .whereType<Map<String, dynamic>>()
                    .indexed)
              MessagePart.fromJson(_v2FilePart('$id:file:$i', f)),
          ],
        );
      case 'assistant':
        final content = (json['content'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .toList();
        final counts = <String, int>{};
        return MessageWithParts(
          info: info(role: 'assistant'),
          parts: [
            for (final block in content)
              v2ContentPart(
                block,
                messageId: id,
                sessionId: sessionId,
                ordinal: counts.update(
                  (block['type'] ?? '').toString(),
                  (n) => n + 1,
                  ifAbsent: () => 0,
                ),
              ),
          ],
        );
      case 'shell':
        final output = json['output'] is Map ? json['output'] as Map : null;
        final status = json['status'] == 'running' ? 'running' : 'completed';
        return MessageWithParts(
          info: info(role: 'assistant').copyWith(
            time: {
              ...?time,
              if (status != 'running')
                'completed': time?['completed'] ?? time?['created'] ?? 0,
            },
          ),
          parts: [
            MessagePart.fromJson({
              'id': (json['shellID'] ?? '$id:shell').toString(),
              'type': 'tool',
              'tool': 'bash',
              'callID': (json['shellID'] ?? id).toString(),
              'messageID': id,
              'sessionID': ?sessionId,
              'state': {
                'status': status,
                'input': {'command': (json['command'] ?? '').toString()},
                'output': (output?['output'] ?? '').toString(),
                'metadata': {'exit': ?json['exit']},
              },
            }),
          ],
        );
      default:
        return MessageWithParts(
          info: info(role: type),
          parts: const [],
        );
    }
  }

  Map<String, dynamic> toJson() => {
    'info': info.toJson(),
    'parts': parts.map((p) => p.toJson()).toList(),
  };
}

/// v2's `{ type, message, status }` error in the `{ name, data }` shape the
/// banner and error card read.
Map<String, dynamic>? v2Error(dynamic raw) {
  if (raw is! Map<String, dynamic>) return null;
  return {
    'name': (raw['type'] ?? raw['name'] ?? 'error').toString(),
    'data': {
      'message': ?raw['message'],
      'statusCode': ?raw['status'],
      'retryAfterMs': ?raw['retryAfterMs'],
    },
  };
}

/// v2 tool names the UI knows under their v1 names.
const _toolAliases = {'shell': 'bash', 'subagent': 'task'};

String v2ToolName(String name) => _toolAliases[name] ?? name;

/// Stable id for the [ordinal]th block of [kind] in a message, so a block
/// built from streaming events keeps its id when a reload replaces it.
String v2BlockId(String messageId, String kind, int ordinal) =>
    '$messageId:$kind:$ordinal';

/// The joined text of a v2 tool result's content blocks.
String v2ToolOutput(dynamic content) {
  if (content is! List) return '';
  final out = StringBuffer();
  for (final c in content.whereType<Map<String, dynamic>>()) {
    if (c['type'] == 'text') {
      out.write(c['text'] ?? '');
    } else if (c['type'] == 'file') {
      if (out.isNotEmpty) out.write('\n');
      out.write(c['name'] ?? c['uri'] ?? '');
    }
  }
  return out.toString();
}

/// One v2 assistant content block as a [MessagePart].
MessagePart v2ContentPart(
  Map<String, dynamic> block, {
  required String messageId,
  String? sessionId,
  required int ordinal,
}) {
  final kind = (block['type'] ?? '').toString();
  switch (kind) {
    case 'text':
    case 'reasoning':
      return MessagePart.fromJson({
        'id': v2BlockId(messageId, kind, ordinal),
        'type': kind,
        'text': (block['text'] ?? '').toString(),
        if (block['time'] is Map) 'time': block['time'],
      });
    case 'tool':
      return MessagePart.fromJson(
        v2ToolPartJson(
          callId: (block['id'] ?? '').toString(),
          name: (block['name'] ?? '').toString(),
          messageId: messageId,
          sessionId: sessionId,
          state: block['state'] is Map<String, dynamic>
              ? block['state'] as Map<String, dynamic>
              : const {},
          time: block['time'],
        ),
      );
    default:
      return MessagePart.fromJson({
        'id': v2BlockId(messageId, kind, ordinal),
        'type': kind,
      });
  }
}

/// A tool part in the v1-style shape the tool chips render: `state.status`,
/// `state.input` (a map), `state.output` (text), `state.metadata`,
/// `state.error` (text).
Map<String, dynamic> v2ToolPartJson({
  required String callId,
  required String name,
  required String messageId,
  String? sessionId,
  required Map<String, dynamic> state,
  dynamic time,
}) {
  final status = (state['status'] ?? 'pending').toString();
  final input = state['input'];
  final error = state['error'];
  return {
    'id': callId,
    'type': 'tool',
    'tool': v2ToolName(name),
    'callID': callId,
    'messageID': messageId,
    'sessionID': ?sessionId,
    'state': {
      'status': status == 'streaming' ? 'pending' : status,
      'input': input is Map<String, dynamic>
          ? input
          : const <String, dynamic>{},
      if (state['content'] != null) 'output': v2ToolOutput(state['content']),
      if (state['metadata'] is Map) 'metadata': state['metadata'],
      if (error is Map) 'error': (error['message'] ?? error['type']).toString(),
      if (time is Map) 'time': time,
    },
  };
}

Map<String, dynamic> _v2FilePart(String id, Map<String, dynamic> f) {
  final mime = (f['mime'] ?? 'application/octet-stream').toString();
  final source = f['source'];
  final url = source is Map && source['type'] == 'uri'
      ? (source['uri'] ?? '').toString()
      : 'data:$mime;base64,${f['data'] ?? ''}';
  return {
    'id': id,
    'type': 'file',
    'mime': mime,
    'filename': (f['name'] ?? 'file').toString(),
    'url': url,
  };
}
