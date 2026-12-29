// Step zero: the top-down Plaza plan is the model's own zones, Level 0,
// with Ring 0/1 marked OmniMind and the Arcade at L0 / Games / Ring 1.
// Pure Dart: runs under `flutter test` and under `dart test`.
import 'package:flutter_test/flutter_test.dart';
import 'package:idle_plaza/src/plaza_topdown.dart';
import 'package:omni_plaza_model/omni_plaza_model.dart' as model;

void main() {
  final plan = PlazaTopDownPlan();

  group('top-down plan comes from omni_plaza_model', () {
    test('zones are the model\'s Level 0 zones, same ids, same order', () {
      final fromModel = [
        for (final z in model.PlazaGeometry.p0.zones(
          model.PlazaLayout.p0Frame,
          portals: model.PortalRecord.s3,
        ))
          if (z.level == 0) z.id,
      ];
      expect([for (final z in plan.zones) z.id], fromModel);
      expect(plan.zones.every((z) => z.level == 0), isTrue);
    });

    test('whole Level 0: seed, desk, 3 rings, 12 avenues, 72 spots', () {
      expect(plan.seed.id, 'L0/seed');
      expect(plan.desk.id, 'L0/desk');
      expect(plan.rings.map((z) => z.ring), [1, 2, 3]);
      expect(plan.avenues.length, 12);
      expect(plan.avenueCount, 12);
      expect(plan.storefronts.length, 12 * 3 * 2);
    });

    test('avenue labels carry the model\'s names, one per avenue', () {
      final names = [for (final l in plan.avenueLabels) l.name];
      expect(names.length, 12);
      expect(names.first, 'Games Avenue');
      expect(names, contains('Social Boulevard'));
      expect(names, contains('Style Lane'));
      // Games runs due north (bearing 0) in the P0 frame.
      final games = plan.avenueLabels.first;
      expect(games.bearingDeg, 0);
      expect(games.x.abs() < 1e-9, isTrue);
      expect(games.y > plan.geometry.ringOuterRadius(1), isTrue);
      expect(games.y < plan.outerRadius, isTrue);
    });

    test('the view frames every zone', () {
      for (final z in plan.zones) {
        final b = z.bounds;
        for (final v in [b.minX, b.minY, b.maxX, b.maxY]) {
          expect(v.abs() <= plan.viewHalfExtent, isTrue, reason: z.id);
        }
      }
    });
  });

  group('marks (no placement logic)', () {
    test('Arcade spot is L0 / Games / Ring 1 at the model\'s position', () {
      final a = plan.arcadeSpot;
      expect(a.address, model.Frontage.arcade.address);
      expect(a.address!.level, 0);
      expect(a.address!.avenue, model.AvenueTable.gamesId);
      expect(a.address!.ring, 1);
      expect(plan.spotOf(a), TopDownSpot.arcade);
      final p = model.PlazaGeometry.p0.positionOf(
        model.Frontage.arcade.address,
      );
      expect(a.center.x, closeTo(p.x, 1e-9));
      expect(a.center.y, closeTo(p.y, 1e-9));
      expect(plan.arcadeLabel, 'Level 0 · Games Avenue · Ring 1');
    });

    test('Arcade portals sit inside the Arcade spot', () {
      expect(plan.portals, isNotEmpty);
      for (final p in plan.portals) {
        expect(p.address, model.Frontage.arcade.address);
      }
    });

    test('every Ring 1 spot is OmniMind-reserved; outer rings are open', () {
      for (final z in plan.storefronts) {
        final kind = plan.spotOf(z);
        if (z.ring == 1) {
          expect(kind, isNot(TopDownSpot.open), reason: z.id);
        } else {
          expect(kind, TopDownSpot.open, reason: z.id);
        }
      }
      expect(plan.spotCounts[TopDownSpot.arcade], 1);
      expect(plan.spotCounts[TopDownSpot.omniMindReserved], 23);
      expect(plan.spotCounts[TopDownSpot.open], 48);
    });

    test('Ring 0 and Ring 1 are the reserved rings; Ring 0 has no zone', () {
      expect(plan.reservedRings, {0, 1});
      expect(plan.ring0HasZone, isFalse);
      expect(plan.isReservedRing(plan.rings.first), isTrue);
      expect(plan.isReservedRing(plan.rings.last), isFalse);
    });

    test('the model\'s Plaza laws hold on the layout this view draws', () {
      expect(
        model.PlazaGeometry.p0.lawViolations(model.PlazaLayout.p0Frame),
        isEmpty,
      );
    });
  });

  group('label angle', () {
    test('never upside down', () {
      for (var b = 0.0; b < 360; b += 30) {
        final a = topDownLabelAngle(b);
        expect(
          a >= -3.1416 / 2 - 1e-9 && a <= 3.1416 / 2 + 1e-9,
          isTrue,
          reason: '$b',
        );
      }
    });
  });

  group('Nov 22 seed layout (model 9233254)', () {
    final plan = PlazaTopDownPlan();

    test('plaza circle is 2x the desk; visitor zone fills the gap', () {
      final desk = plan.desk.circle!.radius;
      expect(plan.seed.circle!.radius, closeTo(2 * desk, 1e-9));
      final vz = plan.visitorZone.circle!;
      expect(vz.innerRadius, desk);
      expect(vz.radius, plan.seed.circle!.radius);
    });

    test('desk has 3 thirds in role order', () {
      expect(plan.deskThirds.length, 3);
      expect(plan.deskSectors.map((s) => s.role.label).toList(), [
        'Info',
        'User Stats',
        'Connections',
      ]);
      expect(
        plan.deskSectors.map((s) => deskRoleShort(s.role.label)).toList(),
        ['Info', 'Stats', 'Conn.'],
      );
    });

    test('arrival is on the rim, facing the desk', () {
      final a = plan.arrival;
      expect(
        a.position.distanceFromSeed,
        closeTo(plan.seed.circle!.radius, 1e-9),
      );
      expect(model.PlazaGeometry.p0.lawViolations(plan.layout), isEmpty);
    });

    test('Level 0 frontage never rotates', () {
      expect(model.Frontage.arcade.rotates, isFalse);
      final l0 = model.Frontage(
        address: model.PlazaAddress.parse('L0/market/R1/right'),
        kind: model.FrontageKind.shop,
        variants: ['a', 'b'],
      );
      expect(l0.rotates, isFalse);
    });
  });
}
