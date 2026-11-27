import 'package:material_ui/material_ui.dart';
import '../data/volt_repository.dart';
import '../theme/app_theme.dart';
import '../widget/async_states.dart';
import '../widget/volt_mascot.dart';
import '../lessons/lesson_player_screen.dart';

enum NodeState { done, current, locked }

class _Lesson {
  final int id;
  final String title;
  final NodeState state;
  final int minutes;
  const _Lesson(this.id, this.title, this.state, this.minutes);
}

class _PathData {
  final List<_Lesson> lessons;
  final int streak;
  const _PathData(this.lessons, this.streak);

  int get doneCount => lessons.where((l) => l.state == NodeState.done).length;
}

class PathScreen extends StatefulWidget {
  const PathScreen({super.key});

  @override
  State<PathScreen> createState() => _PathScreenState();
}

class _PathScreenState extends State<PathScreen> {
  late Future<_PathData> _future = _load();

  Future<_PathData> _load() async {
    final lessonsF = VoltRepository.fetchLessons();
    final doneF = VoltRepository.fetchCompletedLessonIds();
    final profileF = VoltRepository.fetchOwnProfile();
    final rows = await lessonsF;
    final done = await doneF;
    final profile = await profileF;

    // Lessons unlock in order: completed ones are done, the first
    // incomplete one is current, everything after it is locked.
    var currentAssigned = false;
    final lessons = <_Lesson>[];
    for (final r in rows) {
      NodeState state;
      if (done.contains(r.id)) {
        state = NodeState.done;
      } else if (!currentAssigned) {
        state = NodeState.current;
        currentAssigned = true;
      } else {
        state = NodeState.locked;
      }
      lessons.add(_Lesson(r.id, r.title, state, r.minutes));
    }
    return _PathData(lessons, profile?.streak ?? 0);
  }

  Future<void> _openLesson(_Lesson tapped) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final lesson = await VoltRepository.fetchLesson(tapped.id);
      if (!mounted) return;
      if (lesson == null || lesson.steps.isEmpty) {
        messenger.showSnackBar(
          SnackBar(content: Text('${tapped.title} is coming soon')),
        );
        return;
      }
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => LessonPlayerScreen(lesson: lesson),
        ),
      );
      if (mounted) _refresh(); // progress / XP may have changed
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(content: Text("Couldn't open the lesson. Try again.")),
      );
    }
  }

  Future<void> _refresh() async {
    final f = _load();
    setState(() => _future = f);
    try {
      await f;
    } catch (_) {
      // FutureBuilder shows the error state.
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_PathData>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.hasError) return ErrorView(onRetry: _refresh);
        if (!snapshot.hasData) return const LoadingView();
        final data = snapshot.data!;

        return RefreshIndicator(
          onRefresh: _refresh,
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverAppBar(
                pinned: true,
                title: Text('Learning path'),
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
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.local_fire_department_rounded,
                            size: 16,
                            color: AppColors.amber,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            '${data.streak} day streak',
                            style: const TextStyle(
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
                  child: _ProgressCard(
                    done: data.doneCount,
                    total: data.lessons.length,
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
                sliver: SliverList.separated(
                  itemCount: data.lessons.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 14),
                  itemBuilder: (context, i) => _LessonCard(
                    lesson: data.lessons[i],
                    index: i,
                    onTap: () => _openLesson(data.lessons[i]),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ProgressCard extends StatelessWidget {
  final int done;
  final int total;
  const _ProgressCard({required this.done, required this.total});

  @override
  Widget build(BuildContext context) {
    final fraction = total == 0 ? 0.0 : done / total;
    final percent = (fraction * 100).round();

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
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'DC Fundamentals',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 16,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '$done of $total lessons complete',
                      style: const TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              Text(
                '$percent%',
                style: const TextStyle(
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
            child: LinearProgressIndicator(
              value: fraction,
              minHeight: 7,
              backgroundColor: AppColors.border,
              valueColor: const AlwaysStoppedAnimation(AppColors.accent),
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
