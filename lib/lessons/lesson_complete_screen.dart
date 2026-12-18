import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../badges/badge_earned_screen.dart';
import '../data/volt_repository.dart';
import '../theme/app_theme.dart';
import '../volt_badges.dart';
import '../community/share_progress.dart';
import 'package:voltsim/voltSim/sound_service.dart';
import 'package:voltsim/voltSim/voltsim_screen.dart';
import '../widget/confetti_burst.dart';
import 'package:voltsim/widgets/volt_mascot.dart';
import 'lesson_models.dart';
import 'lesson_ui.dart';

/// "Circuit closed." — shown after the last step of a lesson.
class LessonCompleteScreen extends StatefulWidget {
  const LessonCompleteScreen({
    super.key,
    required this.lesson,
    required this.correct,
    required this.total,
    required this.duration,
    required this.bestStreak,
    this.preview = false,
    this.reward,
    this.saveError,
    this.newBadges = const [],
  });

  /// Badges this lesson earned (shown on their own screen after the XP
  /// celebration).
  final List<VoltBadge> newBadges;

  /// What the server really awarded (null in preview / dev / old database).
  final LessonReward? reward;

  /// Set when saving progress failed.
  final String? saveError;

  final Lesson lesson;
  final int correct;
  final int total;
  final Duration duration;
  final int bestStreak;
  final bool preview;

  @override
  State<LessonCompleteScreen> createState() => _LessonCompleteScreenState();
}

class _LessonCompleteScreenState extends State<LessonCompleteScreen>
    with SingleTickerProviderStateMixin {
  late final Future<Profile?> _profile = VoltRepository.fetchOwnProfile();

  /// Drives the whole entrance: mascot pop, staggered cards, count-ups and
  /// the XP bar filling segment by segment.
  late final AnimationController _enter = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3200),
  );

  @override
  void initState() {
    super.initState();
    _enter.forward();
    Future<void>.delayed(const Duration(milliseconds: 500), () {
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      // Only celebrate with sound when the lesson really counted (not a
      // preview, a failed save, or a replay of a finished lesson).
      if (_celebrates) SoundService.instance.play(Sfx.complete);
    });
    if (widget.newBadges.isNotEmpty && !widget.preview) {
      // Let the XP celebration finish, then show the badge(s).
      Future<void>.delayed(const Duration(milliseconds: 3400), () {
        if (!mounted) return;
        if (ModalRoute.of(context)?.isCurrent != true) return;
        BadgeEarnedScreen.show(context, widget.newBadges);
      });
    }
  }

  @override
  void dispose() {
    _enter.dispose();
    super.dispose();
  }

  bool get _celebrates =>
      !widget.preview &&
      widget.saveError == null &&
      widget.reward?.alreadyCompleted != true;

  /// Eased 0..1 progress of the entrance between [a] and [b].
  double _seg(double a, double b, [Curve curve = Curves.easeOutCubic]) =>
      Interval(a, b, curve: curve).transform(_enter.value);

  /// Fades and slides [child] up while the entrance is between [a] and [b].
  Widget _reveal(double a, double b, Widget child, {double dy = 26}) {
    return AnimatedBuilder(
      animation: _enter,
      child: child,
      builder: (_, c) {
        final t = _seg(a, b);
        return Opacity(
          opacity: t,
          child: Transform.translate(offset: Offset(0, dy * (1 - t)), child: c),
        );
      },
    );
  }

  String get _time {
    final m = widget.duration.inMinutes;
    final s = widget.duration.inSeconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final circuit = widget.lesson.firstCircuit;
    final celebrate = _celebrates;
    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          color: LessonColors.screen,
          gradient: RadialGradient(
            center: Alignment(0, -0.56),
            radius: 0.9,
            colors: [Color(0x3335D6B0), Color(0x0035D6B0)],
          ),
        ),
        child: Stack(
          children: [
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 32, 20, 28),
                child: Column(
                  children: [
                    // Mascot springs in, then bobs gently.
                    AnimatedBuilder(
                      animation: _enter,
                      builder: (_, c) {
                        final pop = _seg(0.0, 0.22, Curves.elasticOut);
                        return Transform.scale(
                          scale: pop.clamp(0.0, 1.3),
                          child: c,
                        );
                      },
                      child: const VoltMascot(
                        size: 150,
                        emotion: VoltEmotion.excited,
                      ),
                    ),
                    const SizedBox(height: 14),
                    _reveal(
                      0.10,
                      0.26,
                      const Text(
                        'Circuit closed.',
                        style: TextStyle(
                          fontSize: 30,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    _reveal(
                      0.16,
                      0.32,
                      Text(
                        '${widget.lesson.title} is now part of your toolkit.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 16,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ),
                    const SizedBox(height: 22),
                    Row(
                      children: [
                        Expanded(
                          child: _reveal(
                            0.24,
                            0.40,
                            _statSlot(
                              _countText(
                                (n) =>
                                    '${(widget.correct * n).round()}/${widget.total}',
                                0.28,
                                0.52,
                              ),
                              'Accuracy',
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _reveal(
                            0.30,
                            0.46,
                            _statSlot(Text(_time, style: _statStyle), 'Time'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _reveal(
                            0.36,
                            0.52,
                            _statSlot(
                              _countText(
                                (n) => '${(widget.bestStreak * n).round()}',
                                0.40,
                                0.62,
                              ),
                              'Best streak',
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    _reveal(0.44, 0.60, _xpCard()),
                    if (widget.saveError != null) ...[
                      const SizedBox(height: 10),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: LessonColors.wrongBg,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Text(
                          widget.saveError!,
                          style: const TextStyle(
                            color: LessonColors.wrong,
                            fontSize: 12.5,
                            height: 1.4,
                          ),
                        ),
                      ),
                    ],
                    const Spacer(),
                    _reveal(
                      0.80,
                      0.96,
                      Column(
                        children: [
                          LessonButton(
                            label: widget.preview
                                ? 'BACK TO EDITOR'
                                : 'NEXT LESSON',
                            onPressed: () => Navigator.of(context).pop(),
                          ),
                          if (circuit != null) ...[
                            const SizedBox(height: 12),
                            LessonButton(
                              label: 'REPLAY IN VOLTSIM',
                              outlined: true,
                              height: 52,
                              onPressed: () {
                                Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) => VoltSimScreen(
                                      initialCircuit: circuit,
                                      lessonTitle: widget.lesson.title,
                                      autoRun: true,
                                    ),
                                  ),
                                );
                              },
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            // Share this lesson with the community. A small pill in the corner,
            // so it never competes with the main buttons for space.
            if (!widget.preview &&
                widget.saveError == null &&
                widget.lesson.id != null)
              Positioned(
                top: 0,
                right: 0,
                child: SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(0, 8, 14, 0),
                    child: _reveal(
                      0.55,
                      0.72,
                      Material(
                        color: LessonColors.card,
                        borderRadius: BorderRadius.circular(20),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(20),
                          onTap: () => shareProgress(
                            context,
                            kind: 'lesson',
                            refId: '${widget.lesson.id}',
                            title: widget.lesson.title,
                            lessonId: widget.lesson.id,
                          ),
                          child: const Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.ios_share_rounded,
                                  size: 16,
                                  color: AppColors.accent,
                                ),
                                SizedBox(width: 6),
                                Text(
                                  'Share',
                                  style: TextStyle(
                                    color: AppColors.accent,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            // Confetti pops out of the mascot when XP lands.
            if (celebrate)
              const Positioned.fill(
                child: ConfettiBurst(
                  origin: Alignment(0, -0.5),
                  delay: Duration(milliseconds: 250),
                  count: 80,
                  reach: 260,
                ),
              ),
            if (celebrate)
              const Positioned.fill(
                child: ConfettiBurst(
                  origin: Alignment(0, 0.1),
                  delay: Duration(milliseconds: 1700),
                  duration: Duration(milliseconds: 1800),
                  count: 40,
                  reach: 170,
                  seed: 21,
                ),
              ),
          ],
        ),
      ),
    );
  }

  static const _statStyle = TextStyle(
    fontSize: 22,
    fontWeight: FontWeight.w800,
    color: Colors.white,
  );

  /// Text whose value counts up from 0 while the entrance runs between
  /// [a] and [b]. [format] receives 0..1.
  Widget _countText(String Function(double n) format, double a, double b) {
    return AnimatedBuilder(
      animation: _enter,
      builder: (_, __) => Text(
        format(_seg(a, b, Curves.easeOut)),
        style: _statStyle,
      ),
    );
  }

  /// A full-width stat card around an already-built value widget. The text
  /// scales down instead of wrapping if a card is ever too narrow.
  Widget _statSlot(Widget value, String label) {
    return SizedBox(
      width: double.infinity,
      child: LessonCard(
        bordered: false,
        color: LessonColors.card,
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            FittedBox(fit: BoxFit.scaleDown, child: value),
            const SizedBox(height: 4),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                maxLines: 1,
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.textSecondary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Level row. The 12-segment bar is decorative: teal = progress so far,
  /// amber = XP just earned. Swap in the real level curve when it exists.
  Widget _xpCard() {
    return FutureBuilder<Profile?>(
      future: _profile,
      builder: (context, snap) {
        final p = snap.data;
        const segments = 12;
        final xpShown = widget.reward?.awarded ?? widget.lesson.xp;
        final earned = (xpShown / 50).ceil().clamp(1, 4);
        final base = p == null ? 0 : ((p.xp % 600) / 50).floor();
        final filled = base.clamp(0, segments - earned);
        return LessonCard(
          bordered: false,
          color: LessonColors.card,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    p == null ? 'Level' : 'Level ${widget.reward?.level ?? p.level}',
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  AnimatedBuilder(
                    animation: _enter,
                    builder: (_, __) {
                      final n = _seg(0.50, 0.85, Curves.easeOut);
                      // Little bump when the number lands.
                      final bump =
                          1 + 0.28 * math.sin(math.pi * _seg(0.85, 0.97));
                      final plain =
                          widget.preview ||
                          widget.saveError != null ||
                          widget.reward?.alreadyCompleted == true;
                      return Transform.scale(
                        scale: plain ? 1 : bump,
                        alignment: Alignment.centerRight,
                        child: Text(
                          widget.preview
                              ? 'preview'
                              : widget.saveError != null
                              ? 'not saved'
                              : widget.reward?.alreadyCompleted == true
                              ? 'already done · no XP'
                              : '+${(xpShown * n).round()} XP',
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: AppColors.amber,
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  for (var i = 0; i < segments; i++) ...[
                    Expanded(
                      child: AnimatedBuilder(
                        animation: _enter,
                        builder: (_, __) {
                          // Earned segments light up one after another.
                          final j = i - filled;
                          final isEarned = j >= 0 && j < earned;
                          final t = isEarned
                              ? _seg(
                                  0.52 + 0.08 * j,
                                  0.64 + 0.08 * j,
                                  Curves.easeOutBack,
                                )
                              : 1.0;
                          final color = i < filled
                              ? AppColors.accent
                              : isEarned
                              ? Color.lerp(
                                  LessonColors.raised,
                                  AppColors.amber,
                                  t.clamp(0.0, 1.0),
                                )!
                              : LessonColors.raised;
                          return Transform.scale(
                            scaleY: isEarned ? 0.7 + 0.3 * t : 1,
                            child: Container(
                              height: 12,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(4),
                                color: color,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    if (i != segments - 1) const SizedBox(width: 4),
                  ],
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}
