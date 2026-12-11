import 'package:flutter/material.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/core/layout/compact_text_scaler.dart';
import 'package:voyager/features/study/study_rich_text.dart';

void main() {
  test('headings shrink most, body text a little, small labels not at all', () {
    const scaler = CompactTextScaler(TextScaler.noScaling);
    expect(scaler.scale(11), 11);
    expect(scaler.scale(12), 12);
    expect(scaler.scale(16), 15);
    expect(scaler.scale(36), 30);
  });

  test("the system's own text scale still applies on top", () {
    const scaler = CompactTextScaler(TextScaler.linear(2));
    expect(scaler.scale(16), 30);
  });

  testWidgets('only the phone shell gets it', (tester) async {
    TextScaler? seen;
    Future<void> pumpAt(Size size) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(
        CompactTextScale(
          child: Builder(
            builder: (context) {
              seen = MediaQuery.textScalerOf(context);
              return const SizedBox();
            },
          ),
        ),
      );
    }

    addTearDown(tester.view.reset);
    await pumpAt(const Size(361, 794));
    expect(seen, isA<CompactTextScaler>());
    await pumpAt(const Size(1200, 800));
    expect(seen, isNot(isA<CompactTextScaler>()));
  });

  testWidgets("a study card's inline math shrinks with its text", (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            textScaler: CompactTextScaler(TextScaler.noScaling),
          ),
          child: const StudyRichText(
            r'so $x^2$',
            style: TextStyle(fontSize: 16),
          ),
        ),
      ),
    );
    final math = tester.widget<Math>(find.byType(Math));
    expect(math.textScaleFactor, moreOrLessEquals(15 / 16));
  });
}
