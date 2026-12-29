// Slice A: the operator walks the top-down Plaza, and the Halo lives beside
// them on its own (follow, wander, approach, shy, rest), never glued, on the
// ground, nameless. Pure Dart: runs under `flutter test` and `dart test`.
import 'package:flutter_test/flutter_test.dart';
import 'package:idle_plaza/src/plaza_topdown.dart';
import 'package:idle_plaza/src/plaza_walk.dart';

void main() {
  final plan = PlazaTopDownPlan();

  group('walk area comes from the model', () {
    final area = WalkArea.of(plan);

    test('desk circle to outer ring (visitor zone is walkable)', () {
      expect(area.innerRadius, plan.desk.circle!.radius);
      expect(area.innerRadius, plan.visitorZone.circle!.innerRadius);
      expect(area.outerRadius, plan.outerRadius);
    });

    test('clamp keeps a body off the seed and on the floor', () {
      final inSeed = area.clamp(const PlanPoint(0.5, 0), bodyRadius: 0.4);
      expect(inSeed.length, closeTo(area.innerRadius + 0.4, 1e-9));
      final outside = area.clamp(const PlanPoint(0, 999), bodyRadius: 0.4);
      expect(outside.length, closeTo(area.outerRadius - 0.4, 1e-9));
      final centre = area.clamp(PlanPoint.zero, bodyRadius: 0.4);
      expect(area.contains(centre, bodyRadius: 0.4), isTrue);
      const fine = PlanPoint(10, 10);
      expect(area.clamp(fine).x, fine.x);
    });
  });

  group('start', () {
    test('operator arrives on the plaza rim facing the desk, Halo beside', () {
      final w = PlazaWalk.start(plan);
      final arr = plan.arrival;
      expect(w.operator.position.x, closeTo(arr.position.x, 1e-6));
      expect(w.operator.position.y, closeTo(arr.position.y, 1e-6));
      expect(
        w.operator.position.length,
        closeTo(plan.geometry.plazaCircleRadius, 1e-6),
      );
      // Facing points at the desk (the seed).
      final toDesk = (PlanPoint.zero - w.operator.position).unit;
      expect(w.operator.facing.x, closeTo(toDesk.x, 1e-9));
      expect(w.operator.facing.y, closeTo(toDesk.y, 1e-9));
      final d = w.halo.position.distanceTo(w.operator.position);
      expect(d, greaterThan(0.5));
      expect(d, lessThan(2.5));
      expect(w.halo.floating, isFalse); // ground unless float unlocked
    });
  });

  group('operator', () {
    test('a full stick push walks at top speed in that direction', () {
      final w = PlazaWalk.start(plan);
      final p0 = w.operator.position;
      // Walk east along Ring 1 for half a second.
      w.tick(0.5, const PlanPoint(1, 0));
      final moved = w.operator.position - p0;
      expect(moved.x, greaterThan(0));
      expect(moved.length, closeTo(w.operator.tuning.speed * 0.5, 0.2));
      expect(w.operator.facing.x, closeTo(1, 1e-9));
      expect(w.operator.moving, isTrue);
    });

    test('a resting thumb (dead zone) does not move', () {
      final w = PlazaWalk.start(plan);
      final p0 = w.operator.position;
      w.tick(1, const PlanPoint(0.05, 0.05));
      expect(w.operator.position.distanceTo(p0), 0);
      expect(w.operator.moving, isFalse);
    });

    test('walking into the seed or off the edge stops at the line', () {
      final w = PlazaWalk.start(plan);
      final toCentre = (PlanPoint.zero - w.operator.position).unit;
      for (var i = 0; i < 10; i++) {
        w.tick(1, toCentre);
      }
      expect(
        w.area.contains(
          w.operator.position,
          bodyRadius: w.operator.tuning.bodyRadius,
        ),
        isTrue,
      );
      for (var i = 0; i < 30; i++) {
        w.tick(1, toCentre * -1);
      }
      expect(
        w.operator.position.length,
        closeTo(w.area.outerRadius - w.operator.tuning.bodyRadius, 1e-6),
      );
    });

    test('a long pause is capped and cut into small steps', () {
      final w = PlazaWalk.start(plan);
      final p0 = w.operator.position;
      final toCentre = (PlanPoint.zero - p0).unit;
      w.tick(30, toCentre); // app came back after 30 s: counts as 1 s
      expect(
        w.operator.position.distanceTo(p0),
        lessThanOrEqualTo(w.operator.tuning.speed + 1e-9),
      );
      expect(
        w.operator.position.length,
        greaterThanOrEqualTo(w.area.innerRadius),
      );
      // Still on the same side of the seed it started on.
      final start = PlazaWalk.start(plan).operator.position;
      expect(
        w.operator.position.x * start.x + w.operator.position.y * start.y,
        greaterThan(0),
      );
    });
  });

  group('Halo lives on its own', () {
    /// Runs [seconds] of stage time at 60 fps, operator walking with
    /// [stick], and records the Halo's distances and moods.
    ({List<double> dists, Set<HaloMood> moods, PlazaWalk w}) run(
      double seconds,
      PlanPoint Function(double t) stick, {
      int seed = 7,
    }) {
      final w = PlazaWalk.start(plan, haloSeed: seed);
      final dists = <double>[];
      final moods = <HaloMood>{};
      const dt = 1 / 60;
      for (var t = 0.0; t < seconds; t += dt) {
        w.tick(dt, stick(t));
        dists.add(w.halo.position.distanceTo(w.operator.position));
        moods.add(w.halo.mood);
      }
      return (dists: dists, moods: moods, w: w);
    }

    test('chooses many moods by itself while the operator stands still', () {
      final r = run(120, (_) => PlanPoint.zero);
      expect(r.w.halo.decisions, greaterThan(15));
      expect(r.moods.length, greaterThanOrEqualTo(4));
    });

    test('never glued: sometimes near, sometimes off on its own', () {
      final r = run(120, (_) => PlanPoint.zero);
      final near = r.dists.where((d) => d < 2.0).length;
      final far = r.dists.where((d) => d > 2.5).length;
      expect(near, greaterThan(0));
      expect(far, greaterThan(0));
      // Not stuck at one distance from the operator (not tied to a side).
      final lo = r.dists.reduce((a, b) => a < b ? a : b);
      final hi = r.dists.reduce((a, b) => a > b ? a : b);
      expect(hi - lo, greaterThan(1.5));
    });

    test('keeps personal space most of the time', () {
      final r = run(120, (_) => PlanPoint.zero);
      final hug = r.dists.where((d) => d < 0.6).length;
      expect(hug / r.dists.length, lessThan(0.05));
    });

    test('comes along when the operator walks away (leash)', () {
      // Walk east for 6 s (well past the leash), then stand still.
      final r = run(40, (t) => t < 6 ? const PlanPoint(1, 0) : PlanPoint.zero);
      final tail = r.dists.sublist(r.dists.length - 600);
      final worst = tail.reduce((a, b) => a > b ? a : b);
      expect(worst, lessThan(r.w.halo.tuning.leash + 3));
    });

    test('stays on the floor, on the ground', () {
      final r = run(60, (t) => PlanPoint(t % 10 < 5 ? 1 : -1, 0.3));
      expect(
        r.w.area.contains(
          r.w.halo.position,
          bodyRadius: r.w.halo.tuning.bodyRadius,
        ),
        isTrue,
      );
      expect(r.w.halo.floating, isFalse);
    });

    test('same seed, same life (deterministic for tests)', () {
      final a = run(20, (_) => PlanPoint.zero, seed: 3).w.halo.position;
      final b = run(20, (_) => PlanPoint.zero, seed: 3).w.halo.position;
      expect(a.x, b.x);
      expect(a.y, b.y);
    });
  });

  group('controls', () {
    test('stick drag maps screen to plan axes and clips', () {
      final up = stickFromDrag(0, -40, 40);
      expect(up.y, closeTo(1, 1e-9));
      final far = stickFromDrag(400, 0, 40);
      expect(far.length, closeTo(1, 1e-9));
      expect(stickFromDrag(1, 1, 0).length, 0);
    });

    test('keys give unit vectors', () {
      expect(stickFromKeys(up: true, right: true).length, closeTo(1, 1e-9));
      expect(stickFromKeys().length, 0);
      expect(stickFromKeys(left: true).x, -1);
    });
  });
}
