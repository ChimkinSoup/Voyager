// BUG-719: at a large font a tile's front ran past the tile's bottom (and
// top) edge — five lines of bodySmall at text scale 2.0 are taller than a
// phone-sized tile, and an equation's line is taller than a prose line, so a
// line cap alone never bounded the height.

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/core/theme/voyager_theme.dart';
import 'package:voyager/domain/models/study_models.dart';
import 'package:voyager/features/study/study_card_tile.dart';
import 'package:voyager/features/study/study_rich_text.dart';

import 'narrow_window_harness.dart' show loadRealFonts;

final _now = DateTime.utc(2026, 12, 8);

Future<void> _pumpTile(
  WidgetTester tester,
  String front, {
  required double textScale,
}) async {
  await loadRealFonts(tester);
  tester.view.physicalSize = const Size(361, 794);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await tester.pumpWidget(
    MaterialApp(
      theme: VoyagerTheme.dark(),
      home: Scaffold(
        body: Center(
          // A phone's two-column grid cell.
          child: SizedBox(
            width: 165,
            height: 165,
            child: StudyCardTile(
              card: StudyCard(
                id: 'card',
                createdAt: _now,
                updatedAt: _now,
                deckId: 'deck',
                frontText: front,
                backText: 'back',
                dueAt: _now,
              ),
              showBack: false,
              onFlipped: (_) {},
              multiSelectEnabled: false,
              selected: false,
              onToggleSelected: (_) {},
              onEdit: () {},
              onReverse: () {},
              onResetProgress: () {},
              onDelete: () {},
              now: _now,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 500));
}

/// The front's text is drawn whole inside the face, above the due count.
void _expectFits(WidgetTester tester) {
  expect(tester.takeException(), isNull);
  final text = find.byType(StudyRichText).first;
  final paragraph = tester.renderObject<RenderParagraph>(
    find.descendant(of: text, matching: find.byType(RichText)).first,
  );
  final length = paragraph.text.toPlainText().length;
  final boxes = paragraph.getBoxesForSelection(
    TextSelection(baseOffset: 0, extentOffset: length),
  );
  final bottom = boxes.map((b) => b.bottom).reduce((a, b) => a > b ? a : b);
  expect(
    bottom,
    lessThanOrEqualTo(paragraph.size.height + 0.5),
    reason: 'the paragraph lays out taller than it is drawn',
  );
  final face = tester.getRect(find.byType(Card).first);
  final drawn = MatrixUtils.transformRect(
    paragraph.getTransformTo(null),
    Offset.zero & paragraph.size,
  );
  expect(drawn.top, greaterThanOrEqualTo(face.top), reason: '$drawn in $face');
  final count = tester.getRect(find.text('0'));
  expect(
    drawn.bottom,
    lessThanOrEqualTo(count.top + 0.5),
    reason: '$drawn above $count',
  );
}

void main() {
  const prose =
      'Which phase of mitosis lines the chromosomes up along the middle of '
      'the cell before they are pulled apart to the poles?';
  const math =
      r'Mitosis $\frac{a}{b}$ and $x^2 + y_1$ — which phase lines the '
      r'chromosomes up along the plate?';

  for (final scale in [1.0, 2.0]) {
    testWidgets(
      'BUG-719: a long prose front fits its tile at text scale $scale',
      (tester) async {
        await _pumpTile(tester, prose, textScale: scale);
        _expectFits(tester);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );

    testWidgets(
      'BUG-719: a front with LaTeX fits its tile at text scale $scale',
      (tester) async {
        await _pumpTile(tester, math, textScale: scale);
        _expectFits(tester);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
  }
}
