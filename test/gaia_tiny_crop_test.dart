import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/features/gaia/companion/gaia_crop_overlay.dart';
import 'package:voyager/features/gaia/companion/gaia_image_thumb.dart';

void main() {
  testWidgets('a drag under 24 of the frame\'s pixels starts over', (
    tester,
  ) async {
    final done = <Rect?>[];
    await tester.pumpWidget(
      MaterialApp(
        // Twice the view's width: a monitor at 200%.
        home: GaiaCropOverlay(
          path: 'shot.bmp',
          pixelWidth: 1600,
          onDone: done.add,
        ),
      ),
    );

    Future<void> drag(Offset by) async {
      final mouse = await tester.startGesture(
        const Offset(200, 200),
        kind: PointerDeviceKind.mouse,
      );
      await mouse.moveBy(by);
      await tester.pump();
      await mouse.up();
      await tester.pump();
    }

    await drag(const Offset(11, 11));
    await drag(const Offset(100, 11));
    expect(done, isEmpty);
    expect(find.textContaining('Drag to capture'), findsOneWidget);

    await drag(const Offset(13, 13));
    expect(done.single!.size, const Size(26, 26));
  });

  testWidgets('a thumbnail is never narrower than its label', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Align(
          alignment: Alignment.topLeft,
          // Never loads here, so the image itself takes no width.
          child: GaiaImageThumb(path: 'tiny.png', label: 12, height: 56),
        ),
      ),
    );
    final thumb = tester.getRect(find.byType(ClipRRect));
    final label = tester.getRect(find.text('[image 12]'));
    expect(thumb.height, 56);
    expect(label.left, greaterThan(thumb.left));
    expect(label.right, lessThan(thumb.right));
  });
}
