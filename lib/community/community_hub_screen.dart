import 'package:material_ui/material_ui.dart';

import '../screens/leaderboard_screen.dart';
import '../theme/app_theme.dart';
import '../widget/async_states.dart';
import 'community_models.dart';
import 'community_repository.dart';
import 'community_widgets.dart';
import 'course_space_screen.dart';
import 'post_list_view.dart';
import 'volt_composer_sheet.dart';

/// Bottom-nav "Community" tab: Feed and Leaderboard share one screen,
/// switched by a segmented control at the top.
class CommunityHubScreen extends StatefulWidget {
  const CommunityHubScreen({super.key});

  @override
  State<CommunityHubScreen> createState() => _CommunityHubScreenState();
}

class _CommunityHubScreenState extends State<CommunityHubScreen> {
  int _segment = 0; // 0 = Feed, 1 = Leaderboard

  @override
  Widget build(BuildContext context) {
    final title = Theme.of(context).appBarTheme.titleTextStyle;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
          child: Text('Community', style: title),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: SizedBox(
            width: double.infinity,
            child: SegmentedButton<int>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(
                  value: 0,
                  icon: Icon(Icons.forum_outlined, size: 18),
                  label: Text('Feed'),
                ),
                ButtonSegment(
                  value: 1,
                  icon: Icon(Icons.emoji_events_outlined, size: 18),
                  label: Text('Leaderboard'),
                ),
              ],
              selected: {_segment},
              onSelectionChanged: (s) => setState(() => _segment = s.first),
            ),
          ),
        ),
        Expanded(
          child: IndexedStack(
            index: _segment,
            children: const [
              _FeedTab(),
              LeaderboardScreen(showTitle: false),
            ],
          ),
        ),
      ],
    );
  }
}

enum _FeedChip { myCourses, unanswered, topHelpful, saved, spaces }

class _FeedTab extends StatefulWidget {
  const _FeedTab();

  @override
  State<_FeedTab> createState() => _FeedTabState();
}

class _FeedTabState extends State<_FeedTab> {
  _FeedChip _chip = _FeedChip.myCourses;
  int _reload = 0;

  static const _labels = {
    _FeedChip.myCourses: 'My Courses',
    _FeedChip.unanswered: 'Unanswered',
    _FeedChip.topHelpful: 'Top Helpful',
    _FeedChip.saved: 'Saved',
    _FeedChip.spaces: 'Spaces',
  };

  FeedSort get _sort => switch (_chip) {
        _FeedChip.unanswered => FeedSort.unanswered,
        _FeedChip.topHelpful => FeedSort.topHelpful,
        _FeedChip.saved => FeedSort.saved,
        _ => FeedSort.myCourses,
      };

  Future<void> _compose() async {
    final created = await VoltComposerSheet.show(context);
    if (created && mounted) setState(() => _reload++);
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Column(
          children: [
            SizedBox(
              height: 46,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 20),
                itemCount: _FeedChip.values.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (_, i) {
                  final c = _FeedChip.values[i];
                  return ChoiceChip(
                    label: Text(_labels[c]!),
                    selected: _chip == c,
                    onSelected: (_) => setState(() => _chip = c),
                  );
                },
              ),
            ),
            Expanded(
              child: _chip == _FeedChip.spaces
                  ? const _SpacesList()
                  : PostListView(
                      sort: _sort,
                      reloadToken: _reload,
                      emptyMessage: switch (_chip) {
                        _FeedChip.unanswered =>
                          'No unanswered questions. Nice work, everyone.',
                        _FeedChip.myCourses =>
                          'Nothing here yet. Ask a question or start a discussion in your course.',
                        _FeedChip.saved =>
                          'Nothing saved yet. Tap the bookmark on a post to keep it here.',
                        _ => 'No posts yet.',
                      },
                    ),
            ),
          ],
        ),
        Positioned(
          right: 16,
          bottom: 16,
          child: FloatingActionButton.extended(
            heroTag: 'community-compose',
            backgroundColor: AppColors.accent,
            foregroundColor: AppColors.background,
            onPressed: _compose,
            icon: const Icon(Icons.edit_rounded),
            label: const Text('Post',
                style: TextStyle(fontWeight: FontWeight.w800)),
          ),
        ),
      ],
    );
  }
}

class _SpacesList extends StatefulWidget {
  const _SpacesList();

  @override
  State<_SpacesList> createState() => _SpacesListState();
}

class _SpacesListState extends State<_SpacesList> {
  late Future<List<CourseSpace>> _future = CommunityRepository.fetchSpaces();

  void _retry() => setState(() => _future = CommunityRepository.fetchSpaces());

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<CourseSpace>>(
      future: _future,
      builder: (context, snap) {
        if (snap.hasError) return ErrorView(onRetry: _retry);
        if (!snap.hasData) return const LoadingView();
        final spaces = snap.data!;
        if (spaces.isEmpty) {
          return const Center(child: Text('No course spaces yet.'));
        }
        return ListView.separated(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
          itemCount: spaces.length,
          separatorBuilder: (_, __) => const SizedBox(height: 10),
          itemBuilder: (context, i) {
            final s = spaces[i];
            return Container(
              decoration: panelDecoration(radius: 18),
              child: ListTile(
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(18)),
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                leading: const CircleAvatar(
                  backgroundColor: AppColors.accent,
                  child: Icon(Icons.groups_rounded,
                      color: AppColors.background),
                ),
                title: Text(s.name,
                    style: const TextStyle(fontWeight: FontWeight.w800)),
                subtitle: s.description.isEmpty
                    ? null
                    : Text(s.description,
                        maxLines: 2, overflow: TextOverflow.ellipsis),
                trailing: s.enrolled
                    ? const TagPill(
                        label: 'Enrolled',
                        color: AppColors.background,
                        background: AppColors.accent)
                    : const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => CourseSpaceScreen(courseId: s.courseId),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}
