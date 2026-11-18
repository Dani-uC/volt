import 'package:material_ui/material_ui.dart';
import '../theme/app_theme.dart';
import '../widget/volt_mascot.dart';

enum NodeState { done, current, locked }

class _Lesson {
  final String title;
  final IconData icon;
  final NodeState state;
  final int minutes;
  const _Lesson(this.title, this.icon, this.state, this.minutes);
}

const _lessons = [
  _Lesson('Voltage & Current', Icons.bolt_rounded, NodeState.done, 6),
  _Lesson("Ohm's Law", Icons.functions_rounded, NodeState.done, 8),
  _Lesson('Series Circuits', Icons.timeline_rounded, NodeState.done, 7),
  _Lesson(
    'Parallel Circuits',
    Icons.account_tree_rounded,
    NodeState.current,
    8,
  ),
  _Lesson(
    'Capacitors',
    Icons.battery_charging_full_rounded,
    NodeState.locked,
    10,
  ),
  _Lesson(
    'Diodes & Rectifiers',
    Icons.change_history_rounded,
    NodeState.locked,
    9,
  ),
  _Lesson('Logic Gates', Icons.memory_rounded, NodeState.locked, 12),
];

class PathScreen extends StatelessWidget {
  const PathScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return CustomScrollView(
      slivers: [
        SliverAppBar(
          pinned: true,
          title: const Text('Learning path'),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 16),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: AppColors.surfaceElevated,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: AppColors.border),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.local_fire_department_rounded,
                      size: 16,
                      color: AppColors.amber,
                    ),
                    SizedBox(width: 5),
                    Text(
                      '12 day streak',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 6, 20, 20),
            child: _ProgressCard(),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
          sliver: SliverList.separated(
            itemCount: _lessons.length,
            separatorBuilder: (_, __) => const SizedBox(height: 14),
            itemBuilder: (context, i) => _LessonCard(
              lesson: _lessons[i],
              index: i,
              onTap: () {
                // TODO: navigate to the lesson screen once lessons exist
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('${_lessons[i].title} coming soon')),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

class _ProgressCard extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: panelDecoration(color: AppColors.surfaceElevated, radius: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: const BoxDecoration(
                  color: AppColors.accentTint,
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.bolt_rounded,
                  color: AppColors.accent,
                  size: 24,
                ),
              ),
              const SizedBox(width: 13),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'DC Fundamentals',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 16,
                      ),
                    ),
                    SizedBox(height: 3),
                    Text(
                      '4 of 7 lessons complete',
                      style: TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              const Text(
                '57%',
                style: TextStyle(
                  color: AppColors.accent,
                  fontWeight: FontWeight.w800,
                  fontSize: 14,
                ),
              ),
            ],
          ),
          const SizedBox(height: 15),
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: const LinearProgressIndicator(
              value: 4 / 7,
              minHeight: 7,
              backgroundColor: AppColors.border,
              valueColor: AlwaysStoppedAnimation(AppColors.accent),
            ),
          ),
        ],
      ),
    );
  }
}

class _LessonCard extends StatelessWidget {
  final _Lesson lesson;
  final int index;
  final VoidCallback onTap;

  const _LessonCard({
    required this.lesson,
    required this.index,
    required this.onTap,
  });

  VoltEmotion get mascotEmotion {
    switch (lesson.state) {
      case NodeState.done:
        return VoltEmotion.happy;
      case NodeState.current:
        return VoltEmotion.curious;
      case NodeState.locked:
        return VoltEmotion.sleepy;
    }
  }

  @override
  Widget build(BuildContext context) {
    final locked = lesson.state == NodeState.locked;
    final current = lesson.state == NodeState.current;
    final done = lesson.state == NodeState.done;

    final accent = AppColors.accent;

    final status = done
        ? 'COMPLETED'
        : current
        ? 'IN PROGRESS'
        : 'LOCKED';

    return Opacity(
      opacity: locked ? 0.58 : 1,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: locked ? null : onTap,
          borderRadius: BorderRadius.circular(18),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: current
                    ? accent.withValues(alpha: 0.65)
                    : AppColors.border.withValues(alpha: 0.75),
                width: current ? 1.4 : 1,
              ),
            ),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(17, 17, 17, 15),
                  child: Row(
                    children: [
                      // Mascot block
                      // Mascot (replaces the icon block)
                      VoltMascot(size: 64, emotion: mascotEmotion),

                      const SizedBox(width: 15),

                      // Title section
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(
                                  'MODULE ${(index + 1).toString().padLeft(2, '0')}',
                                  style: TextStyle(
                                    color: AppColors.textMuted,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 1.4,
                                  ),
                                ),
                                if (current) ...[
                                  const SizedBox(width: 8),
                                  Container(
                                    width: 6,
                                    height: 6,
                                    decoration: BoxDecoration(
                                      color: accent,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 7),
                            Text(
                              lesson.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: locked
                                    ? AppColors.textMuted
                                    : AppColors.textPrimary,
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                height: 1.25,
                              ),
                            ),
                          ],
                        ),
                      ),

                      const SizedBox(width: 8),

                      Icon(
                        done
                            ? Icons.check_circle_rounded
                            : locked
                            ? Icons.lock_rounded
                            : Icons.arrow_forward_rounded,
                        size: 21,
                        color: locked ? AppColors.textMuted : accent,
                      ),
                    ],
                  ),
                ),

                // Footer
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 17,
                    vertical: 11,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.surfaceElevated.withValues(alpha: 0.45),
                    borderRadius: const BorderRadius.vertical(
                      bottom: Radius.circular(17),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.schedule_rounded,
                        size: 14,
                        color: AppColors.textMuted,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '${lesson.minutes} min',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textMuted,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        status,
                        style: TextStyle(
                          color: locked ? AppColors.textMuted : accent,
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.1,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
