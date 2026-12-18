import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart' show LucideIcons, ShadcnApp;
import 'package:spark/shared/widgets/markdown_view.dart';

String _allText(WidgetTester tester) => tester
    .widgetList<RichText>(find.byType(RichText))
    .map((r) => r.text.toPlainText())
    .join('|');

Future<void> _pump(WidgetTester tester, String data) => tester.pumpWidget(
  ShadcnApp(
    home: SingleChildScrollView(child: MarkdownView(data: data)),
  ),
);

void main() {
  group('splitStreamingMarkdown', () {
    test('finished blocks end at the last blank line', () {
      final s = splitStreamingMarkdown('# Title\n\nFirst para.\n\nStill writ');
      expect(s.done, '# Title\n\nFirst para.');
      expect(s.tail, 'Still writ');
    });

    test('an open code fence is never finished', () {
      final s = splitStreamingMarkdown('Intro.\n\n```dart\nvoid main() {\n\n');
      expect(s.done, 'Intro.');
      expect(s.tail, startsWith('```dart'));
    });

    test('a closed fence counts as finished', () {
      final s = splitStreamingMarkdown('```\na\n\nb\n```\n\nNext');
      expect(s.done, '```\na\n\nb\n```');
      expect(s.tail, 'Next');
    });

    test('no blank line yet means nothing is finished', () {
      final s = splitStreamingMarkdown('Just one line');
      expect(s.done, isEmpty);
      expect(s.tail, 'Just one line');
    });
  });

  group('stripHtmlTags', () {
    test('turns <br> into a line break and drops formatting tags', () {
      expect(stripHtmlTags('a<br>b<br/>c'), 'a\nb\nc');
      expect(stripHtmlTags('Press <kbd>Ctrl</kbd>'), 'Press Ctrl');
    });

    test('leaves text that only looks like a tag', () {
      expect(stripHtmlTags('Vec<String> and a < b'), 'Vec<String> and a < b');
    });
  });

  testWidgets('task list items show checkboxes', (tester) async {
    await _pump(tester, '- [x] done\n- [ ] todo');
    expect(find.byIcon(LucideIcons.squareCheck), findsOneWidget);
    expect(find.byIcon(LucideIcons.square), findsOneWidget);
    expect(_allText(tester), isNot(contains('•')));
  });

  testWidgets('ordered lists keep their start number', (tester) async {
    await _pump(tester, '3. three\n4. four');
    final text = _allText(tester);
    expect(text, contains('3.'));
    expect(text, contains('4.'));
    expect(text, isNot(contains('1.')));
  });

  testWidgets('nested lists use a different bullet', (tester) async {
    await _pump(tester, '- outer\n  - inner');
    final text = _allText(tester);
    expect(text, contains('•'));
    expect(text, contains('◦'));
  });

  testWidgets('table cells keep inline formatting and <br>', (tester) async {
    await _pump(tester, '| Name | Note |\n|---|---|\n| **bold** | a<br>b |');
    final bold = tester
        .widgetList<RichText>(find.byType(RichText))
        .expand((r) {
          final spans = <TextSpan>[];
          r.text.visitChildren((s) {
            if (s is TextSpan) spans.add(s);
            return true;
          });
          return spans;
        })
        .where((s) => s.text == 'bold');
    expect(bold, isNotEmpty);
    expect(bold.first.style?.fontWeight, FontWeight.bold);
    expect(_allText(tester), contains('a\nb'));
  });

  testWidgets('links are tappable text spans', (tester) async {
    await _pump(tester, 'See [the docs](https://example.com) here.');
    final spans = <TextSpan>[];
    for (final r in tester.widgetList<RichText>(find.byType(RichText))) {
      r.text.visitChildren((s) {
        if (s is TextSpan) spans.add(s);
        return true;
      });
    }
    final link = spans.firstWhere((s) => s.text == 'the docs');
    expect(link.recognizer, isA<TapGestureRecognizer>());
  });

  testWidgets('GitHub alerts render as a titled box', (tester) async {
    await _pump(tester, '> [!WARNING]\n> Careful here.');
    expect(find.byIcon(LucideIcons.triangleAlert), findsOneWidget);
    final text = _allText(tester);
    expect(text, contains('Warning'));
    expect(text, contains('Careful here.'));
    expect(text, isNot(contains('[!WARNING]')));
  });
}
