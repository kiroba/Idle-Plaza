/// ============================================================================
/// PLAZA TOP-DOWN PLAN — step zero's data (pure Dart, no Flutter)
/// ============================================================================
/// What the top-down Plaza view draws, read straight from
/// `package:omni_plaza_model` (pinned in pubspec.yaml): the model's own
/// zones (seed, desk, ring bands, avenue walkways, storefront spots, portal
/// spots) from `PlazaGeometry.p0.zones(...)`, for Level 0. Nothing here
/// re-describes the Plaza: no avenue table, no coordinates, no shop list of
/// its own. When the model's pin moves, this view follows.
///
/// Which layout: `PlazaLayout.p0Frame` (3 rings), the one the P0 top-down
/// frame draws, so the whole Plaza shows, not just Ring 1. Level 0 only:
/// every level has the same x/y (the model stacks levels on z), so a
/// top-down view of Level 0 is the plan. The model marks both the layout
/// and every geometry constant PROVISIONAL; so is this view.
///
/// Marks, and only marks (no placement logic):
/// * Ring 0 and Ring 1 are reserved for OmniMind-operated / OmniMind-created
///   shops (Kiro, Dec 26, 2026), via [isOmniMindFrontage] in plaza_data.dart.
///   The model has no Ring 0 zone (rings start at 1; inside Ring 1 is the
///   seed), so Ring 0 is reported in [ring0HasZone] and drawn as nothing.
/// * The Arcade is the one OmniMind shop built so far: L0 / Games / Ring 1,
///   from `Frontage.arcade`, with its portals inside it.
/// * Nov 22 seed layout (model 9233254, RULED): the plaza circle is 2x the
///   desk, the visitor zone is the ring between them (walkable, 360
///   degrees), the desk is split in 3 thirds (Info, User Stats,
///   Connections), and you arrive on the rim facing the desk. Which way
///   the thirds point and which rim point you land on are PROVISIONAL in
///   the model.
/// * Every other spot is drawn as an unbuilt spot. Who builds what where in
///   Ring 0/1 is OmniMind's code, later; this file never decides it.
/// ============================================================================
library;

import 'dart:math' as math;

import 'package:omni_plaza_model/omni_plaza_model.dart'
    show
        AvenueTable,
        CircleShape,
        DeskSector,
        Frontage,
        PlazaAddress,
        PlazaArrival,
        PlazaGeometry,
        PlazaLayout,
        PlazaZone,
        PolygonShape,
        PortalRecord,
        ZoneKind;

import 'plaza_data.dart'
    show avenueLongName, isOmniMindFrontage, omniMindReservedRings;

/// What a storefront spot is, for colouring it.
enum TopDownSpot {
  /// The Arcade: L0 / Games / Ring 1, built.
  arcade,

  /// Ring 0/1 frontage, reserved for OmniMind shops, not built yet.
  omniMindReserved,

  /// Any other ring's spot, not built yet.
  open,
}

/// One avenue's name and where its label sits, in plan units.
class TopDownAvenueLabel {
  final String avenueId;
  final String name;

  /// Bearing, degrees clockwise from north.
  final double bearingDeg;

  /// Label centre on the walkway's centre line.
  final double x, y;

  const TopDownAvenueLabel({
    required this.avenueId,
    required this.name,
    required this.bearingDeg,
    required this.x,
    required this.y,
  });
}

/// The whole top-down plan for one level.
class PlazaTopDownPlan {
  final PlazaGeometry geometry;
  final PlazaLayout layout;
  final int level;

  /// The model's zones on [level], in the model's order.
  final List<PlazaZone> zones;

  PlazaTopDownPlan._(this.geometry, this.layout, this.level, this.zones);

  /// The model's zones for [layout] on [level]. Defaults: the P0 geometry,
  /// the P0-frame layout (3 rings), Level 0. All PROVISIONAL in the model.
  factory PlazaTopDownPlan({
    PlazaGeometry geometry = PlazaGeometry.p0,
    PlazaLayout? layout,
    int level = 0,
  }) {
    final l = layout ?? PlazaLayout.p0Frame;
    if (level < 0 || level >= l.levelCount) {
      throw ArgumentError.value(level, 'level', 'outside the layout');
    }
    final all = geometry.zones(l, portals: PortalRecord.s3);
    return PlazaTopDownPlan._(
      geometry,
      l,
      level,
      List.unmodifiable([
        for (final z in all)
          if (z.level == level) z,
      ]),
    );
  }

  Iterable<PlazaZone> _of(ZoneKind k) => zones.where((z) => z.kind == k);

  PlazaZone get seed => _of(ZoneKind.seed).single;
  PlazaZone get desk => _of(ZoneKind.desk).single;
  List<PlazaZone> get rings => _of(ZoneKind.ring).toList();
  List<PlazaZone> get avenues => _of(ZoneKind.avenue).toList();
  List<PlazaZone> get storefronts => _of(ZoneKind.storefront).toList();
  List<PlazaZone> get portals => _of(ZoneKind.portal).toList();

  /// The visitor zone: desk circle to plaza circle, all 360 degrees.
  PlazaZone get visitorZone => _of(ZoneKind.visitorZone).single;

  /// The desk's 3 thirds, in role order (Info, User Stats, Connections).
  List<PlazaZone> get deskThirds => _of(ZoneKind.deskSector).toList();

  /// The model's 3 desk NPC sectors (role, bearings), same order.
  List<DeskSector> get deskSectors => geometry.deskSectors;

  /// Where a visitor lands: on the plaza rim, facing the desk.
  PlazaArrival get arrival => geometry.arrival;

  /// Radius of the outermost ring (plan units).
  double get outerRadius => geometry.ringOuterRadius(layout.ringCount);

  /// Half the side of the square the view should frame: the outer ring plus
  /// a margin for avenue labels.
  double get viewHalfExtent => outerRadius + geometry.ringSpacing * 0.5;

  /// Ring 0 is reserved too, but the model has no Ring 0 zone to mark.
  bool get ring0HasZone => rings.any((z) => z.ring == 0);

  /// The rings the ruling reserves for OmniMind shops.
  Set<int> get reservedRings => omniMindReservedRings;

  /// The Arcade's address, from the model.
  PlazaAddress get arcadeAddress => Frontage.arcade.address;

  /// True when ring band [z] is OmniMind-reserved.
  bool isReservedRing(PlazaZone z) =>
      z.kind == ZoneKind.ring && omniMindReservedRings.contains(z.ring);

  /// What a storefront spot is.
  TopDownSpot spotOf(PlazaZone z) {
    final a = z.address;
    if (z.kind != ZoneKind.storefront || a == null) {
      throw ArgumentError.value(z.id, 'zone', 'not a storefront spot');
    }
    if (a == arcadeAddress) return TopDownSpot.arcade;
    if (isOmniMindFrontage(a)) return TopDownSpot.omniMindReserved;
    return TopDownSpot.open;
  }

  /// The Arcade's storefront zone.
  PlazaZone get arcadeSpot =>
      storefronts.singleWhere((z) => z.address == arcadeAddress);

  /// The avenue's long name ("Games Avenue"), from the model's table.
  String avenueName(String id) =>
      avenueLongName(layout.avenues.byIdOrLegacy(id));

  /// One label per avenue, placed on the walkway between Ring 1's outer
  /// edge and the outer ring, where no storefront label sits.
  List<TopDownAvenueLabel> get avenueLabels {
    final r1 = geometry.ringOuterRadius(1);
    final rho = layout.ringCount > 1 ? (r1 + outerRadius) / 2 : r1;
    final out = <TopDownAvenueLabel>[];
    for (final z in avenues) {
      final av = layout.avenues.byIdOrLegacy(z.avenue!);
      final h = geometry.heading(av.index);
      out.add(
        TopDownAvenueLabel(
          avenueId: av.id,
          name: avenueLongName(av),
          bearingDeg: geometry.bearingDeg(av.index),
          x: rho * h.x,
          y: rho * h.y,
        ),
      );
    }
    return out;
  }

  /// "Level 0 · Games Avenue · Ring 1".
  String get arcadeLabel =>
      'Level ${arcadeAddress.level} · ${avenueName(arcadeAddress.avenue)}'
      ' · Ring ${arcadeAddress.ring}';

  /// The level's count of each spot kind, for the legend.
  Map<TopDownSpot, int> get spotCounts {
    final m = {for (final k in TopDownSpot.values) k: 0};
    for (final z in storefronts) {
      m[spotOf(z)] = m[spotOf(z)]! + 1;
    }
    return m;
  }

  /// Avenue count, from the model.
  int get avenueCount => AvenueTable.avenueCount;
}

/// Rotation (radians, screen space, y down) for text running outward along
/// a walkway at [bearingDeg], turned so it never reads upside down.
double topDownLabelAngle(double bearingDeg) {
  var deg = bearingDeg - 90; // outward direction on screen
  while (deg > 180) {
    deg -= 360;
  }
  while (deg <= -180) {
    deg += 360;
  }
  if (deg > 90) deg -= 180;
  if (deg < -90) deg += 180;
  return deg * math.pi / 180;
}

/// The short word the map prints in a desk third (the third is small):
/// Info, Stats, Conn. The legend and the model keep the full role names.
String deskRoleShort(String label) => switch (label) {
  'User Stats' => 'Stats',
  'Connections' => 'Conn.',
  _ => label,
};

/// Shape helpers the painter uses, kept here so they are tested in pure Dart.
extension TopDownShape on PlazaZone {
  CircleShape? get circle => shape is CircleShape ? shape as CircleShape : null;
  PolygonShape? get polygon =>
      shape is PolygonShape ? shape as PolygonShape : null;
}

/// ============================================================================
/// Slice 1b: the map is home, and the Arcade is the first place you can tap.
/// ============================================================================

/// Gap, in canvas pixels, between the Arcade spot's edge and the centre of
/// its "Arcade" name on the map. The painter draws the name here and the
/// tap test counts a tap on the name as a tap on the Arcade.
const double arcadeLabelGapPx = 22;

/// Half the width, in canvas pixels, of the tappable box around the
/// "Arcade" name.
const double arcadeLabelHalfWidthPx = 24;

/// The square canvas the plan is painted on, and the mapping between its
/// pixels (y down, origin top-left) and plan units (+x east, +y north,
/// seed at the centre). Pure Dart so the tap test is checked without
/// Flutter.
class TopDownFrame {
  /// Side of the square canvas, in canvas pixels.
  final double side;

  /// Half the plan extent the canvas frames ([PlazaTopDownPlan.viewHalfExtent]).
  final double halfExtent;

  const TopDownFrame({required this.side, required this.halfExtent});

  /// Canvas pixels per plan unit.
  double get scale => side / (2 * halfExtent);

  /// Plan point for canvas pixel ([px], [py]).
  ({double x, double y}) toPlan(double px, double py) =>
      (x: (px - side / 2) / scale, y: (side / 2 - py) / scale);

  /// Canvas pixel for plan point ([x], [y]).
  ({double px, double py}) toCanvas(double x, double y) =>
      (px: side / 2 + x * scale, py: side / 2 - y * scale);
}

extension TopDownTap on PlazaTopDownPlan {
  /// True when a tap at canvas pixel ([px], [py]) lands on the Arcade: its
  /// spot (grown by [slopPx] so a finger can hit it at any zoom) or its
  /// name beside it. Only the Arcade opens today; every other spot is
  /// unbuilt and a tap there does nothing.
  bool arcadeHitAt(
    TopDownFrame frame,
    double px,
    double py, {
    double slopPx = 0,
  }) {
    final c = arcadeSpot.circle!;
    final o = frame.toCanvas(c.center.x, c.center.y);
    final r = c.radius * frame.scale + slopPx;
    final dx = px - o.px, dy = py - o.py;
    if (dx * dx + dy * dy <= r * r) return true;
    // The name sits to the west of the spot (see the painter).
    final lx = o.px - (c.radius * frame.scale + arcadeLabelGapPx);
    final halfH = 8 + slopPx / 2;
    return (px - lx).abs() <= arcadeLabelHalfWidthPx + slopPx / 2 &&
        (py - o.py).abs() <= halfH;
  }
}
