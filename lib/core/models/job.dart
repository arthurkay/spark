class BackgroundJob {
  const BackgroundJob({
    required this.id,
    required this.kind,
    required this.sessionID,
    required this.status,
    this.title,
    this.childSessionID,
    this.agent,
    this.description,
    this.command,
    this.started,
    this.completed,
  });

  final String id;
  final String kind;
  final String sessionID;
  final String status;
  final String? title;
  final String? childSessionID;
  final String? agent;
  final String? description;
  final String? command;
  final int? started;
  final int? completed;

  bool get isRunning => status == 'running';

  factory BackgroundJob.fromJson(Map<String, dynamic> json) {
    final time = json['time'];
    int? millis(Object? v) => v is num ? v.toInt() : null;
    return BackgroundJob(
      id: (json['id'] ?? '').toString(),
      kind: (json['kind'] ?? '').toString(),
      sessionID: (json['sessionID'] ?? '').toString(),
      status: (json['status'] ?? 'running').toString(),
      title: json['title'] as String?,
      childSessionID: json['childSessionID'] as String?,
      agent: json['agent'] as String?,
      description: json['description'] as String?,
      command: json['command'] as String?,
      started: time is Map ? millis(time['started']) : null,
      completed: time is Map ? millis(time['completed']) : null,
    );
  }
}
