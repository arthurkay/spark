import 'dart:convert';

import '../api/opencode_client.dart';
import '../models/message_id.dart';
import '../models/attachment.dart';
import '../models/provider.dart';
import 'cache_service.dart';

const _queueKey = 'send_queue.json';

Map<String, dynamic> queuedAttachmentJson(Attachment a) => {
  'name': a.name,
  'path': a.path,
  'mime': a.mime,
  'bytes': base64Encode(a.bytes),
};

Attachment? _attachmentFromJson(Map<String, dynamic> json) {
  try {
    return Attachment(
      name: (json['name'] ?? 'file').toString(),
      path: (json['path'] ?? '').toString(),
      mime: (json['mime'] ?? 'application/octet-stream').toString(),
      bytes: base64Decode((json['bytes'] ?? '').toString()),
    );
  } on FormatException {
    return null;
  }
}

class QueuedMessage {
  QueuedMessage({
    required this.sessionId,
    required this.text,
    required this.timestamp,
    this.model,
    this.agent,
    this.attachmentData,
    this.promptId,
  });

  final String sessionId;
  final String text;
  final int timestamp;
  final ModelSelection? model;
  final String? agent;
  final List<Map<String, dynamic>>? attachmentData;

  /// Assigned on the first send attempt and kept for every retry, so a send
  /// that reached the server but timed out on the way back is not repeated.
  /// Not assigned at queue time: ids sort by time, and the message belongs
  /// where it is actually sent.
  String? promptId;

  List<Attachment> get attachments => [
    for (final json in attachmentData ?? const <Map<String, dynamic>>[])
      ?_attachmentFromJson(json),
  ];

  Map<String, dynamic> toJson() => {
    'sessionId': sessionId,
    'text': text,
    'timestamp': timestamp,
    if (model != null) 'model': model!.toJson(),
    if (agent != null) 'agent': agent,
    if (attachmentData != null) 'attachments': attachmentData,
    'promptId': ?promptId,
  };

  factory QueuedMessage.fromJson(Map<String, dynamic> json) {
    return QueuedMessage(
      sessionId: json['sessionId'] as String,
      text: json['text'] as String,
      timestamp:
          (json['timestamp'] as num?)?.toInt() ??
          DateTime.now().millisecondsSinceEpoch,
      model: ModelSelection.fromJson(json['model'] as Map<String, dynamic>?),
      agent: json['agent'] as String?,
      attachmentData: (json['attachments'] as List<dynamic>?)
          ?.whereType<Map<String, dynamic>>()
          .toList(),
      promptId: json['promptId'] as String?,
    );
  }
}

/// Messages typed while offline, sent in order once the server is reachable.
///
/// A single instance: the queue is cached in memory, and two instances would
/// each hold their own copy — one draining it while the other writes the
/// already-sent messages back to disk on its next enqueue.
class MessageQueue {
  MessageQueue._();
  static final MessageQueue instance = MessageQueue._();

  final CacheService _cache = CacheService.instance;
  List<QueuedMessage>? _queue;
  Future<void>? _draining;

  Future<List<QueuedMessage>> _load() async {
    if (_queue != null) return _queue!;
    final data = await _cache.read(_queueKey, maxAge: const Duration(days: 30));
    if (data == null) {
      _queue = [];
      return _queue!;
    }
    final list = data['items'] as List<dynamic>? ?? [];
    _queue = list
        .whereType<Map<String, dynamic>>()
        .map(QueuedMessage.fromJson)
        .toList();
    return _queue!;
  }

  Future<void> _save() async {
    final q = _queue ?? [];
    await _cache.write(_queueKey, {'items': q.map((m) => m.toJson()).toList()});
  }

  Future<int> get length async => (await _load()).length;

  Future<void> enqueue(QueuedMessage message) async {
    final q = await _load();
    q.add(message);
    await _save();
  }

  Future<QueuedMessage?> dequeue() async {
    final q = await _load();
    if (q.isEmpty) return null;
    final msg = q.removeAt(0);
    await _save();
    return msg;
  }

  Future<List<QueuedMessage>> peekAll() async => _load();

  Future<void> removeByIndex(int index) async {
    final q = await _load();
    if (index >= 0 && index < q.length) {
      q.removeAt(index);
      await _save();
    }
  }

  Future<void> clear() async {
    _queue = [];
    await _cache.delete(_queueKey);
  }

  /// Sends every queued message; ones that fail stay queued. Concurrent calls
  /// share one pass so nothing is sent twice.
  Future<void> drain(OpencodeClient client) =>
      _draining ??= _drain(client).whenComplete(() => _draining = null);

  Future<void> _drain(OpencodeClient client) async {
    final q = await _load();
    if (q.isEmpty) return;
    final pending = List.of(q);
    final failed = <QueuedMessage>[];
    for (final msg in pending) {
      if (msg.promptId == null) {
        msg.promptId = newMessageId();
        await _save();
      }
      try {
        if (msg.model != null) {
          await client.setSessionModel(msg.sessionId, msg.model!);
        }
        if (msg.agent != null) {
          await client.setSessionAgent(msg.sessionId, msg.agent!);
        }
        await client.prompt(
          sessionId: msg.sessionId,
          text: msg.text,
          attachments: msg.attachments,
          id: msg.promptId,
        );
      } catch (_) {
        failed.add(msg);
      }
    }
    final added = q.skip(pending.length).toList();
    _queue = [...failed, ...added];
    await _save();
  }
}
