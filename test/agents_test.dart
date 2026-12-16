import 'package:flutter_test/flutter_test.dart';
import 'package:spark/core/models/job.dart';
import 'package:spark/core/models/session.dart';
import 'package:spark/features/agents/agent_definition.dart';
import 'package:spark/features/agents/agents_provider.dart';

void main() {
  group('agent definitions', () {
    test('round-trips through markdown', () {
      const original = AgentDefinition(
        name: 'recon',
        description: 'Finds "open" ports: fast',
        mode: 'subagent',
        steps: 40,
        system: 'Line one.\n\nLine two.',
      );
      final parsed = AgentDefinition.parse('recon', original.toMarkdown());
      expect(parsed.description, original.description);
      expect(parsed.mode, 'subagent');
      expect(parsed.steps, 40);
      expect(parsed.system, original.system);
    });

    test('reads hand-written files', () {
      final parsed = AgentDefinition.parse(
        'x',
        "---\ndescription: 'It''s plain'\nmode: primary\nmodel: a/b\n---\n\nBody\n",
      );
      expect(parsed.description, "It's plain");
      expect(parsed.mode, 'primary');
      expect(parsed.steps, isNull);
      expect(parsed.system, 'Body');
      expect(AgentDefinition.parse('y', 'Just text').system, 'Just text');
    });

    test('validates names', () {
      expect(validateAgentName(''), isNotNull);
      expect(validateAgentName('Bad Name'), isNotNull);
      expect(validateAgentName('worker', taken: ['worker']), isNotNull);
      expect(validateAgentName('recon-2'), isNull);
    });

    test('presets are valid', () {
      for (final preset in agentPresets) {
        expect(validateAgentName(preset.name), isNull);
        expect(preset.system.trim(), isNotEmpty);
      }
    });
  });

  test('run prompt carries the scope and the parallel instruction', () {
    final prompt = buildRunPrompt(task: ' Audit the API ', scope: 'api.test');
    expect(prompt, startsWith('Audit the API'));
    expect(prompt, contains('api.test'));
    expect(prompt, contains('parallel'));
    expect(buildRunPrompt(task: 'x'), isNot(contains('Authorized scope')));
    expect(runTitle('First line\nsecond'), 'Run: First line');
  });

  group('run tasks', () {
    BackgroundJob job(
      String id,
      String status, {
      String? child,
      String kind = 'subagent',
    }) => BackgroundJob.fromJson({
      'id': id,
      'kind': kind,
      'sessionID': 'lead',
      'status': status,
      'childSessionID': ?child,
      'agent': 'worker',
      'description': 'job $id',
      'time': {'started': 5},
    });

    test('merges child sessions with their jobs', () {
      final tasks = buildRunTasks(
        children: const [
          Session(id: 'a', title: 'Part A'),
          Session(id: 'b', title: 'Part B'),
          Session(id: 'c', title: ''),
        ],
        jobs: [
          job('j1', 'running', child: 'a'),
          job('j2', 'error', child: 'b'),
          job('j3', 'running', kind: 'shell'),
        ],
        active: {'a'},
      );
      expect(tasks.map((t) => t.id), ['a', 'b', 'c', 'j3']);
      expect(tasks[0].status, 'running');
      expect(tasks[0].jobId, 'j1');
      expect(tasks[1].isFailed, isTrue);
      expect(tasks[2].status, 'completed');
      expect(tasks[2].title, 'Untitled part');
      expect(tasks[3].kind, 'shell');
    });

    test('a child that is no longer active counts as finished', () {
      final tasks = buildRunTasks(
        children: const [Session(id: 'a', title: 'A')],
        jobs: [job('j1', 'running', child: 'a')],
        active: const {},
      );
      expect(tasks.single.status, 'completed');
      const overview = RunOverview(lead: null, running: false, tasks: []);
      expect(overview.active, isFalse);
    });
  });
}
