import 'package:material_ui/material_ui.dart';
import '../l10n/app_localizations.dart';
import '../data/volt_repository.dart';
import '../localization/locale_controller.dart';
import '../theme/app_theme.dart';
import '../widget/async_states.dart';
import '../widget/volt_item_card.dart';
import 'package:voltsim/widgets/volt_mascot.dart';
import '../lessons/lesson_player_screen.dart';
import '../community/share_progress.dart';

enum NodeState { done, current, locked }

class _Lesson {
  final int id;
  final String title;
  final NodeState state;
  final int minutes;
  final String courseTitle;
  final String moduleTitle;
  final String courseKey;
  final String moduleKey;

  /// First lesson of its course / of its module (a heading goes above it).
  final bool startsCourse;
  final bool startsModule;

  /// 1-based position inside its module.
  final int number;

  /// Module assessment: always the last tile of its module.
  final bool assessment;
  final int passMark;

  /// Locked because the assessment before it hasn't been passed yet.
  final bool lockedByAssessment;

  const _Lesson(
    this.id,
    this.title,
    this.state,
    this.minutes, {
    this.courseTitle = '',
    this.moduleTitle = '',
    this.courseKey = '',
    this.moduleKey = '',
    this.startsCourse = false,
    this.startsModule = false,
    this.number = 1,
    this.assessment = false,
    this.passMark = 70,
    this.lockedByAssessment = false,
  });
}

class _PathData {
  final List<_Lesson> lessons;
  final int streak;
  final String heading;
  final int courseCount;
  const _PathData(this.lessons, this.streak, this.heading, this.courseCount);

  int get doneCount => lessons.where((l) => l.state == NodeState.done).length;
}

class PathScreen extends StatefulWidget {
  const PathScreen({super.key, this.active = true});

  /// True while Learn is the visible tab; it reloads each time it becomes
  /// visible again.
  final bool active;

  @override
  State<PathScreen> createState() => _PathScreenState();
}

class _PathScreenState extends State<PathScreen> with WidgetsBindingObserver {
  late Future<_PathData> _future = _load();

  /// Last loaded data, kept on screen while a reload runs in the background
  /// (no spinner flash), and a counter so an older, slower load can never
  /// overwrite a newer one.
  _PathData? _data;
  int _loadSeq = 0;

  /// Course shown below the course strip, and the modules folded open.
  String? _courseKey;
  final Set<String> _open = {};

  @override
  void initState() {
    super.initState();
    VoltRepository.progressRevision.addListener(_onProgress);
    localeController.addListener(_onProgress); // reload translated titles
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    VoltRepository.progressRevision.removeListener(_onProgress);
    localeController.removeListener(_onProgress);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didUpdateWidget(PathScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) _refresh();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) _refresh();
  }

  void _onProgress() {
    if (mounted) _refresh();
  }

  Future<_PathData> _load() async {
    final lessonsF = VoltRepository.fetchLessons();
    final doneF = VoltRepository.fetchCompletedLessonIds();
    final profileF = VoltRepository.fetchOwnProfile();
    final rows = await lessonsF;
    final done = await doneF;
    final profile = await profileF;

    // Courses: the default one first, then alphabetical. Inside a course the
    // lessons follow their order number, and they unlock one after another
    // PER COURSE (the same rule complete_lesson enforces on the server).
    // A module's assessment always closes the module, wherever its order
    // number sits. Modules keep the order of their first lesson.
    final moduleStart = <String, int>{};
    for (final r in rows) {
      final k = '${r.courseId}/${r.moduleId}';
      final cur = moduleStart[k];
      if (cur == null || r.position < cur) moduleStart[k] = r.position;
    }
    final sorted = [...rows]
      ..sort((a, b) {
        final d = (b.courseIsDefault ? 1 : 0).compareTo(a.courseIsDefault ? 1 : 0);
        if (d != 0) return d;
        final t = a.courseTitle.compareTo(b.courseTitle);
        if (t != 0) return t;
        final c = (a.courseId ?? '').compareTo(b.courseId ?? '');
        if (c != 0) return c;
        final ma = moduleStart['${a.courseId}/${a.moduleId}']!;
        final mb = moduleStart['${b.courseId}/${b.moduleId}']!;
        if (ma != mb) return ma.compareTo(mb);
        if (a.assessment != b.assessment) return a.assessment ? 1 : -1;
        return a.position.compareTo(b.position);
      });

    final lessons = <_Lesson>[];
    String? lastCourse;
    String? lastModule;
    var currentAssigned = false;
    var currentIsAssessment = false;
    var number = 0;
    for (final r in sorted) {
      final newCourse = r.courseId != lastCourse;
      final newModule = newCourse || r.moduleId != lastModule;
      if (newCourse) {
        currentAssigned = false;
        currentIsAssessment = false;
      }
      // Assessments aren't numbered; they keep the last lesson's number.
      number = newModule ? 1 : (r.assessment ? number : number + 1);
      lastCourse = r.courseId;
      lastModule = r.moduleId;

      NodeState state;
      if (done.contains(r.id)) {
        state = NodeState.done;
      } else if (!currentAssigned) {
        state = NodeState.current;
        currentAssigned = true;
        currentIsAssessment = r.assessment;
      } else {
        state = NodeState.locked;
      }
      lessons.add(
        _Lesson(
          r.id,
          r.title,
          state,
          r.minutes,
          courseTitle: r.courseTitle,
          moduleTitle: r.moduleTitle,
          courseKey: '${r.courseId}',
          moduleKey: '${r.courseId}/${r.moduleId}',
          startsCourse: newCourse,
          startsModule: newModule,
          number: number,
          assessment: r.assessment,
          passMark: r.passMark,
          lockedByAssessment:
              state == NodeState.locked && currentIsAssessment,
        ),
      );
    }
    final courseIds = {for (final r in sorted) r.courseId};
    final heading = courseIds.length == 1 && sorted.isNotEmpty
        ? (sorted.first.courseTitle.isEmpty
              ? 'Your progress'
              : sorted.first.courseTitle)
        : 'All courses';
    return _PathData(lessons, profile?.streak ?? 0, heading, courseIds.length);
  }

  Future<void> _openLesson(_Lesson tapped) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final lesson = await VoltRepository.fetchLesson(tapped.id);
      if (!mounted) return;
      if (lesson == null || lesson.steps.isEmpty) {
        messenger.showSnackBar(
          SnackBar(content: Text(AppLocalizations.of(context).pathComingSoon(tapped.title))),
        );
        return;
      }
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => LessonPlayerScreen(lesson: lesson),
        ),
      );
      if (mounted) _refresh(); // progress / XP may have changed
      // And once more a moment later, in case the save was still landing.
      Future.delayed(const Duration(milliseconds: 1200), () {
        if (mounted) _refresh();
      });
    } catch (_) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(content: Text(AppLocalizations.of(context).pathOpenError)),
      );
    }
  }

  Future<void> _refresh() async {
    final seq = ++_loadSeq;
    final f = _load();
    // First load (or after an error): show the loader / error via the
    // FutureBuilder. Later loads swap the data in silently when they finish.
    if (_data == null) setState(() => _future = f);
    try {
      final d = await f;
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _data = d;
        _future = Future.value(d);
      });
    } catch (_) {
      if (!mounted || seq != _loadSeq) return;
      // Keep showing the last good data; only surface the error if there is
      // nothing to show.
      if (_data == null) setState(() => _future = f);
    }
  }

  void _pickCourse(String key, List<_Lesson> lessons) {
    setState(() {
      _courseKey = key;
      // Open the module that holds the lesson to do next.
      for (final l in lessons) {
        if (l.courseKey == key && l.state == NodeState.current) {
          _open.add(l.moduleKey);
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_PathData>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.hasError) return ErrorView(onRetry: _refresh);
        if (!snapshot.hasData) return const LoadingView();
        final data = snapshot.data!;
        _data = data;

        // Courses in display order.
        final courses = <_CourseInfo>[];
        for (final l in data.lessons) {
          var c = courses.where((c) => c.key == l.courseKey).firstOrNull;
          if (c == null) {
            c = _CourseInfo(l.courseKey, l.courseTitle);
            courses.add(c);
          }
          c.total++;
          if (l.state == NodeState.done) c.done++;
        }
        if (courses.isNotEmpty &&
            !courses.any((c) => c.key == _courseKey)) {
          // First visit: the course with the lesson to do next.
          final cur = data.lessons
              .where((l) => l.state == NodeState.current)
              .firstOrNull;
          _courseKey = cur?.courseKey ?? courses.first.key;
          if (cur != null) _open.add(cur.moduleKey);
        }

        // Modules of the selected course, in order.
        final modules = <_ModuleInfo>[];
        for (final l in data.lessons) {
          if (l.courseKey != _courseKey) continue;
          var m = modules.where((m) => m.key == l.moduleKey).firstOrNull;
          if (m == null) {
            m = _ModuleInfo(l.moduleKey, l.moduleTitle);
            modules.add(m);
          }
          m.lessons.add(l);
        }

        return RefreshIndicator(
          onRefresh: _refresh,
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverAppBar(
                pinned: true,
                title: Text(AppLocalizations.of(context).navLearn),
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

              // COURSES: one horizontal strip at the top.
              SliverToBoxAdapter(
                child: SizedBox(
                  height: 132,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.fromLTRB(20, 6, 20, 10),
                    itemCount: courses.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 12),
                    itemBuilder: (context, i) => _CourseTile(
                      course: courses[i],
                      selected: courses[i].key == _courseKey,
                      onTap: () => _pickCourse(courses[i].key, data.lessons),
                      onShare: courses[i].total > 0 &&
                              courses[i].done == courses[i].total &&
                              _isId(courses[i].key)
                          ? () => shareProgress(
                                context,
                                kind: 'course',
                                refId: courses[i].key,
                                title: courses[i].name,
                                courseId: courses[i].key,
                                courseTitle: courses[i].name,
                              )
                          : null,
                    ),
                  ),
                ),
              ),

              // MODULES of the selected course, vertically.
              if (modules.isEmpty)
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Text(
                      'No lessons yet',
                      style: TextStyle(color: AppColors.textMuted),
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
                  sliver: SliverList.separated(
                    itemCount: modules.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 12),
                    itemBuilder: (context, i) {
                      final m = modules[i];
                      return _ModuleTile(
                        module: m,
                        number: i + 1,
                        open: _open.contains(m.key),
                        onToggle: () => setState(() {
                          if (!_open.remove(m.key)) _open.add(m.key);
                        }),
                        onLesson: _openLesson,
                        onShare: m.lessons.isNotEmpty &&
                                m.done == m.lessons.length &&
                                _isId(m.key.split('/').last)
                            ? () => shareProgress(
                                  context,
                                  kind: 'module',
                                  refId: m.key.split('/').last,
                                  title: m.name,
                                  courseId: m.lessons.first.courseKey,
                                  courseTitle: m.lessons.first.courseTitle,
                                )
                            : null,
                      );
                    },
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// Real ids only: a missing course/module shows up as the text 'null'.
bool _isId(String s) => s.length >= 32 && s != 'null';

class _CourseInfo {
  _CourseInfo(this.key, this.title);
  final String key;
  final String title;
  int done = 0;
  int total = 0;
  String get name => title.isEmpty ? 'Lessons' : title;
}

class _ModuleInfo {
  _ModuleInfo(this.key, this.title);
  final String key;
  final String title;
  final List<_Lesson> lessons = [];
  String get name => title.isEmpty ? 'Lessons' : title;
  int get done => lessons.where((l) => l.state == NodeState.done).length;
  int get minutes => lessons.fold(0, (a, l) => a + l.minutes);
}

/// A course in the horizontal strip. Tonal fill, no border.
class _CourseTile extends StatelessWidget {
  const _CourseTile({
    required this.course,
    required this.selected,
    required this.onTap,
    this.onShare,
  });

  final _CourseInfo course;
  final bool selected;
  final VoidCallback onTap;

  /// Only set once the whole course is finished.
  final VoidCallback? onShare;

  @override
  Widget build(BuildContext context) {
    final fraction = course.total == 0 ? 0.0 : course.done / course.total;
    return Material(
      color: selected ? AppColors.accentTint : AppColors.surfaceElevated,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: SizedBox(
          width: 168,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.school_rounded,
                      size: 20,
                      color: selected ? AppColors.accent : AppColors.textMuted,
                    ),
                    const Spacer(),
                    if (onShare != null) ...[
                      Tooltip(
                        message: 'Share to Community',
                        child: InkResponse(
                          onTap: onShare,
                          radius: 20,
                          child: const Padding(
                            padding: EdgeInsets.all(2),
                            child: Icon(
                              Icons.ios_share_rounded,
                              size: 18,
                              color: AppColors.accent,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                    Text(
                      '${(fraction * 100).round()}%',
                      style: TextStyle(
                        color: selected
                            ? AppColors.accent
                            : AppColors.textSecondary,
                        fontWeight: FontWeight.w800,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: Text(
                    course.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 15,
                      height: 1.2,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(99),
                  child: LinearProgressIndicator(
                    value: fraction,
                    minHeight: 5,
                    backgroundColor: AppColors.background.withValues(
                      alpha: 0.55,
                    ),
                    valueColor: const AlwaysStoppedAnimation(AppColors.accent),
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  '${course.done} of ${course.total} lessons',
                  style: const TextStyle(
                    color: AppColors.textMuted,
                    fontSize: 11,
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

/// A module: header with progress and an open/close button, then its
/// lessons when open.
class _ModuleTile extends StatelessWidget {
  const _ModuleTile({
    required this.module,
    required this.number,
    required this.open,
    required this.onToggle,
    required this.onLesson,
    this.onShare,
  });

  final _ModuleInfo module;
  final int number;
  final bool open;
  final VoidCallback onToggle;
  final void Function(_Lesson) onLesson;

  /// Only set once every lesson in the module is done.
  final VoidCallback? onShare;

  @override
  Widget build(BuildContext context) {
    final total = module.lessons.length;
    final done = module.done;
    final fraction = total == 0 ? 0.0 : done / total;
    final complete = total > 0 && done == total;

    return Container(
      decoration: BoxDecoration(
        color: AppColors.surfaceElevated,
        borderRadius: BorderRadius.circular(22),
      ),
      child: Column(
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(22),
            onTap: onToggle,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
              child: Row(
                children: [
                  SizedBox(
                    width: 44,
                    height: 44,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        SizedBox.expand(
                          child: CircularProgressIndicator(
                            value: fraction,
                            strokeWidth: 4,
                            backgroundColor: AppColors.background.withValues(
                              alpha: 0.55,
                            ),
                            valueColor: const AlwaysStoppedAnimation(
                              AppColors.accent,
                            ),
                          ),
                        ),
                        complete
                            ? const Icon(
                                Icons.check_rounded,
                                size: 20,
                                color: AppColors.accent,
                              )
                            : Text(
                                '$number',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 14,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          module.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 16,
                            height: 1.2,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '$done of $total lessons · ${module.minutes} min',
                          style: const TextStyle(
                            color: AppColors.textSecondary,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (onShare != null) ...[
                    const SizedBox(width: 4),
                    Tooltip(
                      message: 'Share to Community',
                      child: IconButton(
                        onPressed: onShare,
                        icon: const Icon(
                          Icons.ios_share_rounded,
                          size: 22,
                          color: AppColors.accent,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(width: 8),
                  // The open / retract button.
                  Tooltip(
                    message: open ? 'Hide lessons' : 'Show lessons',
                    child: Material(
                      color: open
                          ? AppColors.accent
                          : AppColors.surfaceHighest,
                      shape: const CircleBorder(),
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: onToggle,
                        child: SizedBox(
                          width: 40,
                          height: 40,
                          child: AnimatedRotation(
                            turns: open ? 0.5 : 0,
                            duration: const Duration(milliseconds: 220),
                            child: Icon(
                              Icons.expand_more_rounded,
                              size: 24,
                              color: open
                                  ? AppColors.background
                                  : AppColors.textPrimary,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: open
                ? Padding(
                    padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                    child: Column(
                      children: [
                        for (final l in module.lessons) ...[
                          _LessonTile(lesson: l, onTap: () => onLesson(l)),
                          const SizedBox(height: 8),
                        ],
                      ],
                    ),
                  )
                : const SizedBox(width: double.infinity),
          ),
        ],
      ),
    );
  }
}

/// A lesson in a module: the shared [VoltItemCard] with a status disc.
class _LessonTile extends StatelessWidget {
  const _LessonTile({required this.lesson, required this.onTap});

  final _Lesson lesson;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final locked = lesson.state == NodeState.locked;
    final current = lesson.state == NodeState.current;
    final done = lesson.state == NodeState.done;
    final test = lesson.assessment;
    final tone = test ? AppColors.amber : AppColors.accent;

    return VoltItemCard(
      leading: VoltDisc(
        color: done
            ? tone
            : current
            ? tone.withValues(alpha: 0.22)
            : AppColors.surfaceHighest,
        child: done
            ? const Icon(Icons.check_rounded, size: 20, color: AppColors.background)
            : locked
            ? const Icon(Icons.lock_rounded, size: 16, color: AppColors.textMuted)
            : test
            ? Icon(Icons.assignment_turned_in_rounded, size: 18, color: tone)
            : Text(
                '${lesson.number}',
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 14,
                  color: AppColors.accent,
                ),
              ),
      ),
      title: test ? 'Assessment · ${lesson.title}' : lesson.title,
      subtitle:
          '${test ? 'Pass ${lesson.passMark}% · ' : ''}${lesson.minutes} min · ${done ? 'Completed' : current ? 'Up next' : lesson.lockedByAssessment ? 'Pass the assessment first' : 'Locked'}',
      subtitleColor: current ? tone : AppColors.textMuted,
      subtitleBold: current,
      highlighted: current,
      dimmed: locked,
      mascot: done
          ? VoltEmotion.happy
          : current
          ? VoltEmotion.excited
          : VoltEmotion.sleepy,
      trailing: Icon(
        done
            ? Icons.replay_rounded
            : locked
            ? null
            : Icons.arrow_forward_rounded,
        size: 20,
        color: current ? AppColors.accent : AppColors.textMuted,
      ),
      onTap: locked ? null : onTap,
    );
  }
}
