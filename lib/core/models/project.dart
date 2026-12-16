import 'session.dart';

class Project {
  const Project({
    required this.id,
    required this.worktree,
    this.name,
    this.vcs,
    this.time,
  });

  final String id;

  /// The project's root directory (v2 `canonical`).
  final String worktree;
  final String? name;
  final String? vcs;
  final SessionTime? time;

  Map<String, dynamic> toJson() => {
    'id': id,
    'canonical': worktree,
    if (name != null) 'name': name,
    if (vcs != null) 'vcs': vcs,
    if (time != null) 'time': time!.toJson(),
  };

  factory Project.fromJson(Map<String, dynamic> json) {
    final timeJson = json['time'];
    return Project(
      id: (json['id'] ?? '').toString(),
      worktree: (json['canonical'] ?? json['worktree'] ?? '').toString(),
      name: json['name'] as String?,
      vcs: json['vcs'] as String?,
      time: timeJson is Map<String, dynamic>
          ? SessionTime.fromJson(timeJson)
          : null,
    );
  }

  /// v2 has no catch-all project; kept so grouping code that sets a global
  /// bucket aside still compiles and simply never takes that path.
  bool get isGlobal => id == 'global';

  /// Whether [id] names a real server project (rather than a directory the
  /// user picked that the server has no project record for).
  bool get isServerProject =>
      id.isNotEmpty && !id.startsWith('__') && id != 'global';
}
