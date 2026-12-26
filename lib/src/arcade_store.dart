/// ============================================================================
/// THE ARCADE — the Plaza's first storefront (pure Dart — no Flutter imports)
/// ============================================================================
/// Slice 1 of the Arcade storefront: the store's placement on the Plaza's
/// layered avenues and its cabinets, in the order they stand on the floor.
///
/// The Arcade is the FIRST store in the Plaza. Its address comes from
/// omni_plaza_model (via plaza_data.dart): Level 0, Games Avenue, Ring 1,
/// OmniMind frontage. It is drawn in the Storefront A shell (see the foundations catalog — the pond sits
/// in front of Storefront A, so the Arcade faces the pond). Cabinet 01 is
/// the Brawler — nearly complete, actually here, the playtest build.
/// Cabinet 02 is 9x9 — design-stage, honestly marked as such. Behind
/// them, Janken is coming soon and Spades (cabinet 04) is playable right
/// here: it opens the in-app table (lib/spades_table_screen.dart).
///
/// The Brawler's game itself still runs from its own app build — this
/// slice is the storefront home for it, not a launcher. Launch wiring is
/// a later slice. Nothing here invents a game: the Brawler roster is the
/// 12 zodiac fighters with their elemental specials plus Ophiuchus, the
/// 13th-sign boss, unplayable by design; the 9x9 facts are the ruled
/// design (13 per side, seven shells, four heart rooms, holdout escape).
///
/// Plaza data (avenue, ring, level, which cabinets are model portals) is
/// read from the model, never kept here. What stays here is the store's
/// own content: cabinet names, taglines, honest status and details, and
/// the two cabinets (Janken, Spades) the model has no portal for yet.
/// ============================================================================
library;

import 'package:omni_plaza_model/omni_plaza_model.dart'
    show PlazaAddress, PortalRecord;

import 'plaza_data.dart';

/// Where a cabinet stands: on the floor and playable, still being designed,
/// or a future cabinet.
enum ArcadeCabinetStatus { playable, inDesign, comingSoon }

extension ArcadeCabinetStatusLabel on ArcadeCabinetStatus {
  String get label => switch (this) {
        ArcadeCabinetStatus.playable => 'PLAYABLE',
        ArcadeCabinetStatus.inDesign => 'IN DESIGN',
        ArcadeCabinetStatus.comingSoon => 'COMING SOON',
      };
}

/// One cabinet on the Arcade floor.
class ArcadeCabinet {
  /// Short id, e.g. 'brawler'. Also the detail-sheet key.
  final String id;

  final String name;

  final String tagline;

  final ArcadeCabinetStatus status;

  /// Honest one-liners for the detail sheet — what the game is and where
  /// it really stands. No launch promises: a playable cabinet's game runs
  /// from its own app build until launch wiring lands.
  final List<String> details;

  /// The omni_plaza_model portal this cabinet is (`PortalRecord.id`), or
  /// null when the model has no portal for it yet (Janken, Spades).
  final String? portalId;

  const ArcadeCabinet({
    required this.id,
    required this.name,
    required this.tagline,
    required this.status,
    required this.details,
    this.portalId,
  });

  /// The model's portal record for this cabinet, or null.
  PortalRecord? get portal {
    final pid = portalId;
    if (pid == null) return null;
    for (final p in arcadePortals) {
      if (p.id == pid) return p;
    }
    return null;
  }
}

/// A Brawler fighter's element — the four classical elements, three signs
/// each, in zodiac order.
enum BrawlerElement { fire, earth, air, water }

extension BrawlerElementLabel on BrawlerElement {
  String get label => switch (this) {
        BrawlerElement.fire => 'Fire',
        BrawlerElement.earth => 'Earth',
        BrawlerElement.air => 'Air',
        BrawlerElement.water => 'Water',
      };
}

/// One of the Brawler's 12 zodiac fighters.
class BrawlerFighter {
  final String sign;
  final BrawlerElement element;

  const BrawlerFighter({required this.sign, required this.element});
}

/// The Brawler roster, in zodiac order: 12 fighters, three per element.
const List<BrawlerFighter> brawlerFighters = [
  BrawlerFighter(sign: 'Aries', element: BrawlerElement.fire),
  BrawlerFighter(sign: 'Taurus', element: BrawlerElement.earth),
  BrawlerFighter(sign: 'Gemini', element: BrawlerElement.air),
  BrawlerFighter(sign: 'Cancer', element: BrawlerElement.water),
  BrawlerFighter(sign: 'Leo', element: BrawlerElement.fire),
  BrawlerFighter(sign: 'Virgo', element: BrawlerElement.earth),
  BrawlerFighter(sign: 'Libra', element: BrawlerElement.air),
  BrawlerFighter(sign: 'Scorpio', element: BrawlerElement.water),
  BrawlerFighter(sign: 'Sagittarius', element: BrawlerElement.fire),
  BrawlerFighter(sign: 'Capricorn', element: BrawlerElement.earth),
  BrawlerFighter(sign: 'Aquarius', element: BrawlerElement.air),
  BrawlerFighter(sign: 'Pisces', element: BrawlerElement.water),
];

/// The Brawler's boss: the 13th sign, in the code, unplayable by design.
/// Beating all 12 fighters plus Ophiuchus unlocks the secret character.
const String brawlerBossSign = 'Ophiuchus';

/// 9x9, the design-stage game — the ruled numbers, nothing more.
class NineByNineDesign {
  /// Master structure: 13 rooms per side (title only — "9x9" is the name).
  static const int structurePerSide = 13;

  /// Concentric difficulty shells, heart included.
  static const int shellCount = 7;

  /// The centre holds four rooms; one has the exit.
  static const int heartRoomCount = 4;

  /// Escaping is a holdout: stay in the correct room until the exit opens.
  static const String escapeRule = 'Holdout';

  static const String genre = 'Psychological ecopunk horror';

  static const List<String> modes = [
    'Solo',
    'Duos',
    'Trios',
    '4-team survival',
  ];

  /// A run's six beats, in order.
  static const List<String> runFlowBeats = [
    'Waking',
    'Descent',
    'Learning',
    'Deep',
    'Heart',
    'Leaving',
  ];
}

/// The Arcade storefront itself.
class ArcadeStorefront {
  final String name;

  /// Where it stands, from omni_plaza_model (L0 / games / R1).
  final PlazaAddress address;

  /// The art shell it is drawn in (foundations catalog). Art, not Plaza
  /// data.
  final String shell;

  final List<ArcadeCabinet> cabinets;

  const ArcadeStorefront({
    required this.name,
    required this.address,
    required this.shell,
    required this.cabinets,
  });

  /// "Level 0 · Games Avenue · Ring 1 · Storefront A", built from the
  /// model's address.
  String get placement => '${plazaAddressLabel(address)} · $shell';

  /// Ring 0/1 frontage is the Omniverse's own (OmniMind) shops.
  bool get isOmniMindShop => isOmniMindFrontage(address);

  /// Cabinet 01 — first on the floor.
  ArcadeCabinet get firstCabinet => cabinets.first;
}

/// The Arcade: the Plaza's first store, at the model's Arcade address
/// (Level 0, Games Avenue, Ring 1), in the Storefront A shell. Brawler
/// first (it is nearly complete and actually here), 9x9 second
/// (design-stage), Janken and Spades behind them.
final ArcadeStorefront arcadeStorefront = ArcadeStorefront(
  name: 'The Arcade',
  address: arcadeAddress,
  shell: 'Storefront A',
  cabinets: const [
    ArcadeCabinet(
      id: 'brawler',
      name: 'OmniBrawler',
      tagline: '2D zodiac fighter — PvP in the Halo Plaza arena',
      status: ArcadeCabinetStatus.playable,
      portalId: 'plaza_brawler',
      details: [
        '12 zodiac fighters, each with an elemental special',
        'Online PvP versus, with dual-signed match results',
        'Boss: Ophiuchus, the 13th sign — unplayable by design',
        'The game runs from the Brawler app build — tap Play to open it',
      ],
    ),
    ArcadeCabinet(
      id: 'nine-by-nine',
      name: '9x9',
      tagline: 'Psychological ecopunk horror — the living maze',
      status: ArcadeCabinetStatus.inDesign,
      portalId: 'nine_by_nine',
      details: [
        'A living, grown maze: 13 rooms per side, seven shells, four heart rooms',
        'Escape is a holdout — stay in the correct room until the exit opens',
        'Solo, duos, trios and 4-team survival; first- or third-person, your call',
        'Herders above, hunters below, terrain that eats — and the grafts you steal from bosses',
      ],
    ),
    ArcadeCabinet(
      id: 'janken',
      name: 'Janken Markov AI',
      tagline: 'Adaptive RPSLS AI',
      status: ArcadeCabinetStatus.comingSoon,
      details: [
        'Rock-paper-scissors-lizard-Spock against an AI that learns your tells',
      ],
    ),
    ArcadeCabinet(
      id: 'spades',
      name: 'Spades Lounge',
      tagline: 'Partnership Spades vs bots — plays right here',
      status: ArcadeCabinetStatus.playable,
      details: [
        'You and a bot partner against two bot opponents',
        'Bid Nil to 13, spades break, bags count — first team to 500 wins',
        'Plays right here in the Plaza, no other app needed',
        'Your game in progress is saved on this phone',
      ],
    ),
  ],
);
