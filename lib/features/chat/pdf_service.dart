import 'dart:typed_data';

import 'package:intl/intl.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../core/models/message.dart';

class PdfFonts {
  PdfFonts({
    required this.regular,
    required this.bold,
    required this.italic,
    required this.mono,
    this.builtIn = false,
  });

  factory PdfFonts.builtIn() => PdfFonts(
    regular: pw.Font.helvetica(),
    bold: pw.Font.helveticaBold(),
    italic: pw.Font.helveticaOblique(),
    mono: pw.Font.courier(),
    builtIn: true,
  );

  final pw.Font regular;
  final pw.Font bold;
  final pw.Font italic;
  final pw.Font mono;
  final bool builtIn;

  late final bool Function(int) _hasText = _glyphs(regular);
  late final bool Function(int) _hasMono = _glyphs(mono);

  static bool Function(int) _glyphs(pw.Font font) {
    if (font is! pw.TtfFont) return (rune) => rune <= 0xff;
    final map = TtfParser(font.data).charToGlyphIndexMap;
    return (rune) => rune < 0x20 || map.containsKey(rune);
  }

  pw.ThemeData get theme => pw.ThemeData.withFont(
    base: regular,
    bold: bold,
    italic: italic,
    boldItalic: bold,
  );

  String clean(String text) => drawable(text, _hasText);

  String cleanMono(String text) => drawable(text, _hasMono);
}

const _fontTimeout = Duration(seconds: 8);

/// Loads the export fonts, falling back to the PDF built-ins when offline.
///
/// [PdfGoogleFonts] fetches from fonts.gstatic.com on every export, and this
/// app is routinely pointed at a LAN server with no internet — where the whole
/// export used to fail. The built-ins need no network but are Latin-1 only, so
/// non-Latin text degrades in that fallback rather than blocking the export.
Future<PdfFonts> loadPdfFonts() async {
  try {
    final fonts = await Future.wait([
      PdfGoogleFonts.nunitoRegular(),
      PdfGoogleFonts.nunitoBold(),
      PdfGoogleFonts.nunitoItalic(),
      PdfGoogleFonts.firaCodeRegular(),
    ]).timeout(_fontTimeout);
    return PdfFonts(
      regular: fonts[0],
      bold: fonts[1],
      italic: fonts[2],
      mono: fonts[3],
    );
  } catch (_) {
    return PdfFonts.builtIn();
  }
}

const _latin1Substitutes = {
  0x2018: "'",
  0x2019: "'",
  0x201A: "'",
  0x201C: '"',
  0x201D: '"',
  0x201E: '"',
  0x2010: '-',
  0x2011: '-',
  0x2012: '-',
  0x2013: '-',
  0x2014: '-',
  0x2015: '-',
  0x2026: '...',
  0x2022: '-',
  0x25CF: '-',
  0x25E6: '-',
  0x2192: '->',
  0x2190: '<-',
  0x2194: '<->',
  0x21D2: '=>',
  0x2264: '<=',
  0x2265: '>=',
  0x2260: '!=',
  0x2248: '~',
  0x2713: '[x]',
  0x2714: '[x]',
  0x2705: '[x]',
  0x2717: '[ ]',
  0x2718: '[ ]',
  0x274C: '[ ]',
  0x2009: ' ',
  0x200A: ' ',
  0x202F: ' ',
  0x2003: ' ',
  0x2002: ' ',
  0x200B: '',
  0x200D: '',
  0xFE0F: '',
  0xFEFF: '',
  0x2500: '-',
  0x2502: '|',
  0x251C: '|',
  0x2514: '`',
};

String latin1Safe(String text) => drawable(text, (rune) => rune <= 0xff);

String drawable(String text, bool Function(int rune) supported) {
  StringBuffer? out;
  var index = 0;
  for (final rune in text.runes) {
    final width = rune > 0xffff ? 2 : 1;
    if (!supported(rune)) {
      out ??= StringBuffer(text.substring(0, index));
      out.write(_latin1Substitutes[rune] ?? '?');
    } else {
      out?.writeCharCode(rune);
    }
    index += width;
  }
  return out?.toString() ?? text;
}

const pdfMaxPages = 500;

Future<Uint8List> buildMessagePdf(
  MessageWithParts message, {
  PdfFonts? fonts,
}) async {
  final f = fonts ?? await loadPdfFonts();
  final doc = pw.Document(theme: f.theme);

  final text = message.parts
      .where((p) => p.type == 'text' && (p.text?.trim().isNotEmpty ?? false))
      .map((p) => p.text!)
      .join('\n\n');

  final role = message.info.role == 'user' ? 'You' : 'Assistant';
  final timestamp = message.info.timeCreated != null
      ? DateFormat.yMMMd().add_jm().format(
          DateTime.fromMillisecondsSinceEpoch(message.info.timeCreated!),
        )
      : '';

  final elements = <pw.Widget>[
    pw.Header(
      level: 0,
      child: pw.Text(
        'SparkCode Export',
        style: pw.TextStyle(
          fontWeight: pw.FontWeight.bold,
          fontSize: 18,
          color: PdfColors.grey700,
        ),
      ),
    ),
    pw.SizedBox(height: 4),
    pw.Text(
      f.clean('$role${timestamp.isNotEmpty ? ' · $timestamp' : ''}'),
      style: pw.TextStyle(
        fontWeight: pw.FontWeight.bold,
        fontSize: 12,
        color: PdfColors.grey500,
      ),
    ),
    pw.Divider(color: PdfColors.grey300),
    pw.SizedBox(height: 12),
    ...renderMarkdownPdf(text, f),
  ];

  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(40),
      maxPages: pdfMaxPages,
      build: (context) => elements,
    ),
  );

  return doc.save();
}

// Same extension set the on-screen renderer uses (markdown_view.dart), so an
// export matches what the user was looking at. The default (CommonMark) has
// no table or strikethrough syntax, which left tables in the PDF as raw
// `| a | b |` text.
List<pw.Widget> renderMarkdownPdf(String source, PdfFonts fonts) {
  final nodes = md.Document(
    extensionSet: md.ExtensionSet.gitHubFlavored,
    encodeHtml: false,
  ).parse(source);
  return _PdfMarkdown(fonts).blocks(nodes, 0);
}

const _blockTags = {
  'p',
  'ul',
  'ol',
  'pre',
  'blockquote',
  'table',
  'hr',
  'h1',
  'h2',
  'h3',
  'h4',
  'h5',
  'h6',
};

const _bodySize = 10.5;
const _codeSize = 8.5;
const _listIndent = 16.0;
const _headingSizes = {
  'h1': 19.0,
  'h2': 15.5,
  'h3': 13.0,
  'h4': 11.5,
  'h5': 11.0,
  'h6': 10.5,
};

class _PdfMarkdown {
  _PdfMarkdown(this.fonts);

  final PdfFonts fonts;

  pw.TextStyle get _body => const pw.TextStyle(
    fontSize: _bodySize,
    lineSpacing: 3.5,
    color: PdfColors.grey900,
  );

  pw.TextStyle get _mono => pw.TextStyle(
    font: fonts.mono,
    fontNormal: fonts.mono,
    fontBold: fonts.mono,
    fontItalic: fonts.mono,
    fontBoldItalic: fonts.mono,
  );

  pw.Widget _indent(pw.Widget child, double indent) => indent == 0
      ? child
      : pw.Padding(
          padding: pw.EdgeInsets.only(left: indent),
          child: child,
        );

  List<pw.Widget> blocks(List<md.Node> nodes, double indent) {
    final out = <pw.Widget>[];
    final inline = <md.Node>[];
    void flush() {
      if (inline.isEmpty) return;
      final spans = _spans(inline);
      inline.clear();
      if (spans.isEmpty) return;
      out.add(_indent(_rich(spans, bottom: 7), indent));
    }

    for (final node in nodes) {
      if (node is md.Element && _blockTags.contains(node.tag)) {
        flush();
        out.addAll(_block(node, indent));
      } else {
        inline.add(node);
      }
    }
    flush();
    return out;
  }

  pw.Widget _rich(
    List<pw.InlineSpan> spans, {
    pw.TextStyle? style,
    double bottom = 0,
  }) {
    final text = pw.RichText(
      text: pw.TextSpan(style: style ?? _body, children: spans),
    );
    return bottom == 0
        ? text
        : pw.Padding(
            padding: pw.EdgeInsets.only(bottom: bottom),
            child: text,
          );
  }

  List<pw.Widget> _block(md.Element e, double indent) {
    final children = e.children ?? const <md.Node>[];
    switch (e.tag) {
      case 'h1':
      case 'h2':
      case 'h3':
      case 'h4':
      case 'h5':
      case 'h6':
        final size = _headingSizes[e.tag]!;
        return [
          _indent(
            pw.Padding(
              padding: pw.EdgeInsets.only(
                top: e.tag == 'h1' || e.tag == 'h2' ? 12 : 8,
                bottom: 6,
              ),
              child: _rich(
                _spans(children),
                style: pw.TextStyle(
                  fontSize: size,
                  fontWeight: pw.FontWeight.bold,
                  color: PdfColors.grey900,
                ),
              ),
            ),
            indent,
          ),
        ];
      case 'p':
        final spans = _spans(children);
        if (spans.isEmpty) return const [];
        return [_indent(_rich(spans, bottom: 7), indent)];
      case 'pre':
        return _codeBlock(e, indent);
      case 'ul':
        return _list(e, false, indent);
      case 'ol':
        return _list(e, true, indent);
      case 'blockquote':
        return [
          for (final child in blocks(children, 0))
            _indent(
              pw.Container(
                padding: const pw.EdgeInsets.only(left: 10),
                decoration: const pw.BoxDecoration(
                  border: pw.Border(
                    left: pw.BorderSide(color: PdfColors.grey400, width: 2),
                  ),
                ),
                child: child,
              ),
              indent,
            ),
          pw.SizedBox(height: 4),
        ];
      case 'hr':
        return [
          _indent(pw.Divider(color: PdfColors.grey300, height: 16), indent),
        ];
      case 'table':
        return [
          _indent(
            pw.Padding(
              padding: const pw.EdgeInsets.only(top: 2, bottom: 10),
              child: _table(e),
            ),
            indent,
          ),
        ];
    }
    return blocks(children, indent);
  }

  List<pw.Widget> _codeBlock(md.Element e, double indent) {
    final lines = fonts
        .cleanMono(_extractText(e).replaceAll('\t', '    '))
        .trimRight()
        .split('\n');
    final style = _mono.copyWith(fontSize: _codeSize, color: PdfColors.grey800);
    return [
      for (var i = 0; i < lines.length; i++)
        _indent(
          pw.Container(
            width: double.infinity,
            color: PdfColors.grey100,
            padding: pw.EdgeInsets.fromLTRB(
              10,
              i == 0 ? 8 : 1.5,
              10,
              i == lines.length - 1 ? 8 : 1.5,
            ),
            child: pw.Text(lines[i].isEmpty ? ' ' : lines[i], style: style),
          ),
          indent,
        ),
      pw.SizedBox(height: 9),
    ];
  }

  List<pw.Widget> _list(md.Element list, bool ordered, double indent) {
    final out = <pw.Widget>[];
    var index = int.tryParse(list.attributes['start'] ?? '') ?? 1;
    for (final item in list.children ?? const <md.Node>[]) {
      if (item is! md.Element || item.tag != 'li') continue;
      var marker = ordered ? '$index.' : fonts.clean('•');
      index++;
      final content = <md.Node>[];
      for (final child in item.children ?? const <md.Node>[]) {
        if (child is md.Element && child.tag == 'input') {
          marker = child.attributes.containsKey('checked') ? '[x]' : '[ ]';
        } else {
          content.add(child);
        }
      }
      final width = marker.length > 2 ? 22.0 : _listIndent;
      final body = blocks(content, 0);
      if (body.isEmpty) continue;
      final nested = blocks(content, indent + width);
      out.add(
        _indent(
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.SizedBox(
                width: width,
                child: pw.Text(marker, style: _body),
              ),
              pw.Expanded(child: body.first),
            ],
          ),
          indent,
        ),
      );
      out.addAll(nested.skip(1));
    }
    if (indent == 0) out.add(pw.SizedBox(height: 4));
    return out;
  }

  pw.Widget _table(md.Element element) {
    final rows = tableRows(element);
    if (rows.isEmpty) return pw.SizedBox.shrink();
    final columns = rows.fold<int>(0, (n, r) => r.length > n ? r.length : n);
    List<String> fit(List<String> row) => [
      for (var i = 0; i < columns; i++)
        i < row.length ? fonts.clean(row[i]) : '',
    ];
    return pw.TableHelper.fromTextArray(
      headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 9.5),
      cellStyle: const pw.TextStyle(fontSize: 9.5),
      headerDecoration: const pw.BoxDecoration(color: PdfColors.grey100),
      headerAlignment: pw.Alignment.centerLeft,
      cellAlignment: pw.Alignment.topLeft,
      cellPadding: const pw.EdgeInsets.all(5),
      headerPadding: const pw.EdgeInsets.all(5),
      border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
      headers: fit(rows.first),
      data: [for (final row in rows.skip(1)) fit(row)],
    );
  }

  List<pw.InlineSpan> _spans(List<md.Node> nodes) {
    final out = <pw.InlineSpan>[];
    for (final node in nodes) {
      final span = _inline(node);
      if (span != null) out.add(span);
    }
    return out;
  }

  pw.InlineSpan? _inline(md.Node node) {
    if (node is md.Text) {
      return pw.TextSpan(text: fonts.clean(node.textContent));
    }
    if (node is! md.Element) return null;
    final children = node.children ?? const <md.Node>[];
    switch (node.tag) {
      case 'strong':
        return pw.TextSpan(
          style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
          children: _spans(children),
        );
      case 'em':
        return pw.TextSpan(
          style: pw.TextStyle(fontStyle: pw.FontStyle.italic),
          children: _spans(children),
        );
      case 'del':
        return pw.TextSpan(
          style: const pw.TextStyle(decoration: pw.TextDecoration.lineThrough),
          children: _spans(children),
        );
      case 'code':
        return pw.TextSpan(
          text: fonts.cleanMono(_extractText(node)),
          style: _mono.copyWith(
            fontSize: _bodySize - 1,
            color: PdfColors.grey800,
            background: const pw.BoxDecoration(color: PdfColors.grey200),
          ),
        );
      case 'a':
        final href = node.attributes['href'] ?? '';
        final uri = Uri.tryParse(href);
        final linkable = uri != null && uri.hasScheme;
        return pw.TextSpan(
          style: const pw.TextStyle(
            color: PdfColors.blue800,
            decoration: pw.TextDecoration.underline,
          ),
          annotation: linkable ? pw.AnnotationUrl(href) : null,
          children: _spans(children),
        );
      case 'br':
        return const pw.TextSpan(text: '\n');
      case 'img':
        final alt = node.attributes['alt'] ?? '';
        return pw.TextSpan(
          text: fonts.clean(alt.isEmpty ? '[image]' : '[image: $alt]'),
          style: const pw.TextStyle(color: PdfColors.grey600),
        );
    }
    return pw.TextSpan(children: _spans(children));
  }
}

/// Flattens a markdown `table` element to rows of cell text.
///
/// The AST nests as `table > thead|tbody > tr > th|td`. Walking `table`'s
/// children as if they were rows yields one row per section with every cell
/// concatenated into a single string.
List<List<String>> tableRows(md.Element table) {
  final rows = <List<String>>[];
  for (final section in table.children ?? const <md.Node>[]) {
    if (section is! md.Element) continue;
    // Tolerate a `tr` sitting directly under `table` as well as under a
    // thead/tbody wrapper.
    final trs = section.tag == 'tr'
        ? [section]
        : (section.children ?? const <md.Node>[]).whereType<md.Element>().where(
            (e) => e.tag == 'tr',
          );
    for (final tr in trs) {
      rows.add(
        (tr.children ?? const <md.Node>[])
            .whereType<md.Element>()
            .map(_extractText)
            .toList(),
      );
    }
  }
  return rows;
}

String _extractText(md.Element element) {
  final buffer = StringBuffer();
  for (final child in element.children ?? []) {
    if (child is md.Text) {
      buffer.write(child.textContent);
    } else if (child is md.Element) {
      buffer.write(_extractText(child));
    }
  }
  return buffer.toString();
}
