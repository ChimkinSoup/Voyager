import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/core/widgets/silent_tooltips.dart';

void main() {
  Widget app({required bool shown}) {
    const button = IconButton(
      tooltip: 'Manage lists',
      onPressed: null,
      icon: Icon(Icons.settings),
    );
    return MaterialApp(
      home: Scaffold(
        body: SilentTooltips(
          child: shown ? const ShownTooltips(child: button) : button,
        ),
      ),
    );
  }

  testWidgets('a silent tooltip names its button but never shows (BUG-802)', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(app(shown: false));
    expect(
      tester.getSemantics(find.byType(IconButton)).tooltip,
      'Manage lists',
    );
    await tester.longPress(find.byType(IconButton), warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Manage lists'), findsNothing);
    handle.dispose();
  });

  testWidgets('ShownTooltips brings them back', (tester) async {
    await tester.pumpWidget(app(shown: true));
    await tester.longPress(find.byType(IconButton), warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Manage lists'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
