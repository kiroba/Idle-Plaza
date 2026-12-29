/// ============================================================================
/// PLAZA DATA — the app's one door to omni_plaza_model (pure Dart)
/// ============================================================================
/// Every Plaza fact this app shows (avenue names and order, the Arcade's
/// address, which ring spots are the Omniverse's own frontage) is read from
/// `package:omni_plaza_model`, the pure-Dart model in The-Omniverse
/// (packages/omni_plaza_model, pinned in pubspec.yaml to commit 9233254,
/// PR #154, the Nov 22 seed layout). Nothing here keeps its own avenue or storefront table: when
/// the model changes, the app follows on the next pin bump.
///
/// What stays app-side, on purpose:
/// * [omniMindReservedRings]: Kiro's Dec 26, 2026 ruling (Ring 0 and Ring 1
///   are reserved for OmniMind-operated / OmniMind-created shops, the
///   Omniverse's own). The model at 9233254 does not carry it yet, so the
///   app holds this one rule until the model does. Ring 0 has no address
///   in the model (rings start at 1; the centre is the seed), so Ring 0
///   is listed for the ruling's sake and matches no address.
/// * Display words ("Level 0 · Games Avenue · Ring 1"): formatting only.
///   Every part comes from the model's address and avenue table.
///
/// The model's `PlazaPoint` (plan coordinates) is a different thing from
/// this app's backdrop `PlazaPoint` in plaza_live.dart, so this file
/// imports the model with `show` and never re-exports it.
/// ============================================================================
library;

import 'package:omni_plaza_model/omni_plaza_model.dart'
    show
        Avenue,
        AvenueTable,
        Frontage,
        PlazaAddress,
        PlazaLayout,
        PortalRecord;

/// The 12 Plaza avenues, in the model's order (index 0 = Games Ave).
List<Avenue> get plazaAvenues => AvenueTable.s3.avenues;

/// Avenue names as the model gives them ("Games Ave", "Social Blvd", ...).
List<String> get plazaAvenueNames =>
    [for (final a in plazaAvenues) a.displayName];

/// The avenue's name with its street type spelled out ("Games Avenue",
/// "Social Boulevard", "Video Lane"), built from the model's suffix.
String avenueLongName(Avenue a) {
  final kind = a.kind;
  if (kind == null) return a.displayName;
  final tail = ' ${kind.suffix}';
  if (!a.displayName.endsWith(tail)) return a.displayName;
  final base = a.displayName.substring(0, a.displayName.length - tail.length);
  return '$base ${kind.longSuffix}';
}

/// "Level 0 · Games Avenue · Ring 1" for an address. Side is left out on
/// purpose: the model marks the Arcade's side (left) as provisional.
String plazaAddressLabel(PlazaAddress a) {
  final avenue = AvenueTable.s3.byIdOrLegacy(a.avenue);
  return 'Level ${a.level} · ${avenueLongName(avenue)} · Ring ${a.ring}';
}

/// The Arcade's frontage and address, straight from the model
/// (L0 / games / R1, fixed, never rotates).
Frontage get arcadeFrontage => Frontage.arcade;
PlazaAddress get arcadeAddress => Frontage.arcade.address;

/// "Level 0 · Games Avenue · Ring 1".
String get arcadeAddressLabel => plazaAddressLabel(arcadeAddress);

/// The model's portals that stand inside the Arcade, in the model's order
/// (Brawler, then 9x9).
List<PortalRecord> get arcadePortals => [
      for (final p in PortalRecord.s3)
        if (p.address == arcadeAddress) p,
    ];

/// Kiro, Dec 26, 2026: Ring 0 and Ring 1 are reserved for OmniMind-operated
/// and OmniMind-created shops (the Omniverse's own). App-side until the
/// model carries it; see the header.
const Set<int> omniMindReservedRings = {0, 1};

/// True when [a] is Omniverse-own (OmniMind) frontage, not a citizen or
/// creator plot.
bool isOmniMindFrontage(PlazaAddress a) =>
    omniMindReservedRings.contains(a.ring);

/// Every Ring 1 frontage address in the model's default layout
/// (L0, 12 avenues x 2 sides = 24 spots). All of it is OmniMind frontage;
/// the Arcade is the one built so far.
List<PlazaAddress> get omniMindFrontage => [
      for (final a in PlazaLayout.s3.allAddresses())
        if (isOmniMindFrontage(a)) a,
    ];
