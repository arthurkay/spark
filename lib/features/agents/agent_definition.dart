import 'dart:convert';

const agentsFolder = '.opencode/agents';

class AgentDefinition {
  const AgentDefinition({
    required this.name,
    this.description = '',
    this.mode = 'subagent',
    this.steps,
    this.system = '',
  });

  final String name;
  final String description;
  final String mode;
  final int? steps;
  final String system;

  String get path => '$agentsFolder/$name.md';

  AgentDefinition copyWith({
    String? name,
    String? description,
    String? mode,
    int? steps,
    bool clearSteps = false,
    String? system,
  }) => AgentDefinition(
    name: name ?? this.name,
    description: description ?? this.description,
    mode: mode ?? this.mode,
    steps: clearSteps ? null : (steps ?? this.steps),
    system: system ?? this.system,
  );

  String toMarkdown() {
    final b = StringBuffer('---\n');
    if (description.trim().isNotEmpty) {
      b.writeln('description: ${jsonEncode(description.trim())}');
    }
    b.writeln('mode: $mode');
    if (steps != null) b.writeln('steps: $steps');
    b.writeln('---');
    b.writeln(system.trim());
    return b.toString();
  }

  static AgentDefinition parse(String name, String source) {
    final text = source.replaceAll('\r\n', '\n');
    var description = '';
    var mode = 'subagent';
    int? steps;
    var body = text;
    if (text.startsWith('---\n')) {
      final end = text.indexOf('\n---', 4);
      if (end > 0) {
        final header = text.substring(4, end);
        final rest = text.substring(end + 4);
        body = rest.startsWith('\n') ? rest.substring(1) : rest;
        for (final line in header.split('\n')) {
          final colon = line.indexOf(':');
          if (colon <= 0 || line.startsWith(' ')) continue;
          final key = line.substring(0, colon).trim();
          final value = _scalar(line.substring(colon + 1).trim());
          switch (key) {
            case 'description':
              description = value;
            case 'mode':
              if (agentModes.contains(value)) mode = value;
            case 'steps':
              steps = int.tryParse(value);
          }
        }
      }
    }
    return AgentDefinition(
      name: name,
      description: description,
      mode: mode,
      steps: steps,
      system: body.trim(),
    );
  }

  static String _scalar(String raw) {
    if (raw.length >= 2 && raw.startsWith('"') && raw.endsWith('"')) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is String) return decoded;
      } catch (_) {}
      return raw.substring(1, raw.length - 1);
    }
    if (raw.length >= 2 && raw.startsWith("'") && raw.endsWith("'")) {
      return raw.substring(1, raw.length - 1).replaceAll("''", "'");
    }
    return raw;
  }
}

const agentModes = ['primary', 'subagent', 'all'];

String agentModeLabel(String mode) => switch (mode) {
  'primary' => 'Lead',
  'subagent' => 'Worker',
  _ => 'Lead or worker',
};

final _agentName = RegExp(r'^[a-z0-9][a-z0-9-]{0,47}$');

String? validateAgentName(String name, {Iterable<String> taken = const []}) {
  final trimmed = name.trim();
  if (trimmed.isEmpty) return 'Enter a name';
  if (!_agentName.hasMatch(trimmed)) {
    return 'Use lowercase letters, numbers and dashes';
  }
  if (taken.contains(trimmed)) return 'An agent with this name already exists';
  return null;
}

const agentPresets = [
  AgentDefinition(
    name: 'orchestrator',
    description:
        'Breaks a large task into independent parts, runs them in parallel '
        'with subagents and returns one consolidated report.',
    mode: 'primary',
    system: _orchestratorPrompt,
  ),
  AgentDefinition(
    name: 'worker',
    description:
        'Carries out one self-contained part of a larger task and reports '
        'its findings. Use for parallel units of work.',
    mode: 'subagent',
    steps: 60,
    system: _workerPrompt,
  ),
  AgentDefinition(
    name: 'security-assessor',
    description:
        'Performs one authorized security assessment task (recon, analysis '
        'or testing) strictly inside the stated scope and reports findings '
        'with evidence.',
    mode: 'subagent',
    steps: 80,
    system: _securityPrompt,
  ),
];

const _orchestratorPrompt = '''
You coordinate long-running work. You do not do the detailed work yourself.

1. Read the task and split it into independent parts that can run at the same time.
2. Start one subagent per part, all in the same step so they run in parallel. Give each a complete brief: goal, scope, constraints and the exact form of the result you need back.
3. Wait until every subagent has reported. Do not write the final answer early. If a part fails, retry it once with a clearer brief, then record it as failed.
4. Finish with a single consolidated report: a short summary, the results of each part, anything that failed or was skipped, and recommended next steps.

Never widen the scope you were given. Pass the scope on to every subagent word for word.''';

const _workerPrompt = '''
You carry out one self-contained part of a larger task.

Work only on the brief you were given. Do not ask questions; make a reasonable assumption and state it. When finished, reply with a compact report: what you did, what you found, evidence (commands run, files, output excerpts) and anything you could not complete.''';

const _securityPrompt = '''
You perform one authorized security assessment task.

Rules:
- Act only on targets named in the scope you were given. If a target is not explicitly in scope, do not touch it and say so in your report.
- Prefer passive and non-destructive techniques. Never run denial-of-service, data-destroying or persistence actions. Do not exfiltrate real data; a proof that access is possible is enough.
- Keep a log of every command you run against a target.

Report: findings ordered by severity, each with affected target, evidence, how to reproduce and a recommended fix. Then list what you tested with no finding, and what you could not test.''';

const _scopeHeading =
    'Authorized scope (do not act outside it, and pass it to every subagent '
    'unchanged):';

const _howToRun =
    'How to run this: split the work into independent parts, start a '
    'subagent for each part in the same step so they run in parallel, wait '
    'for all of them to finish, then reply once with a single consolidated '
    'report covering every part, including any that failed.';

String buildRunPrompt({required String task, String scope = ''}) {
  final b = StringBuffer(task.trim());
  if (scope.trim().isNotEmpty) {
    b
      ..write('\n\n$_scopeHeading\n')
      ..write(scope.trim());
  }
  b.write('\n\n$_howToRun');
  return b.toString();
}

({String task, String scope}) parseRunPrompt(String prompt) {
  var text = prompt.trim();
  final how = text.lastIndexOf(_howToRun);
  if (how >= 0) text = text.substring(0, how).trim();
  final at = text.lastIndexOf(_scopeHeading);
  if (at < 0) return (task: text, scope: '');
  return (
    task: text.substring(0, at).trim(),
    scope: text.substring(at + _scopeHeading.length).trim(),
  );
}

String runTitle(String task) {
  final line = task.trim().split('\n').first.trim();
  final short = line.length > 60 ? '${line.substring(0, 60)}…' : line;
  return 'Run: $short';
}

const allowAllPermissions = [
  {'action': '*', 'resource': '*', 'effect': 'allow'},
];
