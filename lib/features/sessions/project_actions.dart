import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/api/opencode_client.dart';
import '../../core/api/providers.dart';
import '../../core/models/project.dart';
import '../../core/models/session.dart';
import '../files/file_ops_service.dart';
import 'sessions_provider.dart';
import 'workspace_provider.dart';

bool sessionInProject(Session session, Project project) {
  final projectId = session.projectID;
  if (projectId != null && projectId.isNotEmpty) {
    return projectId == project.id;
  }
  return session.directory == project.worktree;
}

List<Project> visibleProjects(
  List<Project> projects,
  Map<String, Set<String>> removed,
  List<Session> sessions,
) {
  if (removed.isEmpty) return projects;
  return projects.where((project) {
    final deleted = removed[project.id];
    if (deleted == null) return true;
    return sessions.any(
      (s) => sessionInProject(s, project) && !deleted.contains(s.id),
    );
  }).toList();
}

String? validateProjectName(String name) {
  final trimmed = name.trim();
  if (trimmed.isEmpty) return 'Enter a project name';
  if (trimmed.contains('/')) return 'A project name cannot contain "/"';
  if (trimmed == '.' || trimmed == '..') return 'Choose a different name';
  return null;
}

String projectDirectory(String parent, String name) {
  final base = parent.endsWith('/') ? parent : '$parent/';
  return '$base${name.trim()}';
}

class RemovedProjectsController extends Notifier<Map<String, Set<String>>> {
  static const _keyPrefix = 'opencode_removed_projects_';

  String? _serverId;

  @override
  Map<String, Set<String>> build() {
    _serverId = ref.watch(serverManagerProvider.select((s) => s.activeId));
    _load(_serverId);
    return const {};
  }

  Future<void> _load(String? serverId) async {
    if (serverId == null) return;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('$_keyPrefix$serverId');
    if (raw == null || serverId != _serverId) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      state = {
        for (final entry in decoded.entries)
          if (entry.value is List)
            entry.key.toString(): (entry.value as List)
                .whereType<String>()
                .toSet(),
      };
    } catch (_) {}
  }

  Future<void> markRemoved(String projectId, Set<String> sessionIds) async {
    state = {
      ...state,
      projectId: {...?state[projectId], ...sessionIds},
    };
    final serverId = _serverId;
    if (serverId == null) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      '$_keyPrefix$serverId',
      jsonEncode({
        for (final entry in state.entries) entry.key: entry.value.toList(),
      }),
    );
  }
}

final removedProjectsProvider =
    NotifierProvider<RemovedProjectsController, Map<String, Set<String>>>(
      RemovedProjectsController.new,
    );

final visibleProjectsProvider = Provider<AsyncValue<List<Project>>>((ref) {
  final projects = ref.watch(projectsProvider);
  final removed = ref.watch(removedProjectsProvider);
  if (removed.isEmpty) return projects;
  final sessions = ref.watch(allSessionsProvider).value ?? const <Session>[];
  return projects.whenData((p) => visibleProjects(p, removed, sessions));
});

Future<Session> createProject(
  OpencodeClient client, {
  required String parent,
  required String name,
}) async {
  final directory = projectDirectory(parent, name);
  final made = await FileOpsService(client: client).createDirectory(directory);
  if (!made.success) {
    throw OpencodeApiException(made.error ?? 'Could not create the folder');
  }
  await client.initGitProject(directory: directory);
  return client.createSession(directory: directory);
}

Future<int> removeProject(WidgetRef ref, Project project) async {
  final client = ref.read(opencodeClientProvider);
  if (client == null) throw OpencodeApiException('Not connected');
  final ids = <String>{};
  for (final archived in const [false, true]) {
    final sessions = await client.listSessions(
      projectId: project.isServerProject ? project.id : null,
      directory: project.worktree,
      archived: archived,
    );
    ids.addAll(
      sessions.where((s) => sessionInProject(s, project)).map((s) => s.id),
    );
  }
  final deleted = <String>{};
  try {
    for (final id in ids) {
      await client.deleteSession(id);
      deleted.add(id);
    }
  } finally {
    if (deleted.length == ids.length) {
      await ref
          .read(removedProjectsProvider.notifier)
          .markRemoved(project.id, ids);
      if (ref.read(selectedWorkspaceProvider)?.worktree == project.worktree) {
        await ref.read(selectedWorkspaceProvider.notifier).select(null);
      }
    }
    ref.read(sessionsRefreshProvider.notifier).state++;
    ref.read(projectsRefreshProvider.notifier).state++;
  }
  return ids.length;
}
