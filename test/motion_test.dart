import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spark/app/motion.dart';
import 'package:spark/features/chat/chat_screen.dart';
import 'package:spark/shared/widgets/motion_widgets.dart';

void main() {
  test('exits are shorter than their entrances', () {
    expect(Motion.baseExit, lessThan(Motion.base));
    expect(Motion.slowExit, lessThan(Motion.slow));
    expect(Motion.instant, lessThan(Motion.fast));
  });

  test('only new tail messages count as arrivals', () {
    bool arrival(
      String id,
      int index, {
      Set<String>? history = const {'a', 'b'},
      Set<String> played = const {},
    }) => isMessageArrival(
      id: id,
      index: index,
      total: 4,
      history: history,
      played: played,
    );

    expect(arrival('c', 3), isTrue);
    expect(arrival('c', 2), isTrue);
    expect(arrival('a', 3), isFalse);
    expect(arrival('c', 0), isFalse);
    expect(arrival('c', 3, played: {'c'}), isFalse);
    expect(arrival('c', 3, history: null), isFalse);
  });

  test('entrance stagger is capped', () {
    final group = EntranceGroup();
    expect(group.shouldAnimate(0), isTrue);
    expect(group.shouldAnimate(Motion.staggerCap), isFalse);
  });

  testWidgets('an entrance row ends fully visible', (tester) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: EntranceItem(
          group: EntranceGroup(),
          index: 2,
          child: const Text('row'),
        ),
      ),
    );
    expect(find.byType(Opacity), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.byType(Opacity), findsNothing);
    expect(find.text('row'), findsOneWidget);
  });

  testWidgets('reduced motion disables the attention pulse', (tester) async {
    await tester.pumpWidget(
      const MediaQuery(
        data: MediaQueryData(disableAnimations: true),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: AttentionPulse(child: Text('banner')),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(Transform), findsNothing);
    await tester.pumpAndSettle();
  });
}
