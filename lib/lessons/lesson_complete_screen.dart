import 'package:material_ui/material_ui.dart';

import '../data/volt_repository.dart';
import '../theme/app_theme.dart';
import '../voltSim/voltsim_screen.dart';
import '../widget/volt_mascot.dart';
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
  });

  final Lesson lesson;
  final int correct;
  final int total;
  final Duration duration;
  final int bestStreak;
  final bool preview;

  @override
  State<LessonCompleteScreen> createState() => _LessonCompleteScreenState();
}

class _LessonCompleteScreenState extends State<LessonCompleteScreen> {
  late final Future<Profile?> _profile = VoltRepository.fetchOwnProfile();

  String get _time {
    final m = widget.duration.inMinutes;
    final s = widget.duration.inSeconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final circuit = widget.lesson.firstCircuit;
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
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 32, 20, 28),
            child: Column(
              children: [
                const VoltMascot(size: 150, emotion: VoltEmotion.excited),
                const SizedBox(height: 14),
                const Text(
                  'Circuit closed.',
                  style: TextStyle(
                    fontSize: 30,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '${widget.lesson.title} is now part of your toolkit.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 16,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 22),
                Row(
                  children: [
                    _stat('${widget.correct}/${widget.total}', 'Accuracy'),
                    const SizedBox(width: 10),
                    _stat(_time, 'Time'),
                    const SizedBox(width: 10),
                    _stat('${widget.bestStreak}', 'Best streak'),
                  ],
                ),
                const SizedBox(height: 12),
                _xpCard(),
                const Spacer(),
                LessonButton(
                  label: widget.preview ? 'BACK TO EDITOR' : 'NEXT LESSON',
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
        ),
      ),
    );
  }

  Widget _stat(String value, String label) {
    return Expanded(
      child: LessonCard(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Column(
          children: [
            Text(
              value,
              style: const TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w800,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              style: const TextStyle(
                fontSize: 12,
                color: AppColors.textSecondary,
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
        final earned = (widget.lesson.xp / 50).ceil().clamp(1, 4);
        final base = p == null ? 0 : ((p.xp % 600) / 50).floor();
        final filled = base.clamp(0, segments - earned);
        return LessonCard(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    p == null ? 'Level' : 'Level ${p.level}',
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  Text(
                    widget.preview ? 'preview' : '+${widget.lesson.xp} XP',
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: AppColors.amber,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  for (var i = 0; i < segments; i++) ...[
                    Expanded(
                      child: Container(
                        height: 12,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(4),
                          color: i < filled
                              ? AppColors.accent
                              : i < filled + earned
                              ? AppColors.amber
                              : LessonColors.raised,
                        ),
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
