import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:omni_suite/catalog.dart';
import 'package:omni_suite/main.dart';

void main() {
  for (final size in [const Size(400, 860), const Size(1280, 860)]) {
    testWidgets('home and every tool page build at ${size.width.round()} px wide', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const OmniSuiteApp());
      await tester.pumpAndSettle();
      expect(find.text('Omni Suite'), findsOneWidget);
      for (final (_, tool) in allTools) {
        final nav = tester.state<NavigatorState>(find.byType(Navigator));
        nav.push(MaterialPageRoute(builder: tool.builder));
        await tester.pumpAndSettle();
        expect(find.text(tool.name), findsWidgets, reason: tool.id);
        expect(tester.takeException(), isNull, reason: tool.id);
        nav.pop();
        await tester.pumpAndSettle();
      }
    });
  }

  testWidgets('search narrows the list', (tester) async {
    await tester.pumpWidget(const OmniSuiteApp());
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('search')), 'merge');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tool-pdf-merge')), findsOneWidget);
    expect(find.byKey(const Key('tool-ocr')), findsNothing);
  });
}
