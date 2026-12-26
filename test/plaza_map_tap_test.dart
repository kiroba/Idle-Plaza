// Slice 1b: canvas <-> plan mapping, the Arcade tap test, and which places
// are on the map. Pure Dart: runs under `flutter test` and `dart test`.
import 'package:flutter_test/flutter_test.dart';
import 'package:idle_plaza/src/plaza_places.dart';
import 'package:idle_plaza/src/plaza_topdown.dart';

void main() {
  final plan = PlazaTopDownPlan();
  final frame = TopDownFrame(side: 640, halfExtent: plan.viewHalfExtent);

  ({double px, double py}) canvasOf(double x, double y) => frame.toCanvas(x, y);

  group('frame', () {
    test('seed is the canvas centre; north is up', () {
      final c = canvasOf(0, 0);
      expect(c.px, closeTo(320, 1e-9));
      expect(c.py, closeTo(320, 1e-9));
      expect(canvasOf(0, 1).py, lessThan(320));
      expect(canvasOf(1, 0).px, greaterThan(320));
    });

    test('toPlan undoes toCanvas', () {
      for (final p in [(0.0, 0.0), (1.5, -2.25), (-3.0, 4.0)]) {
        final c = canvasOf(p.$1, p.$2);
        final back = frame.toPlan(c.px, c.py);
        expect(back.x, closeTo(p.$1, 1e-9));
        expect(back.y, closeTo(p.$2, 1e-9));
      }
    });
  });

  group('Arcade tap', () {
    final a = plan.arcadeSpot.circle!;
    final ao = canvasOf(a.center.x, a.center.y);

    test('a tap on the Arcade spot opens it', () {
      expect(plan.arcadeHitAt(frame, ao.px, ao.py), isTrue);
    });

    test('a tap on the Arcade name opens it', () {
      final lx = ao.px - (a.radius * frame.scale + arcadeLabelGapPx);
      expect(plan.arcadeHitAt(frame, lx, ao.py), isTrue);
    });

    test('the seed and every other spot do not open the Arcade', () {
      expect(plan.arcadeHitAt(frame, 320, 320), isFalse);
      for (final z in plan.storefronts) {
        if (z.id == plan.arcadeSpot.id) continue;
        final c = z.circle!;
        final o = canvasOf(c.center.x, c.center.y);
        final dx = o.px - ao.px, dy = o.py - ao.py;
        // Spots far enough from the Arcade (beyond its name box) never hit.
        if (dx * dx + dy * dy < 60 * 60) continue;
        expect(plan.arcadeHitAt(frame, o.px, o.py), isFalse, reason: z.id);
      }
    });

    test('finger slop grows the hit area', () {
      final r = a.radius * frame.scale;
      final x = ao.px + r + 10, y = ao.py;
      expect(plan.arcadeHitAt(frame, x, y), isFalse);
      expect(plan.arcadeHitAt(frame, x, y, slopPx: 12), isTrue);
    });
  });

  group('places on the map', () {
    test('only the Arcade has a place; the rest stay in the list', () {
      expect(
        [
          for (final p in plazaPlaces)
            if (p.onMap) p.place,
        ],
        [PlazaPlace.arcade],
      );
      expect(
        [for (final p in unplacedPlazaPlaces) p.place],
        [PlazaPlace.rpgIdleRealm, PlazaPlace.plazaFoundations],
      );
    });
  });
}
