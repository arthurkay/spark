class SessionTime {
  const SessionTime({this.created, this.updated, this.archived});

  final int? created;
  final int? updated;
  final int? archived;

  factory SessionTime.fromJson(Map<String, dynamic> json) {
    return SessionTime(
      created: (json['created'] as num?)?.toInt(),
      updated: (json['updated'] as num?)?.toInt(),
      archived: (json['archived'] as num?)?.toInt(),
    );
  }

  Map<String, dynamic> toJson() => {
    if (created != null) 'created': created,
    if (updated != null) 'updated': updated,
    if (archived != null) 'archived': archived,
  };
}

class Session {
  const Session({
    required this.id,
    this.title,
    this.parentID,
    this.directory,
    this.projectID,
    this.time,
    this.revertMessageId,
  });

  final String id;
  final String? title;
  final String? parentID;
  final String? directory;
  final String? projectID;
  final SessionTime? time;

  /// Where a staged undo starts: this message and everything after it are
  /// hidden until the undo is cleared or committed.
  final String? revertMessageId;

  bool get isArchived => time?.archived != null;

  factory Session.fromJson(Map<String, dynamic> json) {
    final timeJson = json['time'];
    final location = json['location'];
    final revert = json['revert'];
    return Session(
      id: (json['id'] ?? '').toString(),
      title: json['title'] as String?,
      parentID: json['parentID'] as String?,
      directory: location is Map
          ? location['directory'] as String?
          : json['directory'] as String?,
      projectID: json['projectID'] as String?,
      time: timeJson is Map<String, dynamic>
          ? SessionTime.fromJson(timeJson)
          : null,
      revertMessageId: revert is Map ? revert['messageID'] as String? : null,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    if (title != null) 'title': title,
    if (parentID != null) 'parentID': parentID,
    if (directory != null) 'location': {'directory': directory},
    if (projectID != null) 'projectID': projectID,
    if (time != null) 'time': time!.toJson(),
    if (revertMessageId != null) 'revert': {'messageID': revertMessageId},
  };
}
