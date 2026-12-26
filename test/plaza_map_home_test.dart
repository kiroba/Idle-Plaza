// Slice 1b: the OmniPlaza map is the app's home, a tap on the Arcade on the
// map opens the Arcade (cabinets unchanged), and the places not on the map
// yet stay reachable from a plain list under it.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:idle_plaza/idle_plaza_home.dart';
import 'package:idle_plaza/plaza_topdown_screen.dart';
import 'package:idle_plaza/src/plaza_places.dart';
import 'package:idle_plaza/src/plaza_topdown.dart';

void main() {
  Future<void> pumpHome(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(home: IdlePlazaHome()));
    await tester.pump();
    await tester.pump();
  }

  /// Screen point of canvas pixel [canvas] on the painted map.
  Offset onMap(WidgetTester tester, Offset canvas) {
    final paint = find.byWidgetPredicate(
      (w) => w is CustomPaint && w.painter is PlazaTopDownPainter,
    );
    final rect = tester.getRect(paint);
    final k = rect.width / 640;
    return rect.topLeft + canvas * k;
  }

  Offset arcadeCanvasPoint() {
    final plan = PlazaTopDownPlan();
    final frame = TopDownFrame(side: 640, halfExtent: plan.viewHalfExtent);
    final c = plan.arcadeSpot.circle!;
    final o = frame.toCanvas(c.center.x, c.center.y);
    return Offset(o.px, o.py);
  }

  testWidgets('home is the map, with the unplaced places listed', (
    tester,
  ) async {
    await pumpHome(tester, const Size(480, 854)); // Verde-sized portrait
    expect(find.byType(PlazaMapView), findsOneWidget);
    expect(find.text('Plaza Map'), findsOneWidget); // bottom nav
    expect(find.text('Not on the map yet'), findsOneWidget);
    for (final p in unplacedPlazaPlaces) {
      expect(find.text(p.title), findsWidgets);
    }
    expect(find.text('All places'), findsOneWidget);
    expect(find.text('Enter the Arcade'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tapping the Arcade on the map opens the Arcade', (tester) async {
    await pumpHome(tester, const Size(480, 854));
    await tester.tapAt(onMap(tester, arcadeCanvasPoint()));
    await tester.pump();
    expect(find.byType(PlazaMapView), findsNothing);
    expect(find.text('Arcade screens'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a tap on the seed does not open anything', (tester) async {
    await pumpHome(tester, const Size(480, 854));
    await tester.tapAt(onMap(tester, const Offset(320, 320)));
    await tester.pump();
    expect(find.byType(PlazaMapView), findsOneWidget);
    expect(find.text('Arcade screens'), findsNothing);
  });

  testWidgets('Enter the Arcade button opens the Arcade', (tester) async {
    await pumpHome(tester, const Size(480, 854));
    await tester.tap(find.text('Enter the Arcade'));
    await tester.pump();
    expect(find.text('Arcade screens'), findsOneWidget);
  });

  testWidgets('landscape (rotation) does not throw', (tester) async {
    await pumpHome(tester, const Size(854, 480));
    await tester.pump();
    expect(find.byType(PlazaMapView), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('All places opens the plain list of every place', (tester) async {
    // Tall viewport: the lazy list builds every row without scrolling.
    await pumpHome(tester, const Size(800, 2400));
    await tester.tap(find.text('All places'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('All Plaza places'), findsOneWidget);
    expect(find.text('Plaza Gathering Destinations'), findsOneWidget);
    for (final p in plazaPlaces) {
      expect(find.text(p.title), findsWidgets);
    }
  });
}
