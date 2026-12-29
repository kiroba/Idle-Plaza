// Slice A: on the map home, the thumb stick walks the operator and the Halo
// moves on its own; the Arcade tap and pan/zoom keep working; no name labels.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:idle_plaza/idle_plaza_home.dart';
import 'package:idle_plaza/plaza_topdown_screen.dart';
import 'package:idle_plaza/src/plaza_topdown.dart';
import 'package:idle_plaza/src/plaza_walk.dart';

void main() {
  const verde = Size(480, 854);

  void sized(WidgetTester tester, Size size) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }

  PlazaFiguresPainter figures(WidgetTester tester) {
    final w = tester.widget<CustomPaint>(
      find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is PlazaFiguresPainter,
      ),
    );
    return w.painter! as PlazaFiguresPainter;
  }

  Future<void> frames(WidgetTester tester, int n) async {
    for (var i = 0; i < n; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  testWidgets('home shows the operator, the Halo and the stick', (
    tester,
  ) async {
    sized(tester, verde);
    await tester.pumpWidget(const MaterialApp(home: IdlePlazaHome()));
    await tester.pump();
    expect(find.byKey(const Key('plaza-walk-stick')), findsOneWidget);
    final walk = figures(tester).walk;
    expect(walk.halo.floating, isFalse);
    expect(find.byTooltip('Find me'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('pushing the stick up walks the operator north', (tester) async {
    sized(tester, verde);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: PlazaMapView(animate: true, haloSeed: 1)),
      ),
    );
    await tester.pump();
    final walk = figures(tester).walk;
    final start = walk.operator.position;
    final haloStart = walk.halo.position;

    final stick = tester.getCenter(find.byKey(const Key('plaza-walk-stick')));
    final g = await tester.startGesture(stick);
    await g.moveBy(const Offset(0, -20));
    await g.moveBy(const Offset(0, -30));
    // You arrive on the south rim facing the desk (Nov 22), so about half a
    // second north is clear floor; a full second would reach the desk and
    // stop there.
    await frames(tester, 30);
    expect(walk.operator.position.y, greaterThan(start.y + 1));
    expect(walk.operator.moving, isTrue);

    await g.up();
    await frames(tester, 10);
    final stopped = walk.operator.position;
    await frames(tester, 30);
    expect(walk.operator.position.distanceTo(stopped), lessThan(1e-9));

    // The Halo lives on its own whatever the operator does.
    await frames(tester, 240);
    expect(walk.halo.decisions, greaterThan(0));
    expect(walk.halo.position.distanceTo(haloStart), greaterThan(0.1));

    await tester.pumpWidget(const SizedBox()); // stop the ticker
    expect(tester.takeException(), isNull);
  });

  testWidgets('Arcade tap still opens with the stage running', (tester) async {
    sized(tester, verde);
    var opened = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlazaMapView(
            animate: true,
            haloSeed: 2,
            onOpenArcade: () => opened++,
          ),
        ),
      ),
    );
    await tester.pump();
    final plan = PlazaTopDownPlan();
    final frame = TopDownFrame(side: 640, halfExtent: plan.viewHalfExtent);
    final c = plan.arcadeSpot.circle!;
    final o = frame.toCanvas(c.center.x, c.center.y);
    final paint = find.byWidgetPredicate(
      (w) => w is CustomPaint && w.painter is PlazaTopDownPainter,
    );
    final rect = tester.getRect(paint);
    final k = rect.width / 640;
    await tester.tapAt(rect.topLeft + Offset(o.px, o.py) * k);
    await frames(tester, 2);
    expect(opened, 1);
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });

  testWidgets('Find me zooms in on the operator', (tester) async {
    sized(tester, verde);
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: PlazaMapView(haloSeed: 3))),
    );
    await tester.pump();
    final iv = tester.widget<InteractiveViewer>(find.byType(InteractiveViewer));
    // x-axis scale (getMaxScaleOnAxis also counts z, which stays 1).
    final before = iv.transformationController!.value.entry(0, 0);
    await tester.tap(find.byTooltip('Find me'));
    await tester.pump();
    final after = iv.transformationController!.value.entry(0, 0);
    expect(after, greaterThan(before * 2));
    expect(tester.takeException(), isNull);
  });

  test('stick maps to plan axes (y up is north)', () {
    expect(stickFromDrag(0, -10, 10).y, 1);
  });
}
