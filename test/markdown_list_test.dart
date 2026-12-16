import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart' as shadcn;
import 'package:spark/shared/widgets/markdown_view.dart';

void main() {
  testWidgets('a list item keeps inline code on the same line as its text', (
    tester,
  ) async {
    await tester.pumpWidget(
      shadcn.ShadcnApp(
        theme: shadcn.ThemeData(
          colorScheme: shadcn.ColorSchemes.lightZinc,
          radius: 0.5,
        ),
        home: const SingleChildScrollView(
          child: MarkdownView(data: '- `npm test`: 68/68 passing\n- plain'),
        ),
      ),
    );
    final texts = tester
        .widgetList<RichText>(find.byType(RichText))
        .map((r) => r.text.toPlainText())
        .toList();
    expect(
      texts.where((t) => t.contains('68/68 passing')).single,
      contains('npm test'),
    );
  });
}
