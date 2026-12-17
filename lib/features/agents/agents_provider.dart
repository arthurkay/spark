import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/opencode_client.dart';
import '../../core/api/providers.dart';
import '../../core/models/job.dart';
import '../../core/models/provider.dart';
import '../../core/models/session.dart';
import '../files/file_ops_service.dart';
import 'agent_definition.dart';

final projectAgentsProvider = FutureProvider.family<List<Agent>, String>((
  ref,
  directory,
) async {
  final client = ref.watch(opencodeClientProvider);
  if (client == null) return [];
  final agents = await client.listAgents(directory: directory);
  return agents.where((a) => !a.hidden).toList();
});

final customAgentNamesProvider = FutureProvider.family<Set<String>, String>((
  ref,
  directory,
) async {
  final client = ref.watch(opencodeClientProvider);
  if (client == null) return const {};
  try {
    final nodes = await client.listFiles(agentsFolder, directory: directory);
    return {
      for (final n in nodes)
        if (!n.isDirectory && n.name.endsWith('.md'))
          n.name.substring(0, n.name.length - 3),
    };
  } on OpencodeApiException {
    return const {};
  }
});

Future<AgentDefinition> loadAgentDefinition(
  OpencodeClient client,
  String directory,
  String name,
) async {
  final file = await client.readFile(
    '$agentsFolder/$name.md',
    directory: directory,
  );
  return AgentDefinition.parse(name, file.content);
}

Future<void> saveAgentDefinition(
  WidgetRef ref,
  String directory,
  AgentDefinition definition,
) async {
  final client = ref.read(opencodeClientProvider);
  if (client == null) throw OpencodeApiException('Not connected');
  await client.writeFile(
    definition.path,
    utf8.encode(definition.toMarkdown()),
    directory: directory,
  );
  await client.reloadLocation(directory);
  ref.invalidate(projectAgentsProvider(directory));
  ref.invalidate(customAgentNamesProvider(directory));
}

Future<void> deleteAgentDefinition(
  WidgetRef ref,
  String directory,
  String name,
) async {
  final client = ref.read(opencodeClientProvider);
  if (client == null) throw OpencodeApiException('Not connected');
  final result = await FileOpsService(
    client: client,
  ).deleteFile('$agentsFolder/$name.md', directory: directory);
  if (!result.success) {
    throw OpencodeApiException(result.error ?? 'Could not delete the agent');
  }
  await client.reloadLocation(directory);
  ref.invalidate(projectAgentsProvider(directory));
  ref.invalidate(customAgentNamesProvider(directory));
}

class RunTask {
  const RunTask({
    required this.id,
    required this.title,
    required this.status,
    this.kind = 'subagent',
    this.agent,
    this.sessionId,
    this.jobId,
    this.started,
  });

  final String id;
  final String title;
  final String status;
  final String kind;
  final String? agent;
  final String? sessionId;
  final String? jobId;
  final int? started;

  bool get isRunning => status == 'running';
  bool get isDone => status == 'completed';
  bool get isFailed => status == 'error' || status == 'cancelled';
}

String runTaskStatusLabel(String status) => switch (status) {
  'running' => 'Running',
  'completed' => 'Done',
  'cancelled' => 'Stopped',
  _ => 'Failed',
};

class RunOverview {
  const RunOverview({
    required this.lead,
    required this.running,
    required this.tasks,
    this.report,
  });

  final Session? lead;
  final bool running;
  final List<RunTask> tasks;
  final String? report;

  int get finished => tasks.where((t) => !t.isRunning).length;
  int get failed => tasks.where((t) => t.isFailed).length;
  bool get active => running || tasks.any((t) => t.isRunning);
}

List<RunTask> buildRunTasks({
  required List<Session> children,
  required List<BackgroundJob> jobs,
  required Set<String> active,
}) {
  final jobByChild = <String, BackgroundJob>{
    for (final j in jobs)
      if (j.childSessionID != null) j.childSessionID!: j,
  };
  final tasks = <RunTask>[];
  final seen = <String>{};
  for (final child in children) {
    final job = jobByChild[child.id];
    seen.add(child.id);
    final title = child.title?.trim();
    tasks.add(
      RunTask(
        id: child.id,
        title: title != null && title.isNotEmpty
            ? title
            : (job?.description ?? job?.title ?? 'Untitled part'),
        status: active.contains(child.id)
            ? 'running'
            : (job == null || job.isRunning ? 'completed' : job.status),
        agent: job?.agent,
        sessionId: child.id,
        jobId: job?.id,
        started: job?.started ?? child.time?.created,
      ),
    );
  }
  for (final job in jobs) {
    final child = job.childSessionID;
    if (child != null && seen.contains(child)) continue;
    tasks.add(
      RunTask(
        id: job.id,
        title:
            job.description ??
            job.title ??
            job.command ??
            (job.kind == 'shell' ? 'Background command' : 'Background task'),
        status: job.status,
        kind: job.kind,
        agent: job.agent,
        sessionId: child,
        jobId: job.id,
        started: job.started,
      ),
    );
  }
  return tasks;
}

final runOverviewProvider = FutureProvider.family<RunOverview, String>((
  ref,
  sessionId,
) async {
  final client = ref.watch(opencodeClientProvider);
  if (client == null) {
    return const RunOverview(lead: null, running: false, tasks: []);
  }
  final leadFuture = client.getSession(sessionId);
  final childrenFuture = client.listChildSessions(sessionId);
  final activeFuture = client.activeSessions();
  final jobsFuture = client
      .listJobs(sessionId)
      .catchError((Object _) => <BackgroundJob>[]);
  final lead = await leadFuture;
  final children = await childrenFuture;
  final active = await activeFuture;
  final jobs = await jobsFuture;
  final running = active.contains(sessionId);
  final tasks = buildRunTasks(children: children, jobs: jobs, active: active);
  String? report;
  if (!running) {
    final page = await client.listMessages(sessionId, limit: 40);
    for (final message in page.messages.reversed) {
      if (message.info.role != 'assistant') continue;
      final text = message.parts
          .where((p) => p.type == 'text')
          .map((p) => p.text ?? '')
          .join('\n')
          .trim();
      if (text.isNotEmpty) {
        report = text;
        break;
      }
    }
  }
  return RunOverview(
    lead: lead,
    running: running,
    tasks: tasks,
    report: report,
  );
});
