import 'dart:typed_data';

import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../chat/pdf_service.dart';
import 'agent_definition.dart';
import 'agents_provider.dart';

String runReportTitle(RunOverview overview) {
  final title = (overview.lead?.title ?? '').trim();
  final bare = title.startsWith('Run:') ? title.substring(4).trim() : title;
  return bare.isEmpty ? 'Run report' : bare;
}

String runReportFileName(RunOverview overview, DateTime at) {
  final slug = runReportTitle(overview)
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  final short = slug.length > 48 ? slug.substring(0, 48) : slug;
  final name = short.replaceAll(RegExp(r'-+$'), '');
  final date = DateFormat('yyyy-MM-dd').format(at);
  return '${name.isEmpty ? 'run-report' : name}-$date.pdf';
}

String runStatusSummary(RunOverview overview) {
  final total = overview.tasks.length;
  if (overview.active) return 'Still running';
  if (overview.failed > 0) {
    return 'Finished with problems (${overview.failed} of $total parts '
        'failed or were stopped)';
  }
  return total == 0 ? 'Finished' : 'Finished (all $total parts)';
}

Future<Uint8List> buildRunReportPdf({
  required RunOverview overview,
  required DateTime generatedAt,
  String? prompt,
  PdfFonts? fonts,
}) async {
  final f = fonts ?? await loadPdfFonts();
  final doc = pw.Document(
    theme: f.theme,
    title: runReportTitle(overview),
    creator: 'Spark',
  );
  final stamp = DateFormat.yMMMd().add_jm();
  final title = f.clean(runReportTitle(overview));
  final parsed = prompt == null ? null : parseRunPrompt(prompt);
  final task = parsed?.task ?? '';
  final scope = parsed?.scope ?? '';
  final started = overview.lead?.time?.created;
  final directory = (overview.lead?.directory ?? '').trim();

  const label = pw.TextStyle(fontSize: 9, color: PdfColors.grey600);
  const value = pw.TextStyle(fontSize: 10, color: PdfColors.grey900);

  pw.TableRow meta(String name, String text) => pw.TableRow(
    children: [
      pw.Padding(
        padding: const pw.EdgeInsets.fromLTRB(0, 3, 14, 3),
        child: pw.Text(name, style: label),
      ),
      pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 3),
        child: pw.Text(f.clean(text), style: value),
      ),
    ],
  );

  pw.Widget section(String name) => pw.Padding(
    padding: const pw.EdgeInsets.only(top: 18, bottom: 8),
    child: pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text(
          name.toUpperCase(),
          style: pw.TextStyle(
            fontSize: 9,
            fontWeight: pw.FontWeight.bold,
            letterSpacing: 1.1,
            color: PdfColors.grey600,
          ),
        ),
        pw.SizedBox(height: 5),
        pw.Container(height: 0.6, color: PdfColors.grey300),
      ],
    ),
  );

  final elements = <pw.Widget>[
    pw.Text(
      'SPARKCODE RUN REPORT',
      style: pw.TextStyle(
        fontSize: 9,
        fontWeight: pw.FontWeight.bold,
        letterSpacing: 1.3,
        color: PdfColors.cyan700,
      ),
    ),
    pw.SizedBox(height: 8),
    pw.Text(
      title,
      style: pw.TextStyle(
        fontSize: 22,
        fontWeight: pw.FontWeight.bold,
        color: PdfColors.grey900,
      ),
    ),
    pw.SizedBox(height: 14),
    pw.Table(
      columnWidths: const {
        0: pw.IntrinsicColumnWidth(),
        1: pw.FlexColumnWidth(),
      },
      children: [
        if (directory.isNotEmpty) meta('Project', directory),
        if (started != null && started > 0)
          meta(
            'Started',
            stamp.format(DateTime.fromMillisecondsSinceEpoch(started)),
          ),
        meta('Exported', stamp.format(generatedAt)),
        meta('Status', runStatusSummary(overview)),
      ],
    ),
    if (task.isNotEmpty) ...[section('Task'), ...renderMarkdownPdf(task, f)],
    if (scope.isNotEmpty) ...[
      section('Authorized scope'),
      ...renderMarkdownPdf(scope, f),
    ],
    if (overview.tasks.isNotEmpty) ...[
      section('Parts'),
      pw.TableHelper.fromTextArray(
        headerStyle: pw.TextStyle(
          fontWeight: pw.FontWeight.bold,
          fontSize: 9.5,
        ),
        cellStyle: const pw.TextStyle(fontSize: 9.5),
        headerDecoration: const pw.BoxDecoration(color: PdfColors.grey100),
        headerAlignment: pw.Alignment.centerLeft,
        cellAlignment: pw.Alignment.topLeft,
        cellPadding: const pw.EdgeInsets.all(5),
        headerPadding: const pw.EdgeInsets.all(5),
        border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
        columnWidths: const {
          0: pw.FixedColumnWidth(24),
          1: pw.FlexColumnWidth(5),
          2: pw.FlexColumnWidth(2),
          3: pw.FixedColumnWidth(58),
        },
        headers: const ['#', 'Part', 'Agent', 'Status'],
        data: [
          for (var i = 0; i < overview.tasks.length; i++)
            [
              '${i + 1}',
              f.clean(overview.tasks[i].title),
              f.clean(
                overview.tasks[i].kind == 'shell'
                    ? 'command'
                    : (overview.tasks[i].agent ?? ''),
              ),
              runTaskStatusLabel(overview.tasks[i].status),
            ],
        ],
      ),
    ],
    section('Report'),
    ...renderMarkdownPdf(overview.report ?? '', f),
  ];

  const footer = pw.TextStyle(fontSize: 8, color: PdfColors.grey500);
  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.fromLTRB(44, 44, 44, 40),
      maxPages: pdfMaxPages,
      footer: (context) => pw.Padding(
        padding: const pw.EdgeInsets.only(top: 12),
        child: pw.Row(
          children: [
            pw.Expanded(
              child: pw.Text(
                title,
                maxLines: 1,
                overflow: pw.TextOverflow.clip,
                style: footer,
              ),
            ),
            pw.SizedBox(width: 12),
            pw.Text(
              'Page ${context.pageNumber} of ${context.pagesCount}',
              style: footer,
            ),
          ],
        ),
      ),
      build: (context) => elements,
    ),
  );
  return doc.save();
}
