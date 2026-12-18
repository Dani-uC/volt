import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../lessons/lesson_ui.dart';
import '../theme/app_theme.dart';
import '../volt_badges.dart';
import 'package:voltsim/voltSim/sound_service.dart';
import '../widget/confetti_burst.dart';

Color _rarityColor(Rarity r) => switch (r) {
  Rarity.bronze => const Color(0xFFF0B27A),
  Rarity.silver => const Color(0xFFC3D2E3),
  Rarity.gold => const Color(0xFFFFC52E),
  Rarity.platinum => const Color(0xFF3DDCFF),
};

/// Full-screen celebration for newly earned badges. Several badges play one
/// after another; each gets its own pop, shockwave, light rays and confetti.
class BadgeEarnedScreen extends StatefulWidget {
  const BadgeEarnedScreen({super.key, required this.badges})
    : assert(badges.length > 0);

  final List<VoltBadge> badges;

  static Future<void> show(BuildContext context, List<VoltBadge> badges) {
    if (badges.isEmpty) return Future.value();
    return Navigator.of(context).push(
      PageRouteBuilder<void>(
        opaque: true,
        transitionDuration: const Duration(milliseconds: 450),
        reverseTransitionDuration: const Duration(milliseconds: 250),
        pageBuilder: (_, __, ___) => BadgeEarnedScreen(badges: badges),
        transitionsBuilder: (_, anim, __, child) =>
            FadeTransition(opacity: anim, child: child),
      ),
    );
  }

  @override
  State<BadgeEarnedScreen> createState() => _BadgeEarnedScreenState();
}

class _BadgeEarnedScreenState extends State<BadgeEarnedScreen>
    with TickerProviderStateMixin {
  late final AnimationController _intro = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2600),
  );
  late final AnimationController _loop = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 14),
  )..repeat();

  int _i = 0;

  VoltBadge get _badge => widget.badges[_i];

  @override
  void initState() {
    super.initState();
    _intro.forward();
    HapticFeedback.heavyImpact();
    SoundService.instance.play(Sfx.badge);
  }

  @override
  void dispose() {
    _intro.dispose();
    _loop.dispose();
    super.dispose();
  }

  void _next() {
    if (_i >= widget.badges.length - 1) {
      Navigator.of(context).pop();
      return;
    }
    setState(() => _i++);
    _intro.forward(from: 0);
    HapticFeedback.heavyImpact();
    SoundService.instance.play(Sfx.badge);
  }

  /// 0..1 progress of [_intro] between [a] and [b], eased.
  double _seg(double a, double b, [Curve curve = Curves.easeOutCubic]) =>
      Interval(a, b, curve: curve).transform(_intro.value);

  @override
  Widget build(BuildContext context) {
    final badge = _badge;
    final color = _rarityColor(badge.rarity);
    final last = _i == widget.badges.length - 1;

    return Scaffold(
      backgroundColor: LessonColors.screen,
      body: SafeArea(
        child: AnimatedBuilder(
          animation: Listenable.merge([_intro, _loop]),
          builder: (context, _) {
            final pop = _seg(0.04, 0.50, Curves.elasticOut);
            final ring = _seg(0.06, 0.55, Curves.easeOut);
            final rays = _seg(0.0, 0.35);
            final head = _seg(0.40, 0.62);
            final name = _seg(0.50, 0.74);
            final desc = _seg(0.64, 0.86);
            final cta = _seg(0.80, 1.0);

            return Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 28),
              child: Column(
                children: [
                  Opacity(
                    opacity: head,
                    child: Text(
                      widget.badges.length > 1
                          ? '${_i + 1} OF ${widget.badges.length}'
                          : '',
                      style: const TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 2,
                      ),
                    ),
                  ),
                  const Spacer(flex: 2),
                  Opacity(
                    opacity: head,
                    child: Transform.translate(
                      offset: Offset(0, 16 * (1 - head)),
                      child: Text(
                        'NEW BADGE',
                        style: TextStyle(
                          color: color,
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 4,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 28),
                  SizedBox(
                    width: 210,
                    height: 210,
                    child: Stack(
                      clipBehavior: Clip.none,
                      alignment: Alignment.center,
                      children: [
                        // Slowly turning light rays behind the badge.
                        Positioned(
                          left: -300,
                          top: -300,
                          width: 810,
                          height: 810,
                          child: IgnorePointer(
                            child: Opacity(
                              opacity: rays,
                              child: CustomPaint(
                                painter: _RaysPainter(
                                  color: color,
                                  turn: _loop.value * math.pi * 2,
                                ),
                              ),
                            ),
                          ),
                        ),
                        // Shockwave ring.
                        Positioned(
                          left: -300,
                          top: -300,
                          width: 810,
                          height: 810,
                          child: IgnorePointer(
                            child: CustomPaint(
                              painter: _RingPainter(color: color, t: ring),
                            ),
                          ),
                        ),
                        // The badge itself: springs in with an overshoot.
                        Transform.scale(
                          scale: pop.clamp(0.0, 1.4),
                          child: Transform.rotate(
                            angle: (1 - pop.clamp(0.0, 1.0)) * -0.5,
                            child: VoltBadgeView(badge: badge, size: 190),
                          ),
                        ),
                        // Confetti, restarted for every badge.
                        Positioned(
                          left: -300,
                          top: -300,
                          width: 810,
                          height: 810,
                          child: ConfettiBurst(
                            key: ValueKey('confetti-$_i'),
                            delay: const Duration(milliseconds: 220),
                            count: 90,
                            reach: 300,
                            seed: 11 + _i,
                            colors: [
                              color,
                              Colors.white,
                              AppColors.amber,
                              AppColors.accent,
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 34),
                  Opacity(
                    opacity: name,
                    child: Transform.translate(
                      offset: Offset(0, 22 * (1 - name)),
                      child: Text(
                        badge.name,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 28,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Opacity(
                    opacity: name,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: color.withOpacity(0.16),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: color.withOpacity(0.7)),
                      ),
                      child: Text(
                        badge.rarity.label.toUpperCase(),
                        style: TextStyle(
                          color: color,
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.5,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Opacity(
                    opacity: desc,
                    child: Transform.translate(
                      offset: Offset(0, 14 * (1 - desc)),
                      child: Text(
                        badge.description,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: AppColors.textSecondary,
                          fontSize: 15,
                          height: 1.4,
                        ),
                      ),
                    ),
                  ),
                  const Spacer(flex: 3),
                  Opacity(
                    opacity: cta,
                    child: Transform.translate(
                      offset: Offset(0, 20 * (1 - cta)),
                      child: LessonButton(
                        label: last ? 'AWESOME' : 'NEXT BADGE',
                        onPressed: cta < 0.6 ? null : _next,
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Soft wedges of light fanning out from the centre, fading with distance.
class _RaysPainter extends CustomPainter {
  _RaysPainter({required this.color, required this.turn});
  final Color color;
  final double turn;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2;
    final paint = Paint()
      ..shader = RadialGradient(
        colors: [color.withOpacity(0.38), color.withOpacity(0.0)],
      ).createShader(Rect.fromCircle(center: c, radius: r));
    const rays = 14;
    const half = math.pi / rays / 2.2;
    for (var i = 0; i < rays; i++) {
      final a = turn + i * (math.pi * 2 / rays);
      final path = Path()
        ..moveTo(c.dx, c.dy)
        ..lineTo(c.dx + math.cos(a - half) * r, c.dy + math.sin(a - half) * r)
        ..lineTo(c.dx + math.cos(a + half) * r, c.dy + math.sin(a + half) * r)
        ..close();
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(_RaysPainter old) =>
      old.turn != turn || old.color != color;
}

/// Expanding shockwave ring that thins out as it grows.
class _RingPainter extends CustomPainter {
  _RingPainter({required this.color, required this.t});
  final Color color;
  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    if (t <= 0 || t >= 1) return;
    final c = size.center(Offset.zero);
    canvas.drawCircle(
      c,
      40 + 300 * t,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1 + 9 * (1 - t)
        ..color = color.withOpacity(0.8 * (1 - t)),
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.t != t;
}
