// Proves the app's Plaza data comes from omni_plaza_model (The-Omniverse
// packages/omni_plaza_model, pinned in pubspec.yaml), not from a table of
// its own. Pure Dart: runs under `flutter test` and under `dart test`.
import 'package:flutter_test/flutter_test.dart';
import 'package:idle_plaza/src/arcade_store.dart';
import 'package:idle_plaza/src/plaza_data.dart';
import 'package:omni_plaza_model/omni_plaza_model.dart' as model;

void main() {
  group('Plaza data comes from omni_plaza_model', () {
    test('avenues are the model\'s table, same names, same order', () {
      expect(identical(plazaAvenues, model.AvenueTable.s3.avenues), isTrue);
      expect(plazaAvenueNames,
          [for (final a in model.AvenueTable.s3.avenues) a.displayName]);
      // The Nov 30, 2026 names, index order (Games Ave is avenue 0).
      expect(plazaAvenueNames, [
        'Games Ave',
        'Social Blvd',
        'Video Lane',
        'Market Ave',
        'Creator Lane',
        'Events Blvd',
        'Skills Lane',
        'Companions Lane',
        'Music Blvd',
        'Items Lane',
        'Worlds Lane',
        'Style Lane',
      ]);
      for (var i = 0; i < plazaAvenues.length; i++) {
        expect(plazaAvenues[i].index, i);
      }
    });

    test('long names spell out the model\'s street type', () {
      final byId = {for (final a in plazaAvenues) a.id: avenueLongName(a)};
      expect(byId['games'], 'Games Avenue');
      expect(byId['social'], 'Social Boulevard');
      expect(byId['video'], 'Video Lane');
    });

    test('the Arcade address is the model\'s: L0 / Games / R1', () {
      expect(arcadeAddress, model.Frontage.arcade.address);
      expect(arcadeAddress.level, 0);
      expect(arcadeAddress.avenue, model.AvenueTable.gamesId);
      expect(arcadeAddress.ring, 1);
      expect(arcadeFrontage.fixed, isTrue);
      expect(arcadeAddressLabel, 'Level 0 · Games Avenue · Ring 1');
    });

    test('the Arcade storefront stands at the model address', () {
      expect(arcadeStorefront.address, model.Frontage.arcade.address);
      expect(arcadeStorefront.placement, startsWith(arcadeAddressLabel));
    });

    test('Ring 0/1 frontage is OmniMind (Omniverse-own) frontage', () {
      expect(omniMindReservedRings, {0, 1});
      expect(isOmniMindFrontage(arcadeAddress), isTrue);
      expect(arcadeStorefront.isOmniMindShop, isTrue);
      // L0 x 12 avenues x 2 sides at Ring 1, all from the model's layout.
      expect(omniMindFrontage, hasLength(24));
      expect(omniMindFrontage, contains(arcadeAddress));
      expect(omniMindFrontage.every((a) => a.ring == 1 && a.level == 0),
          isTrue);
      final ring2 = model.PlazaAddress(
          level: 0, avenue: 'market', ring: 2, side: model.PlazaSide.left);
      expect(isOmniMindFrontage(ring2), isFalse);
    });

    test('cabinets that are model portals map to the model, in its order',
        () {
      expect([for (final p in arcadePortals) p.id],
          ['plaza_brawler', 'nine_by_nine']);
      final mapped = [
        for (final c in arcadeStorefront.cabinets)
          if (c.portalId != null) c,
      ];
      expect([for (final c in mapped) c.portal?.id],
          [for (final p in arcadePortals) p.id]);
      for (final c in mapped) {
        expect(c.portal, isNotNull, reason: c.id);
        expect(c.portal!.address, arcadeAddress, reason: c.id);
      }
      expect(arcadeStorefront.firstCabinet.portal?.id, 'plaza_brawler');
    });
  });
}
