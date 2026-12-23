import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/domain/models/gaia_models.dart';
import 'package:voyager/features/gaia/companion/gaia_card_view.dart';
import 'package:voyager/features/gaia/companion/gaia_chat_tools.dart';

/// A permission card shows what it asks to allow, not just where (GA-002).
void main() {
  Future<void> pump(
    WidgetTester tester,
    String tool,
    Map<String, Object?> input,
  ) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: GaiaCardView(
            card: GaiaCardPart(
              id: 'c',
              kind: GaiaCardKind.permission,
              tool: tool,
              input: gaiaTrimmedInput(input),
            ),
            waiting: true,
            onAllow: () {},
            onReject: () {},
          ),
        ),
      ),
    ),
  );

  final cut = find.textContaining('Too long to show in full');

  testWidgets("an edit's old and new text", (tester) async {
    await pump(tester, 'Edit', {
      'file_path': r'C:\app\main.dart',
      'old_string': 'safe();',
      'new_string': '',
      'replace_all': false,
    });
    expect(find.text(r'C:\app\main.dart'), findsOneWidget);
    expect(find.text('Replace:\nsafe();\nWith:\n(nothing)'), findsOneWidget);
    expect(cut, findsNothing);
  });

  testWidgets("a Codex edit's diff, and a command's folder", (tester) async {
    await pump(tester, 'Edit', {'path': 'a.txt', 'diff': '-old\n+new'});
    expect(find.text('Change:\n-old\n+new'), findsOneWidget);

    await pump(tester, 'Shell', {'command': 'del *', 'cwd': r'C:\Photos'});
    expect(find.text('del *'), findsOneWidget);
    expect(find.text(r'In C:\Photos'), findsOneWidget);
  });

  testWidgets('a description of the call itself, and an option off', (
    tester,
  ) async {
    await pump(tester, 'mcp__site__post', {
      'url': 'https://a.io',
      'description': 'The text to post',
      'verify': false,
    });
    expect(
      find.text('description: The text to post\nverify: false'),
      findsOneWidget,
    );
  });

  testWidgets('a call too long for the card says so', (tester) async {
    await pump(tester, 'Bash', {'command': 'echo ${'x' * 3000}; del *'});
    expect(cut, findsOneWidget);
    await pump(tester, 'Write', {'file_path': 'a', 'content': 'x' * 2001});
    expect(cut, findsOneWidget);
    await pump(tester, 'Write', {'file_path': 'a', 'content': 'x' * 2000});
    expect(cut, findsNothing);
  });
}
