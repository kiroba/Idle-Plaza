/// ============================================================================
/// PLAZA WALK — Slice A's game logic (pure Dart, no Flutter)
/// ============================================================================
/// The operator walks the top-down Plaza on Level 0, and the operator's Halo
/// lives beside them on its own. Everything here is local stage behaviour:
/// no network, no node, no OmniMind, no other operators, no identity, no
/// names. The Flutter view (lib/plaza_topdown_screen.dart) only feeds it a
/// thumb-stick vector and a frame time, and draws the two positions.
///
/// Units are the model's plan units (+x east, +y north, seed at the centre),
/// so the walk fits whatever `omni_plaza_model` says the Plaza is. The walk
/// area is the floor between the seed's keep-clear disc and the outer ring,
/// read from [PlazaTopDownPlan]; no coordinates are re-described here.
///
/// The Halo is NOT tied to the operator's side. Every few seconds it picks a
/// mood for itself (follow, wander, approach, shy away, rest) from a seeded
/// random source, weighted by how far it is from the operator, and walks
/// toward a goal of its own choosing. Two soft limits keep it a companion
/// rather than a stray: past [HaloTuning.leash] it chooses to come back, and
/// inside [HaloTuning.personalSpace] it steps off instead of stacking on the
/// operator. It stays on the ground ([Halo.floating] is false) unless a
/// float animation is unlocked; nothing unlocks one in this slice.
/// ============================================================================
library;

import 'dart:math' as math;

import 'plaza_topdown.dart' show PlazaTopDownPlan, TopDownShape;

/// A point or vector in plan units.
class PlanPoint {
  final double x, y;
  const PlanPoint(this.x, this.y);

  static const PlanPoint zero = PlanPoint(0, 0);

  double get length => math.sqrt(x * x + y * y);
  PlanPoint operator +(PlanPoint o) => PlanPoint(x + o.x, y + o.y);
  PlanPoint operator -(PlanPoint o) => PlanPoint(x - o.x, y - o.y);
  PlanPoint operator *(double k) => PlanPoint(x * k, y * k);
  double distanceTo(PlanPoint o) => (this - o).length;

  /// This vector scaled to length 1, or zero when it has no length.
  PlanPoint get unit {
    final l = length;
    return l == 0 ? zero : PlanPoint(x / l, y / l);
  }

  @override
  String toString() => '(${x.toStringAsFixed(2)}, ${y.toStringAsFixed(2)})';
}

/// Where a figure may stand: the floor between the desk and the Plaza's
/// outer edge. Since the Nov 22 seed layout the visitor zone (desk circle
/// to plaza circle) is walkable: visitors approach the desk from any side.
/// Only the desk itself is solid.
class WalkArea {
  /// Radius of the desk circle (nobody walks into the desk).
  final double innerRadius;

  /// Radius of the Plaza floor's edge.
  final double outerRadius;

  const WalkArea({required this.innerRadius, required this.outerRadius})
    : assert(innerRadius >= 0),
      assert(outerRadius > innerRadius);

  /// The walk area of [plan]: from the model's desk circle to its outer
  /// ring.
  factory WalkArea.of(PlazaTopDownPlan plan) => WalkArea(
    innerRadius: plan.desk.circle!.radius,
    outerRadius: plan.outerRadius,
  );

  /// [p] moved the least distance needed to keep a body of [bodyRadius]
  /// inside the area.
  PlanPoint clamp(PlanPoint p, {double bodyRadius = 0}) {
    final lo = innerRadius + bodyRadius;
    final hi = outerRadius - bodyRadius;
    final r = p.length;
    if (r == 0) return PlanPoint(0, lo); // dead centre: step out north
    if (r < lo) return p * (lo / r);
    if (r > hi) return p * (hi / r);
    return p;
  }

  bool contains(PlanPoint p, {double bodyRadius = 0}) {
    final r = p.length;
    return r >= innerRadius + bodyRadius - 1e-9 &&
        r <= outerRadius - bodyRadius + 1e-9;
  }
}

/// How the operator moves.
class OperatorTuning {
  /// Top walking speed, plan units per second (a full stick push).
  final double speed;

  /// Body radius, plan units (kept off the seed disc and the edge).
  final double bodyRadius;

  /// Stick pushes shorter than this are ignored (thumb rest).
  final double deadZone;

  const OperatorTuning({
    this.speed = 4.0,
    this.bodyRadius = 0.45,
    this.deadZone = 0.12,
  });
}

/// The local operator: a position and the way they face.
class PlazaOperator {
  PlanPoint position;

  /// Unit vector the operator faces (north to start).
  PlanPoint facing;

  final OperatorTuning tuning;

  PlazaOperator({
    required this.position,
    this.facing = const PlanPoint(0, 1),
    this.tuning = const OperatorTuning(),
  });

  /// True while the last step moved the operator.
  bool moving = false;

  /// Moves for [dt] seconds with thumb-stick [stick] (plan axes: +x east,
  /// +y north; length 0..1, longer is clipped), kept inside [area].
  void step(double dt, PlanPoint stick, WalkArea area) {
    var s = stick;
    final len = s.length;
    if (len > 1) s = s * (1 / len);
    if (len < tuning.deadZone || dt <= 0) {
      moving = false;
      return;
    }
    facing = s.unit;
    final before = position;
    position = area.clamp(
      position + s * (tuning.speed * dt),
      bodyRadius: tuning.bodyRadius,
    );
    moving = position.distanceTo(before) > 1e-6;
  }
}

/// What the Halo has chosen to do right now.
enum HaloMood {
  /// Walks to a spot beside the operator (either side, its choice).
  follow,

  /// Strolls to a spot of its own somewhere around the operator.
  wander,

  /// Comes up close.
  approach,

  /// Backs off to keep some distance.
  shy,

  /// Stays where it is for a while.
  rest,
}

/// The Halo's temperament. All distances in plan units, times in seconds.
class HaloTuning {
  final double walkSpeed;
  final double wanderSpeed;
  final double bodyRadius;

  /// Inside this distance the Halo steps away rather than stacking on the
  /// operator ("never glued").
  final double personalSpace;

  /// Beside: how far from the operator a follow goal sits.
  final double besideDistance;

  /// Past this distance the Halo chooses to come back (follow).
  final double leash;

  /// How far around the operator a wander goal may be.
  final double wanderRadius;

  /// How far a shy Halo backs off to.
  final double shyDistance;

  /// Shortest and longest time before the Halo reconsiders its mood.
  final double minThink, maxThink;

  const HaloTuning({
    this.walkSpeed = 4.4,
    this.wanderSpeed = 1.6,
    this.bodyRadius = 0.3,
    this.personalSpace = 0.9,
    this.besideDistance = 1.3,
    this.leash = 7.0,
    this.wanderRadius = 5.0,
    this.shyDistance = 3.0,
    this.minThink = 1.8,
    this.maxThink = 5.5,
  });
}

/// The operator's Halo: autonomous, on the ground, nameless.
class Halo {
  PlanPoint position;
  HaloMood mood;
  final HaloTuning tuning;
  final math.Random _rng;

  /// Where the Halo is heading (its own choice).
  PlanPoint goal;

  /// Seconds until the Halo reconsiders.
  double _think;

  /// Which side of the operator a follow goal sits on (+1 right, -1 left).
  double _side;

  /// Floating needs an unlocked animation; nothing unlocks one in Slice A.
  final bool floatUnlocked;

  Halo({
    required this.position,
    this.tuning = const HaloTuning(),
    this.floatUnlocked = false,
    int seed = 7,
  }) : _rng = math.Random(seed),
       mood = HaloMood.rest,
       goal = position,
       _think = 0,
       _side = 1;

  /// On the ground unless a float animation is unlocked.
  bool get floating => floatUnlocked;

  /// How many times the Halo has picked a mood (for tests and tuning).
  int decisions = 0;

  double _between(double a, double b) => a + _rng.nextDouble() * (b - a);

  /// Picks a mood for itself, weighted by distance to the operator.
  HaloMood _chooseMood(double dist) {
    if (dist > tuning.leash) return HaloMood.follow;
    // Weights: far -> more follow/approach; near -> more wander/shy/rest.
    final near = dist < tuning.besideDistance * 1.5;
    final w = <HaloMood, double>{
      HaloMood.follow: near ? 1.0 : 3.0,
      HaloMood.wander: near ? 3.0 : 2.0,
      HaloMood.approach: near ? 0.5 : 1.5,
      HaloMood.shy: near ? 2.0 : 0.6,
      HaloMood.rest: near ? 1.5 : 1.0,
    };
    final total = w.values.fold<double>(0, (a, b) => a + b);
    var roll = _rng.nextDouble() * total;
    for (final e in w.entries) {
      roll -= e.value;
      if (roll <= 0) return e.key;
    }
    return HaloMood.wander;
  }

  PlanPoint _goalFor(HaloMood m, PlazaOperator op, WalkArea area) {
    final away = (position - op.position).unit;
    final awayDir = away.length == 0 ? const PlanPoint(1, 0) : away;
    PlanPoint g;
    switch (m) {
      case HaloMood.follow:
        // Beside the operator, on a side the Halo picks, a little behind.
        final f = op.facing;
        final right = PlanPoint(f.y, -f.x);
        g =
            op.position +
            right * (tuning.besideDistance * _side) +
            f * (-0.4 * tuning.besideDistance);
      case HaloMood.wander:
        final a = _between(0, 2 * math.pi);
        final r = _between(tuning.besideDistance, tuning.wanderRadius);
        g = op.position + PlanPoint(math.cos(a), math.sin(a)) * r;
      case HaloMood.approach:
        g = op.position + awayDir * tuning.personalSpace;
      case HaloMood.shy:
        final a = _between(-0.6, 0.6);
        final d = PlanPoint(
          awayDir.x * math.cos(a) - awayDir.y * math.sin(a),
          awayDir.x * math.sin(a) + awayDir.y * math.cos(a),
        );
        g = op.position + d * tuning.shyDistance;
      case HaloMood.rest:
        g = position;
    }
    return area.clamp(g, bodyRadius: tuning.bodyRadius);
  }

  void _decide(PlazaOperator op, WalkArea area) {
    final dist = position.distanceTo(op.position);
    mood = _chooseMood(dist);
    if (_rng.nextDouble() < 0.3) _side = -_side;
    goal = _goalFor(mood, op, area);
    _think = _between(tuning.minThink, tuning.maxThink);
    decisions++;
  }

  /// Lives for [dt] seconds beside [op], inside [area].
  void step(double dt, PlazaOperator op, WalkArea area) {
    if (dt <= 0) return;
    _think -= dt;
    final dist = position.distanceTo(op.position);
    if (_think <= 0 || (dist > tuning.leash && mood != HaloMood.follow)) {
      _decide(op, area);
    }
    // A follow goal tracks the operator as they walk.
    if (mood == HaloMood.follow) goal = _goalFor(HaloMood.follow, op, area);

    var target = goal;
    // Never glued: inside personal space, step off instead of closer.
    if (dist < tuning.personalSpace) {
      final away = (position - op.position).unit;
      final dir = away.length == 0 ? PlanPoint(_side, 0) : away;
      target = op.position + dir * (tuning.personalSpace * 1.4);
    }
    final speed = switch (mood) {
      HaloMood.wander || HaloMood.rest => tuning.wanderSpeed,
      _ => tuning.walkSpeed,
    };
    final to = target - position;
    final d = to.length;
    final stepLen = math.min(d, speed * dt);
    if (d > 1e-6) position = position + to.unit * stepLen;
    position = area.clamp(position, bodyRadius: tuning.bodyRadius);
  }
}

/// The whole local stage: the plan's walk area, the operator, their Halo.
class PlazaWalk {
  final WalkArea area;
  final PlazaOperator operator;
  final Halo halo;

  PlazaWalk._(this.area, this.operator, this.halo);

  /// The operator arrives where the model says (Nov 22, RULED): on the
  /// plaza circle's rim, facing the desk. The Halo starts beside them.
  factory PlazaWalk.start(PlazaTopDownPlan plan, {int haloSeed = 7}) {
    final area = WalkArea.of(plan);
    final arr = plan.arrival;
    final t = arr.facingDeg * math.pi / 180;
    final facing = PlanPoint(math.sin(t), math.cos(t)).unit;
    final start = area.clamp(
      PlanPoint(arr.position.x, arr.position.y),
      bodyRadius: 0.5,
    );
    final op = PlazaOperator(position: start, facing: facing);
    final right = PlanPoint(facing.y, -facing.x);
    final halo = Halo(
      position: area.clamp(start + right * 1.3, bodyRadius: 0.3),
      seed: haloSeed,
    );
    return PlazaWalk._(area, op, halo);
  }

  /// Longest frame step taken in one go; a long pause (app in background)
  /// is cut into pieces so nothing jumps through the seed.
  static const double maxStep = 0.05;

  /// Advances the stage by [dt] seconds with thumb-stick [stick].
  void tick(double dt, PlanPoint stick) {
    var left = dt.clamp(0.0, 1.0);
    while (left > 1e-9) {
      final s = math.min(left, maxStep);
      operator.step(s, stick, area);
      halo.step(s, operator, area);
      left -= s;
    }
  }
}

/// Converts a thumb-stick drag on screen (pixels, y down) of [dx], [dy]
/// within a stick of radius [radiusPx] into a plan-axis stick vector
/// (+y north), clipped to length 1.
PlanPoint stickFromDrag(double dx, double dy, double radiusPx) {
  if (radiusPx <= 0) return PlanPoint.zero;
  var v = PlanPoint(dx / radiusPx, -dy / radiusPx);
  final l = v.length;
  if (l > 1) v = v * (1 / l);
  return v;
}

/// Stick vector for held keys (arrows or WASD on a PC).
PlanPoint stickFromKeys({
  bool up = false,
  bool down = false,
  bool left = false,
  bool right = false,
}) {
  final x = (right ? 1.0 : 0.0) - (left ? 1.0 : 0.0);
  final y = (up ? 1.0 : 0.0) - (down ? 1.0 : 0.0);
  return PlanPoint(x, y).unit;
}
