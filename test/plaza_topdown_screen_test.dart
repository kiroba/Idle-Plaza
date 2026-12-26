// Step zero: the top-down Plaza screen builds, pans, zooms and resets
// without errors, and shows the model's Arcade address in its legend.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:idle_plaza/plaza_topdown_screen.dart';

void main() {
  Future<void> pumpScreen(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(home: PlazaTopDownScreen()));
    await tester.pump();
  }

  testWidgets('shows the Plaza top-down with the Arcade legend', (
    tester,
  ) async {
    await pumpScreen(tester, const Size(480, 854)); // Verde-sized portrait
    expect(find.text('OmniPlaza · Level 0'), findsOneWidget);
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(find.byType(CustomPaint), findsWidgets);
    expect(
      find.text('Arcade · Level 0 · Games Avenue · Ring 1'),
      findsOneWidget,
    );
    expect(find.text('OmniMind shops (Ring 0 + Ring 1)'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('pan, zoom, reset and rotate do not throw', (tester) async {
    await pumpScreen(tester, const Size(480, 854));
    final viewer = find.byType(InteractiveViewer);
    await tester.drag(viewer, const Offset(-80, 60));
    await tester.pump();
    // Pinch out with two pointers.
    final c = tester.getCenter(viewer);
    final g1 = await tester.startGesture(c - const Offset(20, 0));
    final g2 = await tester.startGesture(c + const Offset(20, 0));
    await g1.moveBy(const Offset(-60, 0));
    await g2.moveBy(const Offset(60, 0));
    await tester.pump();
    await g1.up();
    await g2.up();
    await tester.pump();
    await tester.tap(find.byTooltip('Fit the whole Plaza'));
    await tester.pump();
    // Landscape (rotation): refits after the frame.
    tester.view.physicalSize = const Size(854, 480);
    await tester.pump();
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
