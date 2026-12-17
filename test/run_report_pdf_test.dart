import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:spark/core/models/session.dart';
import 'package:spark/features/agents/agent_definition.dart';
import 'package:spark/features/agents/agents_provider.dart';
import 'package:spark/features/agents/run_report_pdf.dart';
import 'package:spark/features/chat/pdf_service.dart';

const _report = '''
# Summary

The assessment found **two issues** and one _informational_ note — see `nmap` output → below.

1. First finding with a [link](https://example.com/a?b=1&c=2)
   - nested bullet with `inline code`
   - another “quoted” bullet…
2. Second finding

- [x] done item
- [ ] open item

> A quoted remark
> on two lines.

| Target | Severity | Note |
| --- | --- | --- |
| 10.0.0.5 | High | Open admin panel |
| 10.0.0.9 | Low |

---

Unsupported glyphs: 日本語 ✓ ≤ 5 <script> & more.
''';

RunOverview _overview({String? report, bool running = false}) => RunOverview(
  lead: const Session(
    id: 'ses_1',
    title: 'Run: Assess the staging network — phase 1',
    directory: '/home/user/projects/audit',
    time: SessionTime(created: 1797500000000),
  ),
  running: running,
  tasks: const [
    RunTask(id: 'a', title: 'Port scan', status: 'completed', agent: 'worker'),
    RunTask(id: 'b', title: 'Web checks → login', status: 'error'),
    RunTask(id: 'c', title: 'sleep 5', status: 'cancelled', kind: 'shell'),
  ],
  report: report,
);

void main() {
  test('the run prompt parses back into task and scope', () {
    final prompt = buildRunPrompt(
      task: 'Check the API\nand the docs',
      scope: '10.0.0.0/24\nstaging.example.com',
    );
    final parsed = parseRunPrompt(prompt);
    expect(parsed.task, 'Check the API\nand the docs');
    expect(parsed.scope, '10.0.0.0/24\nstaging.example.com');
  });

  test('a prompt without scope or run instructions is all task', () {
    expect(parseRunPrompt(buildRunPrompt(task: 'Tidy up')).task, 'Tidy up');
    expect(parseRunPrompt(buildRunPrompt(task: 'Tidy up')).scope, '');
    expect(parseRunPrompt('  plain message ').task, 'plain message');
  });

  test('the file name is a safe slug with the export date', () {
    final at = DateTime(2026, 12, 17, 9, 30);
    expect(
      runReportFileName(_overview(), at),
      'assess-the-staging-network-phase-1-2026-12-17.pdf',
    );
    const untitled = RunOverview(lead: null, running: false, tasks: []);
    expect(runReportFileName(untitled, at), 'run-report-2026-12-17.pdf');
  });

  test('the status line reports failed parts', () {
    expect(
      runStatusSummary(_overview()),
      'Finished with problems (2 of 3 parts failed or were stopped)',
    );
    expect(runStatusSummary(_overview(running: true)), 'Still running');
  });

  test('built-in fonts never receive characters they cannot draw', () {
    final safe = latin1Safe('“a” → b… 日本 ✓ café');
    expect(safe, '"a" -> b... ?? [x] café');
    expect(safe.runes.every((r) => r <= 0xff), isTrue);
  });

  test('a report with every markdown construct renders offline', () async {
    final bytes = await buildRunReportPdf(
      overview: _overview(report: _report),
      generatedAt: DateTime(2026, 12, 17, 9, 30),
      prompt: buildRunPrompt(task: 'Assess staging', scope: '10.0.0.0/24'),
      fonts: PdfFonts.builtIn(),
    );
    expect(ascii.decode(bytes.sublist(0, 5)), '%PDF-');
  });

  test('a very long report spans many pages without failing', () async {
    final code = List.generate(900, (i) => 'line $i: ${'x' * (i % 140)}');
    final prose = List.generate(
      120,
      (i) => 'Paragraph $i. ${'Lorem ipsum dolor sit amet. ' * 12}',
    );
    final report =
        '## Output\n\n```\n${code.join('\n')}\n```\n\n'
        '${prose.join('\n\n')}';
    final bytes = await buildRunReportPdf(
      overview: _overview(report: report),
      generatedAt: DateTime(2026, 12, 17),
      fonts: PdfFonts.builtIn(),
    );
    expect(bytes.length, greaterThan(20000));
  });
}
