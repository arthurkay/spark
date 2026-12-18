import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:shadcn_flutter/shadcn_flutter.dart'
    show ColorScheme, LucideIcons, Theme;
import 'package:url_launcher/url_launcher.dart';

import '../data_uri_cache.dart';
import 'code_highlight_view.dart';
import 'code_viewer_sheet.dart';
import '../../app/app_colors.dart';
import '../../app/motion.dart';

/// A fresh Document per parse.
///
/// `md.Document` accumulates link-reference definitions as it parses, so a
/// single shared instance leaked references between unrelated messages.
md.Document _newMarkdownDoc() => md.Document(
  extensionSet: md.ExtensionSet.gitHubFlavored,
  blockSyntaxes: const [md.AlertBlockSyntax()],
  encodeHtml: false,
);

class MarkdownView extends StatelessWidget {
  const MarkdownView({super.key, required this.data, this.textStyle});

  final String data;
  final TextStyle? textStyle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final baseStyle = textStyle ?? const TextStyle(fontSize: 15, height: 1.6);
    final devicePixelRatio = MediaQuery.devicePixelRatioOf(context);
    final styleKey =
        '${baseStyle.fontSize}|${baseStyle.height}|${baseStyle.fontFamily}';
    final colors = theme.colorScheme;
    final cacheKey =
        '$isDark|${colors.border.toARGB32()}|${colors.primary.toARGB32()}|'
        '$styleKey|$devicePixelRatio|$data';
    final cached = _renderCache.remove(cacheKey);
    if (cached != null) {
      _renderCache[cacheKey] = cached;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: cached,
      );
    }
    final renderer = _MarkdownRenderer(
      isDark: isDark,
      colors: colors,
      baseStyle: baseStyle,
      devicePixelRatio: devicePixelRatio,
    );
    final nodes = _parse(data);
    final widgets = renderer.render(nodes);
    _renderCache[cacheKey] = widgets;
    while (_renderCache.length > _renderCacheMax) {
      _renderCache.remove(_renderCache.keys.first);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: widgets,
    );
  }
}

const _renderCacheMax = 200;
final Map<String, List<Widget>> _renderCache = {};

final Map<String, List<md.Node>> _parseCache = {};

List<md.Node> _parse(String data) {
  final cached = _parseCache.remove(data);
  if (cached != null) {
    _parseCache[data] = cached;
    return cached;
  }
  final lines = data.replaceAll('\r\n', '\n').split('\n');
  final nodes = _newMarkdownDoc().parseLines(lines);
  if (_parseCache.length >= 200) _parseCache.remove(_parseCache.keys.first);
  _parseCache[data] = nodes;
  return nodes;
}

final _fence = RegExp(r'^ {0,3}(`{3,}|~{3,})');

/// Splits a reply that is still streaming into the blocks that are finished
/// and the one still being written.
///
/// A block is finished once a blank line follows it, outside any code fence.
/// An open fence and everything after it is never finished. The finished part
/// can be rendered as Markdown while the rest stays plain text; because it
/// only grows at block boundaries, its parse and render stay cached between
/// streamed tokens.
({String done, String tail}) splitStreamingMarkdown(String text) {
  final lines = text.split('\n');
  var offset = 0;
  var lastBoundary = 0;
  String? openFence;
  var openFenceStart = 0;
  for (final line in lines) {
    final fence = _fence.firstMatch(line)?.group(1);
    if (openFence == null) {
      if (fence != null) {
        openFence = fence;
        openFenceStart = offset;
      } else if (line.trim().isEmpty) {
        lastBoundary = offset;
      }
    } else if (fence != null &&
        fence[0] == openFence[0] &&
        fence.length >= openFence.length &&
        line.trim() == fence) {
      openFence = null;
    }
    offset += line.length + 1;
  }
  final cut = openFence != null ? openFenceStart : lastBoundary;
  return (
    done: text.substring(0, cut).trimRight(),
    tail: text.substring(cut).trim(),
  );
}

/// Widest a table column grows before its text wraps.
const _maxCellWidth = 280.0;

const _htmlTags = {
  'b',
  'i',
  'u',
  'em',
  'strong',
  'kbd',
  'sub',
  'sup',
  'small',
  'mark',
  'span',
  'div',
  'p',
  'details',
  'summary',
  'code',
  'del',
  's',
  'ins',
  'center',
  'font',
  'abbr',
  'cite',
  'q',
  'var',
  'samp',
  'tt',
  'big',
};

final _htmlBreak = RegExp(r'<br\s*/?>', caseSensitive: false);
final _htmlTag = RegExp(r'</?([a-zA-Z][a-zA-Z0-9]*)(\s[^<>]*)?/?>');

/// [text] with the HTML tags models write into Markdown taken out: `<br>`
/// becomes a line break, and formatting tags (`<kbd>`, `<details>`,
/// `<sub>`...) are dropped, keeping their text. Anything that only looks like
/// a tag, such as `Vec<String>`, is left alone.
@visibleForTesting
String stripHtmlTags(String text) {
  if (!text.contains('<')) return text;
  return text
      .replaceAll(_htmlBreak, '\n')
      .replaceAllMapped(
        _htmlTag,
        (m) => _htmlTags.contains(m.group(1)!.toLowerCase()) ? '' : m.group(0)!,
      );
}

/// Inline markdown images render at a fixed logical width.
const _mdImageWidth = 300.0;

class _MarkdownRenderer {
  _MarkdownRenderer({
    required this.isDark,
    required this.colors,
    required this.baseStyle,
    required this.devicePixelRatio,
  });

  final bool isDark;
  final ColorScheme colors;

  Color get _rule => colors.border;
  Color get _subtle =>
      isDark ? const Color(0xff27272a) : const Color(0xfff4f4f5);
  Color get _link => isDark ? AppColors.info : const Color(0xff0284c7);

  /// How deep the list being rendered is nested, for its bullet style.
  int _listDepth = 0;
  final TextStyle baseStyle;
  final double devicePixelRatio;

  /// Physical-pixel decode width, so images aren't decoded at full source
  /// resolution just to be drawn 300px wide.
  int get _mdDecodeWidth => decodeWidthFor(_mdImageWidth, devicePixelRatio);

  List<Widget> render(List<md.Node> nodes) {
    final widgets = <Widget>[];
    for (final node in nodes) {
      final w = _visit(node);
      if (w != null) widgets.add(w);
    }
    return widgets;
  }

  Widget? _visit(md.Node node) {
    if (node is md.Text) {
      final text = stripHtmlTags(node.textContent).trim();
      return text.isEmpty ? null : _text(text, baseStyle);
    }
    if (node is! md.Element) return null;
    return _visitElement(node);
  }

  Widget? _visitElement(md.Element element) {
    switch (element.tag) {
      case 'h1':
        return _block(
          _spans(
            element,
            baseStyle.copyWith(fontSize: 22, fontWeight: FontWeight.bold),
          ),
          top: 12,
          bottom: 6,
        );
      case 'h2':
        return _block(
          _spans(
            element,
            baseStyle.copyWith(fontSize: 19, fontWeight: FontWeight.bold),
          ),
          top: 10,
          bottom: 5,
        );
      case 'h3':
        return _block(
          _spans(
            element,
            baseStyle.copyWith(fontSize: 17, fontWeight: FontWeight.bold),
          ),
          top: 8,
          bottom: 4,
        );
      case 'h4':
      case 'h5':
      case 'h6':
        return _block(
          _spans(
            element,
            baseStyle.copyWith(
              fontSize: baseStyle.fontSize,
              fontWeight: FontWeight.w600,
            ),
          ),
          top: 8,
          bottom: 4,
        );
      case 'p':
        return _block(_spans(element, baseStyle));
      case 'blockquote':
        return _block(
          Container(
            padding: const EdgeInsets.only(left: 12),
            decoration: BoxDecoration(
              border: Border(left: BorderSide(color: _rule, width: 3)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children:
                  element.children?.map(_visit).whereType<Widget>().toList() ??
                  [],
            ),
          ),
          top: 4,
          bottom: 4,
        );
      case 'hr':
        return _block(Container(height: 1, color: _rule), top: 8, bottom: 8);
      case 'pre':
        return _codeBlock(element);
      case 'ul':
        return _list(element, false);
      case 'ol':
        return _list(element, true);
      case 'table':
        return _block(_table(element), top: 6, bottom: 6);
      case 'img':
        return _image(element);
      case 'div'
          when (element.attributes['class'] ?? '').contains('markdown-alert'):
        return _alert(element);
      default:
        final inner = element.children
            ?.map(_visit)
            .whereType<Widget>()
            .toList();
        if (inner == null || inner.isEmpty) return null;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: inner,
        );
    }
  }

  Widget _block(Widget child, {double top = 2, double bottom = 2}) {
    return Padding(
      padding: EdgeInsets.only(top: top, bottom: bottom),
      child: child,
    );
  }

  Widget _spans(md.Element element, TextStyle style) {
    final spans = <InlineSpan>[];
    for (final child in element.children ?? const <md.Node>[]) {
      spans.add(_inline(child, style));
    }
    return Text.rich(TextSpan(children: spans, style: style));
  }

  InlineSpan _inline(md.Node node, TextStyle style) {
    if (node is md.Text) {
      return TextSpan(text: stripHtmlTags(node.textContent), style: style);
    }
    if (node is! md.Element) {
      return TextSpan(text: node.textContent, style: style);
    }
    final children = node.children ?? const <md.Node>[];
    switch (node.tag) {
      case 'strong':
        return TextSpan(
          children: children.map((c) => _inline(c, _bold(style))).toList(),
          style: _bold(style),
        );
      case 'em':
        return TextSpan(
          children: children
              .map(
                (c) => _inline(c, style.copyWith(fontStyle: FontStyle.italic)),
              )
              .toList(),
          style: style.copyWith(fontStyle: FontStyle.italic),
        );
      case 'del':
        return TextSpan(
          children: children
              .map(
                (c) => _inline(
                  c,
                  style.copyWith(decoration: TextDecoration.lineThrough),
                ),
              )
              .toList(),
          style: style.copyWith(decoration: TextDecoration.lineThrough),
        );
      case 'a':
        final href = node.attributes['href'] ?? '';
        final linkStyle = style.copyWith(
          color: _link,
          decoration: TextDecoration.underline,
          decorationColor: _link.withValues(alpha: 0.5),
        );
        final recognizer = TapGestureRecognizer()
          ..onTap = () => _openLink(href);
        return TextSpan(
          style: linkStyle,
          children: [
            for (final c in children)
              _withRecognizer(_inline(c, linkStyle), recognizer),
          ],
        );
      case 'code':
        return TextSpan(
          text: children.whereType<md.Text>().map((t) => t.textContent).join(),
          style: style.copyWith(
            fontFamily: CodeHighlightView.monoFamilies.first,
            fontFamilyFallback: CodeHighlightView.monoFamilies.skip(1).toList(),
            backgroundColor: _subtle,
            fontSize: (style.fontSize ?? 14) * 0.92,
          ),
        );
      case 'br':
        return TextSpan(text: '\n', style: style);
      case 'img':
        return TextSpan(text: node.attributes['alt'] ?? '');
      case 'input':
        return const TextSpan();
      default:
        return TextSpan(
          children: children.map((c) => _inline(c, style)).toList(),
        );
    }
  }

  /// [span] with taps going to [recognizer], so every piece of a link's text
  /// (bold, code, plain) opens it while still wrapping like normal text.
  InlineSpan _withRecognizer(InlineSpan span, GestureRecognizer recognizer) {
    if (span is! TextSpan) return span;
    return TextSpan(
      text: span.text,
      style: span.style,
      recognizer: recognizer,
      children: span.children
          ?.map((c) => _withRecognizer(c, recognizer))
          .toList(),
    );
  }

  TextStyle _bold(TextStyle style) =>
      style.copyWith(fontWeight: FontWeight.bold);

  Widget _codeBlock(md.Element element) {
    String code = '';
    String? language;
    final child = element.children?.first;
    if (child is md.Element && child.tag == 'code') {
      code = child.textContent;
      final cls = child.attributes['class'] ?? '';
      final match = RegExp(r'language-(\S+)').firstMatch(cls);
      if (match != null) language = match.group(1);
    }
    final cleaned = code.replaceAll(RegExp(r'\n$'), '');
    return _block(
      _CopyableCode(code: cleaned, language: language),
      top: 4,
      bottom: 4,
    );
  }

  static const _blockTags = {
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

  List<Widget> _listItemContent(md.Element item) {
    final content = <Widget>[];
    var run = <InlineSpan>[];
    void flush() {
      if (run.isEmpty) return;
      content.add(Text.rich(TextSpan(children: run, style: baseStyle)));
      run = <InlineSpan>[];
    }

    for (final child in item.children ?? const <md.Node>[]) {
      if (child is md.Element && _blockTags.contains(child.tag)) {
        flush();
        final widget = _visit(child);
        if (widget != null) content.add(widget);
      } else {
        run.add(_inline(child, baseStyle));
      }
    }
    flush();
    return content;
  }

  Widget _list(md.Element element, bool ordered) {
    final items = element.children ?? [];
    final widgets = <Widget>[];
    var index = int.tryParse(element.attributes['start'] ?? '') ?? 1;
    final lastNumber = index + items.length - 1;
    final markerWidth = ordered ? 12.0 + 8.0 * '$lastNumber'.length : 20.0;
    final bullet = const ['•', '◦', '▪'][_listDepth % 3];
    _listDepth++;
    for (final item in items) {
      if (item is! md.Element || item.tag != 'li') continue;
      final checkbox = _taskCheckbox(item);
      final Widget marker = checkbox != null
          ? Padding(
              padding: EdgeInsets.only(
                top:
                    ((baseStyle.fontSize ?? 15) * (baseStyle.height ?? 1.4) -
                        16) /
                    2,
              ),
              child: Icon(
                checkbox ? LucideIcons.squareCheck : LucideIcons.square,
                size: 16,
                color: checkbox ? _link : colors.mutedForeground,
              ),
            )
          : Text(ordered ? '$index.' : bullet, style: baseStyle);
      index++;
      final content = _listItemContent(item);
      widgets.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: checkbox != null ? 24 : markerWidth,
                child: marker,
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: content,
                ),
              ),
            ],
          ),
        ),
      );
    }
    _listDepth--;
    return _block(Column(children: widgets), top: 2, bottom: 2);
  }

  /// A task-list item's state: true when ticked, false when not, null for an
  /// ordinary item.
  bool? _taskCheckbox(md.Element item) {
    if (!(item.attributes['class'] ?? '').contains('task-list-item')) {
      return null;
    }
    md.Element? find(List<md.Node>? nodes) {
      for (final n in nodes ?? const <md.Node>[]) {
        if (n is! md.Element) continue;
        if (n.tag == 'input') return n;
        if (n.tag == 'p') return find(n.children);
      }
      return null;
    }

    final input = find(item.children);
    if (input == null) return null;
    return input.attributes['checked'] == 'true';
  }

  /// A GitHub alert (`> [!NOTE]`, `> [!WARNING]`, ...): a tinted box with its
  /// own icon and title.
  Widget _alert(md.Element element) {
    final type = RegExp(
      r'markdown-alert-(\w+)',
    ).firstMatch(element.attributes['class'] ?? '')?.group(1);
    final (IconData icon, Color color) = switch (type) {
      'tip' => (LucideIcons.lightbulb, AppColors.success),
      'important' => (
        LucideIcons.messageSquareWarning,
        const Color(0xffa78bfa),
      ),
      'warning' => (LucideIcons.triangleAlert, AppColors.warning),
      'caution' => (LucideIcons.octagonAlert, AppColors.danger),
      _ => (LucideIcons.info, AppColors.info),
    };
    final children = element.children ?? const <md.Node>[];
    final title = children.isNotEmpty ? children.first.textContent : '';
    return _block(
      Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.08),
          border: Border(left: BorderSide(color: color, width: 3)),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(icon, size: 15, color: color),
                const SizedBox(width: 6),
                Text(
                  title,
                  style: baseStyle.copyWith(
                    color: color,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            ...children.skip(1).map(_visit).whereType<Widget>(),
          ],
        ),
      ),
      top: 4,
      bottom: 4,
    );
  }

  Widget _table(md.Element element) {
    final rawRows =
        <({bool isHeader, List<String> textCells, List<md.Node?> cells})>[];
    for (final section in element.children ?? const <md.Node>[]) {
      if (section is! md.Element) continue;
      final isSectionHeader = section.tag == 'thead';
      for (final tr in section.children ?? const <md.Node>[]) {
        if (tr is! md.Element) continue;
        final cells = tr.children ?? [];
        final textCells = cells.map((c) {
          if (c is! md.Element) return '';
          return c.textContent.trim();
        }).toList();
        rawRows.add((
          isHeader: isSectionHeader,
          textCells: textCells,
          cells: cells,
        ));
      }
    }
    if (rawRows.isEmpty) return const SizedBox.shrink();

    final headerRow = rawRows.firstWhere(
      (r) => r.isHeader,
      orElse: () => rawRows.first,
    );
    final bodyRows = rawRows.where((r) => !r.isHeader).toList();
    final bodyColumnCount = bodyRows.isNotEmpty
        ? bodyRows
              .map((r) => r.textCells.length)
              .reduce((a, b) => a > b ? a : b)
        : headerRow.textCells.length;

    List<String> headerLabels = headerRow.textCells;
    List<md.Node?> headerCells = headerRow.cells;
    if (headerLabels.length < bodyColumnCount && bodyColumnCount > 1) {
      headerLabels = _splitTransposedHeader(headerLabels, bodyColumnCount);
      headerCells = List.filled(headerLabels.length, null);
    }

    final columnCount = headerLabels.length > bodyColumnCount
        ? headerLabels.length
        : bodyColumnCount;

    Widget makeCell(String text, {md.Node? cell, bool isHeader = false}) {
      final style = baseStyle.copyWith(
        fontSize: 13,
        height: 1.4,
        fontWeight: isHeader ? FontWeight.w600 : FontWeight.normal,
      );
      final nodes = cell is md.Element ? cell.children : null;
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: _maxCellWidth),
          child: nodes == null
              ? Text(text, style: style)
              : Text.rich(
                  TextSpan(
                    style: style,
                    children: [for (final n in nodes) _inline(n, style)],
                  ),
                ),
        ),
      );
    }

    final headerWidgets = [
      for (var i = 0; i < headerLabels.length; i++)
        makeCell(
          headerLabels[i],
          cell: i < headerCells.length ? headerCells[i] : null,
          isHeader: true,
        ),
    ];
    while (headerWidgets.length < columnCount) {
      headerWidgets.add(makeCell(''));
    }

    final dataRows = bodyRows.map((r) {
      final cells = [
        for (var i = 0; i < r.textCells.length; i++)
          makeCell(r.textCells[i], cell: r.cells[i]),
      ];
      while (cells.length < columnCount) {
        cells.add(makeCell(''));
      }
      return cells;
    }).toList();

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Table(
            border: TableBorder.all(color: _rule, width: 1),
            columnWidths: {
              for (var i = 0; i < columnCount; i++)
                i: const IntrinsicColumnWidth(),
            },
            children: [
              TableRow(
                decoration: BoxDecoration(color: _subtle),
                children: headerWidgets,
              ),
              for (final row in dataRows) TableRow(children: row),
            ],
          ),
        ],
      ),
    );
  }

  List<String> _splitTransposedHeader(List<String> cells, int targetCount) {
    if (cells.isEmpty) return cells;
    final first = cells.first;
    if (cells.length == 1 && first.contains(RegExp(r'\s{2,}|\n'))) {
      return first
          .split(RegExp(r'\s{2,}|\n'))
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
    }
    if (cells.length == 1) {
      final words = first
          .split(RegExp(r'\s+'))
          .where((s) => s.isNotEmpty)
          .toList();
      if (words.length >= targetCount) return words.sublist(0, targetCount);
      if (words.length > 1) return words;
    }
    return cells;
  }

  Widget _image(md.Element element) {
    final src = element.attributes['src'] ?? '';
    final alt = element.attributes['alt'] ?? '';
    if (src.isEmpty) {
      return _block(
        Text(alt, style: baseStyle.copyWith(fontStyle: FontStyle.italic)),
        top: 4,
        bottom: 4,
      );
    }
    return _block(_buildImage(src, alt), top: 4, bottom: 4);
  }

  Widget _buildImage(String src, String alt) {
    if (src.startsWith('data:image/svg') || src.endsWith('.svg')) {
      return _buildSvg(src, alt);
    }
    if (src.startsWith('data:')) {
      return _buildDataImage(src, alt);
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Image.network(
        src,
        fit: BoxFit.contain,
        width: _mdImageWidth,
        cacheWidth: _mdDecodeWidth,
        errorBuilder: (_, __, ___) => Text(
          alt.isNotEmpty ? alt : 'Image failed to load',
          style: baseStyle.copyWith(fontStyle: FontStyle.italic),
        ),
      ),
    );
  }

  Widget _buildSvg(String src, String alt) {
    if (src.startsWith('data:')) {
      final decoded = DataUriCache.textOf(src);
      if (decoded == null) {
        return Text(
          alt.isNotEmpty ? alt : 'Image failed to load',
          style: baseStyle.copyWith(fontStyle: FontStyle.italic),
        );
      }
      return SvgPicture.string(
        decoded,
        width: _mdImageWidth,
        fit: BoxFit.contain,
        placeholderBuilder: (_) => Text(
          alt.isNotEmpty ? alt : 'Loading SVG...',
          style: baseStyle.copyWith(fontStyle: FontStyle.italic),
        ),
      );
    }
    return SvgPicture.network(
      src,
      width: _mdImageWidth,
      fit: BoxFit.contain,
      placeholderBuilder: (_) => Text(
        alt.isNotEmpty ? alt : 'Loading SVG...',
        style: baseStyle.copyWith(fontStyle: FontStyle.italic),
      ),
    );
  }

  Widget _buildDataImage(String src, String alt) {
    // Cached bytes: handing the same list instance to Image.memory on every
    // build is what lets the image cache hit instead of re-decoding.
    final bytes = DataUriCache.bytesOf(src);
    if (bytes != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Image.memory(
          bytes,
          fit: BoxFit.contain,
          width: _mdImageWidth,
          cacheWidth: _mdDecodeWidth,
          errorBuilder: (_, __, ___) => Text(
            alt.isNotEmpty ? alt : 'Image failed to load',
            style: baseStyle.copyWith(fontStyle: FontStyle.italic),
          ),
        ),
      );
    } else {
      return Text(
        alt.isNotEmpty ? alt : 'Invalid image data',
        style: baseStyle.copyWith(fontStyle: FontStyle.italic),
      );
    }
  }

  Widget _text(String text, TextStyle style) => Text(text, style: style);

  void _openLink(String href) {
    if (href.isEmpty) return;
    final uri = Uri.tryParse(href);
    if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https')) {
      launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }
}

class _CopyableCode extends StatefulWidget {
  const _CopyableCode({required this.code, this.language});

  final String code;
  final String? language;

  @override
  State<_CopyableCode> createState() => _CopyableCodeState();
}

class _CopyableCodeState extends State<_CopyableCode> {
  bool _copied = false;
  bool _wrap = false;

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.code));
    if (!mounted) return;
    setState(() => _copied = true);
    Future.delayed(Motion.feedbackHold, () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final headerColor = isDark
        ? const Color(0xff21252b)
        : const Color(0xffeef1f5);
    final iconColor = isDark
        ? const Color(0xffa0aec0)
        : const Color(0xff64748b);
    final language = widget.language;

    Widget action(IconData icon, VoidCallback onTap, {bool active = false}) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 6),
          child: Icon(
            icon,
            size: 14,
            color: active ? Theme.of(context).colorScheme.primary : iconColor,
          ),
        ),
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            color: headerColor,
            padding: const EdgeInsets.only(left: 12, right: 5),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    language == null || language.isEmpty ? 'code' : language,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: iconColor,
                      fontFamily: CodeHighlightView.monoFamilies.first,
                    ),
                  ),
                ),
                action(
                  LucideIcons.wrapText,
                  () => setState(() => _wrap = !_wrap),
                  active: _wrap,
                ),
                action(
                  LucideIcons.maximize2,
                  () => openCodeViewer(
                    context,
                    code: widget.code,
                    language: language,
                  ),
                ),
                action(_copied ? LucideIcons.check : LucideIcons.copy, _copy),
              ],
            ),
          ),
          CodeHighlightView(
            code: widget.code,
            language: language,
            lineNumbers: false,
            wrap: _wrap,
            borderRadius: BorderRadius.zero,
          ),
        ],
      ),
    );
  }
}
