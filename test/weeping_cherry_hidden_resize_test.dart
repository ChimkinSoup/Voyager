import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/features/life_tracker/weeping_cherry_canvas.dart';

// The shell keeps the Life page mounted out of sight, and the soft keyboard
// resizes every page: the hidden tree re-baked its scene (a few hundred ms on
// the UI thread, which on Android is the main thread) on every field tap, so
// the page being typed in froze.
void main() {
  Widget tree({required bool visible, required double height}) =>
      Directionality(
        textDirection: TextDirection.ltr,
        child: TickerMode(
          enabled: visible,
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 400,
              height: height,
              child: const WeepingCherryCanvas(weeksLived: 100),
            ),
          ),
        ),
      );

  testWidgets('a hidden tree waits to be shown before re-baking a resize', (
    tester,
  ) async {
    await tester.pumpWidget(tree(visible: false, height: 800));
    final baked = weepingCherryBakeCount;

    await tester.pumpWidget(tree(visible: false, height: 500));
    await tester.pump(const Duration(milliseconds: 400));
    expect(weepingCherryBakeCount, baked);

    await tester.pumpWidget(tree(visible: true, height: 500));
    await tester.pump(const Duration(milliseconds: 400));
    expect(weepingCherryBakeCount, baked + 1);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a tree in sight re-bakes once a resize settles', (tester) async {
    await tester.pumpWidget(tree(visible: true, height: 800));
    final baked = weepingCherryBakeCount;

    await tester.pumpWidget(tree(visible: true, height: 500));
    expect(weepingCherryBakeCount, baked);
    await tester.pump(const Duration(milliseconds: 300));
    expect(weepingCherryBakeCount, baked + 1);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}
