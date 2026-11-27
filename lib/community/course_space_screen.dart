import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';
import '../widget/async_states.dart';
import 'community_models.dart';
import 'community_repository.dart';
import 'community_widgets.dart';
import 'post_list_view.dart';
import 'volt_composer_sheet.dart';

/// One course's community space, with a lesson filter.
/// Opened from the Spaces list and from "Ask in Community" on a lesson.
class CourseSpaceScreen extends StatefulWidget {
  final String courseId;

  /// Pre-selects the lesson filter (the lesson deep link).
  final int? initialLessonId;

  const CourseSpaceScreen({
    super.key,
    required this.courseId,
    this.initialLessonId,
  });

  @override
  State<CourseSpaceScreen> createState() => _CourseSpaceScreenState();
}

class _SpaceData {
  final CourseSpace? space;
  final List<SpaceLesson> lessons;
  const _SpaceData(this.space, this.lessons);
}

class _CourseSpaceScreenState extends State<CourseSpaceScreen> {
  late Future<_SpaceData> _future = _load();
  late int? _lessonId = widget.initialLessonId;
  int _reload = 0;

  Future<_SpaceData> _load() async {
    final results = await Future.wait([
      CommunityRepository.fetchSpaceForCourse(widget.courseId),
      CommunityRepository.fetchCourseLessons(widget.courseId),
    ]);
    return _SpaceData(
      results[0] as CourseSpace?,
      results[1] as List<SpaceLesson>,
    );
  }

  Future<void> _compose(_SpaceData data) async {
    final created = await VoltComposerSheet.show(
      context,
      space: data.space,
      lessonId: _lessonId,
    );
    if (created && mounted) setState(() => _reload++);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_SpaceData>(
      future: _future,
      builder: (context, snap) {
        final data = snap.data;
        return Scaffold(
          appBar: AppBar(title: Text(data?.space?.name ?? 'Course space')),
          floatingActionButton: data == null || data.space == null
              ? null
              : FloatingActionButton.extended(
                  heroTag: 'space-compose',
                  backgroundColor: AppColors.accent,
                  foregroundColor: AppColors.background,
                  onPressed: () => _compose(data),
                  icon: const Icon(Icons.edit_rounded),
                  label: Text(
                    _lessonId == null ? 'Post' : 'Ask about this lesson',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
          body: snap.hasError
              ? ErrorView(
                  onRetry: () => setState(() => _future = _load()),
                )
              : data == null
                  ? const LoadingView()
                  : Column(
                      children: [
                        if (data.space != null &&
                            data.space!.description.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: Text(
                                data.space!.description,
                                style: Theme.of(context).textTheme.bodyMedium,
                              ),
                            ),
                          ),
                        SizedBox(
                          height: 46,
                          child: ListView(
                            scrollDirection: Axis.horizontal,
                            padding: const EdgeInsets.symmetric(horizontal: 20),
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: ChoiceChip(
                                  label: const Text('All lessons'),
                                  selected: _lessonId == null,
                                  onSelected: (_) =>
                                      setState(() => _lessonId = null),
                                ),
                              ),
                              for (final l in data.lessons)
                                Padding(
                                  padding: const EdgeInsets.only(right: 8),
                                  child: ChoiceChip(
                                    label: Text(l.title),
                                    selected: _lessonId == l.id,
                                    onSelected: (_) =>
                                        setState(() => _lessonId = l.id),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        Expanded(
                          child: PostListView(
                            sort: FeedSort.space,
                            courseId: widget.courseId,
                            lessonId: _lessonId,
                            reloadToken: _reload,
                            emptyMessage: _lessonId == null
                                ? 'No posts in this space yet.'
                                : 'No one has asked about this lesson yet. '
                                    'Be the first.',
                          ),
                        ),
                      ],
                    ),
        );
      },
    );
  }
}

/// "Ask in Community" on a lesson: opens that lesson's course space,
/// filtered to the lesson, with a one-tap composer already tagged.
Future<void> openLessonDiscussion(
  BuildContext context, {
  required int lessonId,
}) async {
  final nav = Navigator.of(context);
  final messenger = ScaffoldMessenger.of(context);
  try {
    final courseId = await CommunityRepository.fetchCourseIdForLesson(lessonId);
    if (courseId == null) {
      messenger.showSnackBar(const SnackBar(
        content: Text('This lesson has no community space yet.'),
      ));
      return;
    }
    await nav.push(
      MaterialPageRoute<void>(
        builder: (_) => CourseSpaceScreen(
          courseId: courseId,
          initialLessonId: lessonId,
        ),
      ),
    );
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(friendlyError(e))));
  }
}
