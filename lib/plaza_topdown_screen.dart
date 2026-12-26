import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'src/plaza_topdown.dart';

/// ============================================================================
/// OMNIPLAZA TOP-DOWN (step zero; app home since Slice 1b)
/// ============================================================================
/// The already-sculpted Plaza, seen from above: Level 0 drawn from
/// omni_plaza_model (via lib/src/plaza_topdown.dart), nothing else. Pan and
/// zoom only: no operator, no Halo, no presence, no movement, no chat, no
/// node. One CustomPaint inside an InteractiveViewer, painted once and then
/// only moved and scaled, so it stays light on Verde (32-bit, MT6739). No
/// image assets, no 3D, no timers.
///
/// Every device gets this same face (armeabi-v7a, arm64, Windows): one
/// painter, no per-platform branch.
/// ============================================================================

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
class PlazaMapView extends StatefulWidget {
  final VoidCallback? onOpenArcade;
  final Widget? footer;
  const PlazaMapView({super.key, this.onOpenArcade, this.footer});

  @override
  State<PlazaMapView> createState() => _PlazaMapViewState();
}

class _PlazaMapViewState extends State<PlazaMapView> {
  final PlazaTopDownPlan _plan = PlazaTopDownPlan();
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
  void dispose() {
    _view.dispose();
    super.dispose();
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
    return Column(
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
                        child: RepaintBoundary(
                          child: CustomPaint(
                            size: const Size(_canvasSide, _canvasSide),
                            isComplex: true,
                            painter: PlazaTopDownPainter(_plan),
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
                child: IconButton(
                  tooltip: 'Fit the whole Plaza',
                  icon: const Icon(Icons.center_focus_strong, color: _muted),
                  onPressed: _reset,
                ),
              ),
            ],
          ),
        ),
        _Legend(plan: _plan, onOpenArcade: widget.onOpenArcade),
        if (widget.footer != null) widget.footer!,
      ],
    );
  }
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
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: Text(
                  onOpenArcade == null
                      ? 'Pinch to zoom, drag to pan. Layout is provisional.'
                      : 'Tap the Arcade to go in. Pinch to zoom, drag to pan.',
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
    canvas.drawCircle(
      centre,
      plan.desk.circle!.radius * scale,
      Paint()..color = _deskFill,
    );
    _text(canvas, 'Seed · Desk', centre, 10, Colors.white, bold: true);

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
