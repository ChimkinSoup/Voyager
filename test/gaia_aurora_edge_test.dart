import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/features/gaia/companion/gaia_aurora_edge.dart';

void main() {
  setUp(() => GaiaAuroraEdge.animate = false);
  tearDown(() => GaiaAuroraEdge.animate = true);

  // The edge's eased target: 1 lit, 0 at rest.
  double? lit(WidgetTester tester) => tester
      .widget<TweenAnimationBuilder<double>>(
        find.descendant(
          of: find.byType(GaiaAuroraEdge),
          matching: find.byType(TweenAnimationBuilder<double>),
        ),
      )
      .tween
      .end;

  testWidgets('a focus lost under a hold keeps the edge lit until it ends', (
    tester,
  ) async {
    final field = FocusNode();
    final other = FocusNode();
    final hold = ValueNotifier(false);
    addTearDown(() {
      field.dispose();
      other.dispose();
      hold.dispose();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Column(
          children: [
            GaiaAuroraEdge(
              focusNode: field,
              hold: hold,
              child: Focus(focusNode: field, child: const SizedBox(height: 40)),
            ),
            Focus(focusNode: other, child: const SizedBox(height: 40)),
          ],
        ),
      ),
    );
    field.requestFocus();
    await tester.pump();
    expect(lit(tester), 1);

    // A click takes the focus and gives it back: lit throughout.
    hold.value = true;
    other.requestFocus();
    await tester.pump();
    expect(lit(tester), 1);
    field.requestFocus();
    await tester.pump();
    hold.value = false;
    await tester.pump();
    expect(lit(tester), 1);

    // One that doesn't give it back: dim once the hold ends.
    hold.value = true;
    other.requestFocus();
    await tester.pump();
    expect(lit(tester), 1);
    hold.value = false;
    await tester.pump();
    expect(lit(tester), 0);
  });

  testWidgets('a hold does not light an edge that was not lit', (
    tester,
  ) async {
    final field = FocusNode();
    final hold = ValueNotifier(true);
    addTearDown(() {
      field.dispose();
      hold.dispose();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: GaiaAuroraEdge(
          focusNode: field,
          hold: hold,
          child: Focus(focusNode: field, child: const SizedBox(height: 40)),
        ),
      ),
    );
    field.requestFocus();
    await tester.pump();
    field.unfocus();
    await tester.pump();
    expect(lit(tester), 1, reason: 'held while the click is in flight');
    hold.value = false;
    await tester.pump();
    expect(lit(tester), 0);
  });
}
