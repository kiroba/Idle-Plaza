import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter/services.dart'
    show KeyDownEvent, KeyEvent, KeyUpEvent, LogicalKeyboardKey;

import 'src/plaza_topdown.dart';
import 'src/plaza_walk.dart';

/// ============================================================================
/// OMNIPLAZA TOP-DOWN (step zero; app home since Slice 1b; walkable since A)
/// ============================================================================
/// The already-sculpted Plaza, seen from above: Level 0 drawn from
/// omni_plaza_model (via lib/src/plaza_topdown.dart). Pan and zoom, plus
/// (Slice A) the local operator and their Halo; still no presence, no chat,
/// no node. The map is one CustomPaint inside an InteractiveViewer, painted
/// once and then only moved and scaled, so it stays light on Verde (32-bit,
/// MT6739). No image assets, no 3D.
///
/// Every device gets this same face (armeabi-v7a, arm64, Windows): one
/// painter, no per-platform branch.
///
/// Slice A adds the local operator and their Halo on top (game logic in
/// lib/src/plaza_walk.dart, pure Dart). The map layer is still painted once;
/// only a small figures layer repaints while the stage ticks. Control: an
/// on-screen thumb stick (bottom left), plus arrow keys / WASD on a PC. No
/// name labels, no network, no node, no other operators.
/// ============================================================================

/// False under `flutter test` (which sets FLUTTER_TEST), so widget tests
/// that pump the home don't run a never-settling stage ticker.
final bool plazaWalkLive = !Platform.environment.containsKey('FLUTTER_TEST');

/// Keys that walk the operator on a PC: arrows and WASD.
final Set<LogicalKeyboardKey> _walkKeys = {
  LogicalKeyboardKey.arrowUp,
  LogicalKeyboardKey.arrowDown,
  LogicalKeyboardKey.arrowLeft,
  LogicalKeyboardKey.arrowRight,
  LogicalKeyboardKey.keyW,
  LogicalKeyboardKey.keyA,
  LogicalKeyboardKey.keyS,
  LogicalKeyboardKey.keyD,
};

/// Side of the square canvas, in logical pixels, before zoom.
const double _canvasSide = 640;

// Palette (dark, like the rest of the app).
const Color _bg = Color(0xFF0F0F1A);
const Color _ground = Color(0xFF1B1E2E);
const Color _ringLine = Color(0x55B8C0E0);
const Color _reservedFill = Color(0x26FFC857);
const Color _reservedLine = Color(0xFFFFC857);
const Color _walkway = Color(0xFF34384F);
const Color _walkwayEdge = Color(0xFF4A5070);
const Color _seedFill = Color(0xFFECE6D6);
const Color _seedRim = Color(0xFFD4AF37);
const Color _deskFill = Color(0xFF6200EE);
const Color _arcade = Color(0xFFBB86FC);
const Color _portal = Color(0xFF03DAC6);
const Color _openLine = Color(0x77FFFFFF);
const Color _label = Color(0xFFE8E8F0);
const Color _muted = Color(0xFF9EA3B8);
const Color _operatorFill = Color(0xFFF4F1EA);
const Color _operatorEdge = Color(0xFF0F0F1A);
const Color _halo = Color(0xFF8FF5E4);
const Color _visitorLine = Color(0x806200EE);
const Color _deskDivider = Color(0xCCFFFFFF);
const Color _arrival = Color(0xFFFF8A65);

/// The map as its own screen (step zero's route; kept for tests and for a
/// host that wants the map full-screen). The app home embeds [PlazaMapView]
/// directly since Slice 1b.
class PlazaTopDownScreen extends StatelessWidget {
  final VoidCallback? onOpenArcade;
  const PlazaTopDownScreen({super.key, this.onOpenArcade});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(
        backgroundColor: const Color(0xFF16162A),
        title: const Text(
          'OmniPlaza · Level 0',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: SafeArea(child: PlazaMapView(onOpenArcade: onOpenArcade)),
    );
  }
}

/// Slice 1b: the OmniPlaza map as the app's home. Pan and zoom as in step
/// zero; a tap on the Arcade (its spot or its name) calls [onOpenArcade],
/// which opens the existing Arcade screen with its cabinets. Every other
/// spot is unbuilt and a tap there does nothing. [footer] sits under the
/// legend (the home puts the list of places not on the map yet there).
///
/// Slice A: the operator walks the map with the thumb stick and their Halo
/// lives beside them on its own. [animate] runs the stage ticker (default:
/// on, except under `flutter test`); [haloSeed] fixes the Halo's choices
/// (default: a fresh seed each launch).
class PlazaMapView extends StatefulWidget {
  final VoidCallback? onOpenArcade;
  final Widget? footer;
  final bool? animate;
  final int? haloSeed;
  const PlazaMapView({
    super.key,
    this.onOpenArcade,
    this.footer,
    this.animate,
    this.haloSeed,
  });

  @override
  State<PlazaMapView> createState() => _PlazaMapViewState();
}

class _PlazaMapViewState extends State<PlazaMapView>
    with SingleTickerProviderStateMixin {
  final PlazaTopDownPlan _plan = PlazaTopDownPlan();
  late final PlazaWalk _walk = PlazaWalk.start(
    _plan,
    haloSeed:
        widget.haloSeed ?? (DateTime.now().microsecondsSinceEpoch & 0x7fffffff),
  );
  final ValueNotifier<int> _frames = ValueNotifier<int>(0);
  Ticker? _ticker;
  Duration _last = Duration.zero;
  PlanPoint _stick = PlanPoint.zero;
  final Set<LogicalKeyboardKey> _keys = {};
  final FocusNode _focus = FocusNode(debugLabel: 'plaza-walk-keys');
  final TransformationController _view = TransformationController();
  late final TopDownFrame _frame = TopDownFrame(
    side: _canvasSide,
    halfExtent: _plan.viewHalfExtent,
  );
  Size? _fittedFor;

  /// How far, in screen pixels, a finger may miss the Arcade and still
  /// open it.
  static const double _fingerSlopPx = 24;

  @override
  void initState() {
    super.initState();
    if (widget.animate ?? plazaWalkLive) {
      _ticker = createTicker(_onTick)..start();
    }
  }

  @override
  void dispose() {
    _ticker?.dispose();
    _frames.dispose();
    _focus.dispose();
    _view.dispose();
    super.dispose();
  }

  void _onTick(Duration elapsed) {
    final dt = (elapsed - _last).inMicroseconds / 1e6;
    _last = elapsed;
    _walk.tick(dt, _stick.length > 0 ? _stick : _keyStick());
    _frames.value++;
  }

  PlanPoint _keyStick() {
    if (_keys.isEmpty) return PlanPoint.zero;
    bool any(LogicalKeyboardKey a, LogicalKeyboardKey b) =>
        _keys.contains(a) || _keys.contains(b);
    return stickFromKeys(
      up: any(LogicalKeyboardKey.arrowUp, LogicalKeyboardKey.keyW),
      down: any(LogicalKeyboardKey.arrowDown, LogicalKeyboardKey.keyS),
      left: any(LogicalKeyboardKey.arrowLeft, LogicalKeyboardKey.keyA),
      right: any(LogicalKeyboardKey.arrowRight, LogicalKeyboardKey.keyD),
    );
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (!_walkKeys.contains(e.logicalKey)) return KeyEventResult.ignored;
    if (e is KeyDownEvent) _keys.add(e.logicalKey);
    if (e is KeyUpEvent) _keys.remove(e.logicalKey);
    return KeyEventResult.handled;
  }

  /// Zoom in on the operator.
  void _findMe() {
    final size = _fittedFor;
    if (size == null) return;
    final p = _walk.operator.position;
    final c = _frame.toCanvas(p.x, p.y);
    const s = 2.5;
    final fit = (size.shortestSide / _canvasSide).clamp(0.05, 8.0) * s;
    final tx = size.width / 2 - c.px * fit;
    final ty = size.height / 2 - c.py * fit;
    _view.value = Matrix4(fit, 0, 0, 0, 0, fit, 0, 0, 0, 0, 1, 0, tx, ty, 0, 1);
  }

  /// Fit the whole Plaza in [viewport], centred.
  Matrix4 _fit(Size viewport) {
    final s = (viewport.shortestSide / _canvasSide).clamp(0.05, 8.0);
    final tx = (viewport.width - _canvasSide * s) / 2;
    final ty = (viewport.height - _canvasSide * s) / 2;
    return Matrix4(s, 0, 0, 0, 0, s, 0, 0, 0, 0, 1, 0, tx, ty, 0, 1);
  }

  void _reset() {
    final size = _fittedFor;
    if (size != null) _view.value = _fit(size);
  }

  void _onTapUp(TapUpDetails d) {
    final open = widget.onOpenArcade;
    if (open == null) return;
    final zoom = _view.value.getMaxScaleOnAxis();
    final slop = _fingerSlopPx / (zoom <= 0 ? 1 : zoom);
    final p = d.localPosition;
    if (_plan.arcadeHitAt(_frame, p.dx, p.dy, slopPx: slop)) open();
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _onKey,
      child: Column(
        children: [
          Expanded(
            child: Stack(
              children: [
                Positioned.fill(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final size = constraints.biggest;
                      if (_fittedFor == null) {
                        // First layout: nothing listens to the controller yet.
                        _fittedFor = size;
                        _view.value = _fit(size);
                      } else if (_fittedFor != size) {
                        // Rotation / resize: refit after this frame, not
                        // during layout.
                        _fittedFor = size;
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (mounted && _fittedFor == size) {
                            _view.value = _fit(size);
                          }
                        });
                      }
                      return InteractiveViewer(
                        transformationController: _view,
                        constrained: false,
                        minScale: 0.05,
                        maxScale: 8,
                        boundaryMargin: const EdgeInsets.all(_canvasSide / 2),
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTapUp: _onTapUp,
                          child: SizedBox(
                            width: _canvasSide,
                            height: _canvasSide,
                            child: Stack(
                              children: [
                                RepaintBoundary(
                                  child: CustomPaint(
                                    size: const Size(_canvasSide, _canvasSide),
                                    isComplex: true,
                                    painter: PlazaTopDownPainter(_plan),
                                  ),
                                ),
                                // Slice A: operator + Halo, the only layer
                                // that repaints while the stage ticks.
                                RepaintBoundary(
                                  child: CustomPaint(
                                    size: const Size(_canvasSide, _canvasSide),
                                    painter: PlazaFiguresPainter(
                                      walk: _walk,
                                      frame: _frame,
                                      zoom: () => _view.value.entry(0, 0),
                                      repaint: Listenable.merge([
                                        _frames,
                                        _view,
                                      ]),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
                Positioned(
                  top: 4,
                  right: 4,
                  child: Column(
                    children: [
                      IconButton(
                        tooltip: 'Fit the whole Plaza',
                        icon: const Icon(
                          Icons.center_focus_strong,
                          color: _muted,
                        ),
                        onPressed: _reset,
                      ),
                      IconButton(
                        tooltip: 'Find me',
                        icon: const Icon(Icons.my_location, color: _muted),
                        onPressed: _findMe,
                      ),
                    ],
                  ),
                ),
                Positioned(
                  left: 12,
                  bottom: 12,
                  child: PlazaThumbStick(onChanged: (v) => _stick = v),
                ),
              ],
            ),
          ),
          _Legend(plan: _plan, onOpenArcade: widget.onOpenArcade),
          if (widget.footer != null) widget.footer!,
        ],
      ),
    );
  }
}

/// Slice A's control: a small on-screen thumb stick. Drag the knob; the
/// further from the centre, the faster the operator walks. Reports a
/// plan-axis vector (+y north), length 0..1, and zero on release.
class PlazaThumbStick extends StatefulWidget {
  final ValueChanged<PlanPoint> onChanged;
  final double size;
  const PlazaThumbStick({super.key, required this.onChanged, this.size = 104});

  @override
  State<PlazaThumbStick> createState() => _PlazaThumbStickState();
}

class _PlazaThumbStickState extends State<PlazaThumbStick> {
  Offset _knob = Offset.zero;

  double get _radius => widget.size / 2 - 14;

  void _move(Offset local) {
    final c = Offset(widget.size / 2, widget.size / 2);
    var d = local - c;
    if (d.distance > _radius) d = d / d.distance * _radius;
    setState(() => _knob = d);
    widget.onChanged(stickFromDrag(d.dx, d.dy, _radius));
  }

  void _release() {
    setState(() => _knob = Offset.zero);
    widget.onChanged(PlanPoint.zero);
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Walk',
      child: GestureDetector(
        key: const Key('plaza-walk-stick'),
        behavior: HitTestBehavior.opaque,
        onPanStart: (d) => _move(d.localPosition),
        onPanUpdate: (d) => _move(d.localPosition),
        onPanEnd: (_) => _release(),
        onPanCancel: _release,
        child: SizedBox(
          width: widget.size,
          height: widget.size,
          child: CustomPaint(painter: _StickPainter(_knob)),
        ),
      ),
    );
  }
}

class _StickPainter extends CustomPainter {
  final Offset knob;
  _StickPainter(this.knob);

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    canvas.drawCircle(
      c,
      size.shortestSide / 2,
      Paint()..color = const Color(0x3310101C),
    );
    canvas.drawCircle(
      c,
      size.shortestSide / 2 - 1,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = const Color(0x669EA3B8),
    );
    canvas.drawCircle(c + knob, 18, Paint()..color = const Color(0xCCE8E8F0));
  }

  @override
  bool shouldRepaint(_StickPainter old) => old.knob != knob;
}

/// Slice A: paints the operator and their Halo, nothing else. No name
/// labels (names hidden, like real life). The Halo sits on the ground: a
/// soft ring at floor level, no lift, since no float animation is unlocked.
/// Figures keep a minimum on-screen size so they stay visible zoomed out.
class PlazaFiguresPainter extends CustomPainter {
  final PlazaWalk walk;
  final TopDownFrame frame;
  final double Function() zoom;

  PlazaFiguresPainter({
    required this.walk,
    required this.frame,
    required this.zoom,
    super.repaint,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final z = zoom();
    final k = z <= 0 ? 1.0 : z;
    Offset at(PlanPoint p) {
      final c = frame.toCanvas(p.x, p.y);
      return Offset(c.px, c.py);
    }

    // Halo: on the ground, a glowing ring.
    final h = walk.halo;
    final ho = at(h.position);
    final hr = math.max(h.tuning.bodyRadius * frame.scale, 3.5 / k);
    canvas.drawCircle(ho, hr * 1.9, Paint()..color = const Color(0x338FF5E4));
    canvas.drawCircle(
      ho,
      hr,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(hr * 0.35, 1.2 / k)
        ..color = _halo,
    );

    // Operator: a body with a facing tick.
    final op = walk.operator;
    final o = at(op.position);
    final r = math.max(op.tuning.bodyRadius * frame.scale, 5.5 / k);
    canvas.drawCircle(o, r, Paint()..color = _operatorFill);
    canvas.drawCircle(
      o,
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(r * 0.18, 1 / k)
        ..color = _operatorEdge,
    );
    final f = op.facing;
    canvas.drawLine(
      o,
      o + Offset(f.x, -f.y) * (r * 1.55),
      Paint()
        ..strokeWidth = math.max(r * 0.3, 1.2 / k)
        ..strokeCap = StrokeCap.round
        ..color = _operatorFill,
    );
  }

  @override
  bool shouldRepaint(PlazaFiguresPainter old) =>
      !identical(old.walk, walk) || !identical(old.frame, frame);
}

class _Legend extends StatelessWidget {
  final PlazaTopDownPlan plan;
  final VoidCallback? onOpenArcade;
  const _Legend({required this.plan, this.onOpenArcade});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      color: const Color(0xFF16162A),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            spacing: 14,
            runSpacing: 4,
            children: [
              _Key(
                color: _arcade,
                filled: true,
                text: 'Arcade · ${plan.arcadeLabel}',
              ),
              const _Key(
                color: _reservedLine,
                filled: false,
                text: 'OmniMind shops (Ring 0 + Ring 1)',
              ),
              const _Key(color: _openLine, filled: false, text: 'Open spots'),
              const _Key(
                color: _deskFill,
                filled: true,
                text: 'Desk: Info · User Stats · Connections',
              ),
              const _Key(color: _arrival, filled: true, text: 'Arrival'),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: Text(
                  onOpenArcade == null
                      ? 'Stick to walk. Pinch to zoom, drag to pan.'
                      : 'Stick to walk. Tap the Arcade to go in. '
                            'Pinch to zoom, drag to pan.',
                  style: const TextStyle(color: _muted, fontSize: 11),
                ),
              ),
              if (onOpenArcade != null)
                TextButton.icon(
                  onPressed: onOpenArcade,
                  icon: const Icon(Icons.sports_esports, size: 16),
                  label: const Text('Enter the Arcade'),
                  style: TextButton.styleFrom(
                    foregroundColor: _arcade,
                    visualDensity: VisualDensity.compact,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Key extends StatelessWidget {
  final Color color;
  final bool filled;
  final String text;
  const _Key({required this.color, required this.filled, required this.text});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: filled ? color : null,
            border: Border.all(color: color, width: 1.5),
          ),
        ),
        const SizedBox(width: 6),
        // Flexible: on a narrow phone (Verde) the long Arcade key wraps
        // instead of overflowing.
        Flexible(
          child: Text(
            text,
            style: const TextStyle(color: _label, fontSize: 11),
          ),
        ),
      ],
    );
  }
}

/// Paints the plan once. Plan units: +x east, +y north, seed at the centre.
class PlazaTopDownPainter extends CustomPainter {
  final PlazaTopDownPlan plan;
  PlazaTopDownPainter(this.plan);

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.shortestSide / (2 * plan.viewHalfExtent);
    final cx = size.width / 2, cy = size.height / 2;
    Offset at(double x, double y) => Offset(cx + x * scale, cy - y * scale);
    final centre = at(0, 0);

    // Ground: the Plaza floor out to the outer ring.
    canvas.drawCircle(
      centre,
      plan.outerRadius * scale,
      Paint()..color = _ground,
    );

    // Ring bands. Reserved (OmniMind) bands get a gold wash.
    for (final z in plan.rings) {
      final c = z.circle!;
      if (plan.isReservedRing(z)) {
        final band = Path()
          ..fillType = PathFillType.evenOdd
          ..addOval(Rect.fromCircle(center: centre, radius: c.radius * scale))
          ..addOval(
            Rect.fromCircle(center: centre, radius: c.innerRadius * scale),
          );
        canvas.drawPath(band, Paint()..color = _reservedFill);
      }
      canvas.drawCircle(
        centre,
        c.radius * scale,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = plan.isReservedRing(z) ? _reservedLine : _ringLine,
      );
    }

    // Avenue walkways.
    final walk = Paint()..color = _walkway;
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = _walkwayEdge;
    for (final z in plan.avenues) {
      final pts = z.polygon!.points;
      final first = at(pts[0].x, pts[0].y);
      final path = Path()..moveTo(first.dx, first.dy);
      for (final p in pts.skip(1)) {
        final o = at(p.x, p.y);
        path.lineTo(o.dx, o.dy);
      }
      path.close();
      canvas.drawPath(path, walk);
      canvas.drawPath(path, edge);
    }

    // Seed (keep-clear disc with gold rim) and the service desk.
    final seed = plan.seed.circle!;
    canvas.drawCircle(centre, seed.radius * scale, Paint()..color = _seedFill);
    canvas.drawCircle(
      centre,
      seed.radius * scale,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = _seedRim,
    );
    // Visitor zone (Nov 22): the walkable ring between the desk and the
    // plaza circle. A soft inner line marks where the desk's counter is.
    final vz = plan.visitorZone.circle!;
    canvas.drawCircle(
      centre,
      (vz.innerRadius + 0.6) * scale,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = _visitorLine,
    );
    final deskR = plan.desk.circle!.radius;
    canvas.drawCircle(centre, deskR * scale, Paint()..color = _deskFill);
    // The desk's 3 thirds (Info, User Stats, Connections), from the model.
    final divider = Paint()
      ..strokeWidth = 1.2
      ..color = _deskDivider;
    for (final sec in plan.deskSectors) {
      final t = sec.startDeg * math.pi / 180;
      canvas.drawLine(
        centre,
        at(deskR * math.sin(t), deskR * math.cos(t)),
        divider,
      );
      final f = sec.facingDeg * math.pi / 180;
      _text(
        canvas,
        deskRoleShort(sec.role.label),
        at(deskR * 0.55 * math.sin(f), deskR * 0.55 * math.cos(f)),
        8,
        Colors.white,
        bold: true,
      );
    }

    // Arrival (Nov 22): on the rim, facing the desk. A small arrow.
    final arr = plan.arrival;
    final ap = at(arr.position.x, arr.position.y);
    final ft = arr.facingDeg * math.pi / 180;
    final fwd = Offset(math.sin(ft), -math.cos(ft));
    final side = Offset(-fwd.dy, fwd.dx);
    final tip = ap + fwd * 7;
    final arrow = Path()
      ..moveTo(tip.dx, tip.dy)
      ..lineTo((ap - fwd * 5 + side * 6).dx, (ap - fwd * 5 + side * 6).dy)
      ..lineTo((ap - fwd * 5 - side * 6).dx, (ap - fwd * 5 - side * 6).dy)
      ..close();
    canvas.drawPath(arrow, Paint()..color = _arrival);

    // Storefront spots.
    for (final z in plan.storefronts) {
      final c = z.circle!;
      final o = at(c.center.x, c.center.y);
      final r = c.radius * scale;
      switch (plan.spotOf(z)) {
        case TopDownSpot.arcade:
          // The one place you can tap: a soft halo marks it.
          canvas.drawCircle(
            o,
            r * 1.8,
            Paint()..color = const Color(0x33BB86FC),
          );
          canvas.drawCircle(o, r, Paint()..color = _arcade);
        case TopDownSpot.omniMindReserved:
          canvas.drawCircle(o, r, Paint()..color = _reservedFill);
          canvas.drawCircle(
            o,
            r,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.2
              ..color = _reservedLine,
          );
        case TopDownSpot.open:
          canvas.drawCircle(
            o,
            r,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 0.8
              ..color = _openLine,
          );
      }
    }

    // Arcade portals (cabinets) inside the Arcade spot.
    for (final z in plan.portals) {
      final c = z.circle!;
      canvas.drawCircle(
        at(c.center.x, c.center.y),
        c.radius * scale,
        Paint()..color = _portal,
      );
    }

    // Arcade name, beside its spot, away from the walkway.
    final a = plan.arcadeSpot.circle!;
    final ao = at(a.center.x, a.center.y);
    _text(
      canvas,
      'Arcade',
      ao.translate(-(a.radius * scale + arcadeLabelGapPx), 0),
      11,
      _arcade,
      bold: true,
    );

    // Avenue names along their walkways.
    for (final l in plan.avenueLabels) {
      _text(
        canvas,
        l.name,
        at(l.x, l.y),
        11,
        _label,
        angle: topDownLabelAngle(l.bearingDeg),
        bold: true,
      );
    }

    // Ring numbers, on the bisector between the first two avenues.
    final bis = plan.geometry.heading(0);
    final bis2 = plan.geometry.heading(1);
    final bx = (bis.x + bis2.x) / 2, by = (bis.y + bis2.y) / 2;
    final bl = math.sqrt(bx * bx + by * by);
    final ux = bl == 0 ? 0.0 : bx / bl;
    final uy = bl == 0 ? 1.0 : by / bl;
    for (final z in plan.rings) {
      final ring = z.ring!;
      final rho = plan.geometry.ringMidRadius(ring);
      _text(
        canvas,
        'Ring $ring',
        at(ux * rho, uy * rho),
        9,
        plan.isReservedRing(z) ? _reservedLine : _muted,
      );
    }

    // North marker.
    _text(
      canvas,
      'N',
      at(0, plan.viewHalfExtent - 1.2),
      11,
      _muted,
      bold: true,
    );
  }

  void _text(
    Canvas canvas,
    String s,
    Offset centre,
    double size,
    Color color, {
    double angle = 0,
    bool bold = false,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: s,
        style: TextStyle(
          color: color,
          fontSize: size,
          fontWeight: bold ? FontWeight.w600 : FontWeight.w400,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    canvas.save();
    canvas.translate(centre.dx, centre.dy);
    if (angle != 0) canvas.rotate(angle);
    tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
    canvas.restore();
    tp.dispose();
  }

  @override
  bool shouldRepaint(PlazaTopDownPainter oldDelegate) =>
      !identical(oldDelegate.plan, plan);
}
