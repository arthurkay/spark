import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart' show ShadcnApp;
import 'package:spark/shared/widgets/markdown_view.dart';

String _paragraphText(WidgetTester tester) => tester
    .widgetList<RichText>(find.byType(RichText))
    .map((r) => r.text.toPlainText())
    .join('|');

void main() {
  testWidgets('a hard line break (two trailing spaces) renders as a newline', (
    tester,
  ) async {
    await tester.pumpWidget(
      const ShadcnApp(
        home: MarkdownView(data: 'One sentence.  \nAnother sentence.'),
      ),
    );
    final text = _paragraphText(tester);
    expect(text, contains('One sentence.\nAnother sentence.'));
    expect(text, isNot(contains('sentence.Another')));
  });
}
