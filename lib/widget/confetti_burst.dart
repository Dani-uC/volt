import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// One-shot confetti burst that flies out of [origin] and falls under
/// gravity. Purely decorative: it ignores touches and fills its parent.
class ConfettiBurst extends StatefulWidget {
  const ConfettiBurst({
    super.key,
    this.origin = Alignment.center,
    this.delay = Duration.zero,
    this.duration = const Duration(milliseconds: 2400),
    this.count = 70,
    this.reach = 280,
    this.gravity = 340,
    this.seed = 7,
    this.colors = const [
      Color(0xFF35D6B0),
      Color(0xFFFFC857),
      Color(0xFFFF6B8A),
      Color(0xFF7FA8FF),
      Color(0xFFFFFFFF),
    ],
  });

  final Alignment origin;
  final Duration delay;
  final Duration duration;
  final int count;

  /// How far (px) the fastest pieces travel before gravity takes over.
  final double reach;
  final double gravity;
  final int seed;
  final List<Color> colors;

  @override
  State<ConfettiBurst> createState() => _ConfettiBurstState();
}

class _ConfettiBurstState extends State<ConfettiBurst>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctl = AnimationController(
    vsync: this,
    duration: widget.duration,
  );

  @override
  void initState() {
    super.initState();
    if (widget.delay == Duration.zero) {
      _ctl.forward();
    } else {
      Future<void>.delayed(widget.delay, () {
        if (mounted) _ctl.forward();
      });
    }
  }

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: _ctl,
        builder: (_, __) => CustomPaint(
          size: Size.infinite,
          painter: _ConfettiPainter(
            t: _ctl.value,
            origin: widget.origin,
            count: widget.count,
            reach: widget.reach,
            gravity: widget.gravity,
            seed: widget.seed,
            colors: widget.colors,
          ),
        ),
      ),
    );
  }
}

class _ConfettiPainter extends CustomPainter {
  _ConfettiPainter({
    required this.t,
    required this.origin,
    required this.count,
    required this.reach,
    required this.gravity,
    required this.seed,
    required this.colors,
  });

  final double t;
  final Alignment origin;
  final int count;
  final double reach;
  final double gravity;
  final int seed;
  final List<Color> colors;

  @override
  void paint(Canvas canvas, Size size) {
    if (t <= 0 || t >= 1) return;
    final rnd = math.Random(seed);
    final c = origin.alongSize(size);
    final fly = Curves.easeOutCubic.transform(t);
    final fade = t < 0.7 ? 1.0 : (1 - (t - 0.7) / 0.3);
    final paint = Paint();
    for (var i = 0; i < count; i++) {
      final angle = rnd.nextDouble() * math.pi * 2;
      final dist = reach * (0.35 + rnd.nextDouble() * 0.65);
      final spin = (rnd.nextDouble() - 0.5) * 18;
      final w = 5 + rnd.nextDouble() * 6;
      final color = colors[rnd.nextInt(colors.length)];
      final pos = c +
          Offset(
            math.cos(angle) * dist * fly,
            math.sin(angle) * dist * fly + gravity * t * t,
          );
      paint.color = color.withOpacity(fade.clamp(0.0, 1.0));
      canvas.save();
      canvas.translate(pos.dx, pos.dy);
      canvas.rotate(spin * t);
      // Flip like paper: squash the height with a per-piece phase.
      final flip = math.cos(t * 9 + i).abs();
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset.zero,
            width: w,
            height: (w * 0.55) * (0.25 + flip * 0.75),
          ),
          const Radius.circular(1.5),
        ),
        paint,
      );
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_ConfettiPainter old) => old.t != t;
}
