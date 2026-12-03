import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';
import '../widget/async_states.dart';
import 'community_models.dart';
import 'community_repository.dart';
import 'volt_post_card.dart';
import 'volt_thread_view.dart';

/// Paged, pull-to-refresh list of posts for one deterministic feed query.
/// Reloads when [sort], [courseId], [lessonId] or [reloadToken] change.
class PostListView extends StatefulWidget {
  final FeedSort sort;
  final String? courseId;
  final int? lessonId;
  final int reloadToken;
  final EdgeInsets padding;
  final String emptyMessage;

  const PostListView({
    super.key,
    required this.sort,
    this.courseId,
    this.lessonId,
    this.reloadToken = 0,
    this.padding = const EdgeInsets.fromLTRB(0, 8, 0, 96),
    this.emptyMessage = 'No posts yet. Be the first to start a discussion.',
  });

  @override
  State<PostListView> createState() => _PostListViewState();
}

class _PostListViewState extends State<PostListView> {
  final _scroll = ScrollController();
  List<VoltPost> _posts = [];
  bool _loading = true;
  bool _error = false;
  bool _hasMore = false;
  bool _loadingMore = false;
  int _generation = 0; // ignores answers of superseded requests

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _load();
  }

  @override
  void didUpdateWidget(covariant PostListView old) {
    super.didUpdateWidget(old);
    if (old.sort != widget.sort ||
        old.courseId != widget.courseId ||
        old.lessonId != widget.lessonId ||
        old.reloadToken != widget.reloadToken) {
      _load();
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load({bool silent = false}) async {
    final gen = ++_generation;
    if (!silent) {
      setState(() {
        _loading = true;
        _error = false;
      });
    }
    try {
      final rows = await CommunityRepository.fetchFeed(
        sort: widget.sort,
        courseId: widget.courseId,
        lessonId: widget.lessonId,
      );
      if (!mounted || gen != _generation) return;
      setState(() {
        _posts = rows;
        _hasMore = rows.length >= CommunityRepository.pageSize;
        _loading = false;
        _error = false;
      });
    } catch (_) {
      if (!mounted || gen != _generation) return;
      setState(() {
        _loading = false;
        _error = !silent || _posts.isEmpty;
      });
    }
  }

  void _onScroll() {
    if (!_hasMore || _loadingMore || _loading) return;
    if (_scroll.position.extentAfter < 400) _loadMore();
  }

  Future<void> _loadMore() async {
    final gen = _generation;
    setState(() => _loadingMore = true);
    try {
      final rows = await CommunityRepository.fetchFeed(
        sort: widget.sort,
        courseId: widget.courseId,
        lessonId: widget.lessonId,
        offset: _posts.length,
      );
      if (!mounted || gen != _generation) return;
      final known = {for (final p in _posts) p.id};
      setState(() {
        _posts = [..._posts, ...rows.where((p) => !known.contains(p.id))];
        _hasMore = rows.length >= CommunityRepository.pageSize;
        _loadingMore = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  void _replace(VoltPost updated) {
    final i = _posts.indexWhere((p) => p.id == updated.id);
    if (i < 0) return;
    // Un-saving inside the Saved list takes the card out right away.
    if (widget.sort == FeedSort.saved && !updated.isBookmarked) {
      setState(() => _posts = _posts.where((p) => p.id != updated.id).toList());
      return;
    }
    setState(() => _posts = [..._posts]..[i] = updated);
  }

  void _remove(String id) {
    setState(() => _posts = _posts.where((p) => p.id != id).toList());
  }

  Future<void> _open(VoltPost post) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => VoltThreadView(postId: post.id, initialPost: post),
      ),
    );
    if (mounted) _load(silent: true); // counts / solved may have changed
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const LoadingView();
    if (_error) {
      return ErrorView(onRetry: _load);
    }
    return RefreshIndicator(
      onRefresh: () => _load(silent: true),
      child: _posts.isEmpty
          ? ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: widget.padding.copyWith(left: 24, right: 24),
              children: [
                const SizedBox(height: 60),
                const Icon(Icons.forum_outlined,
                    size: 44, color: AppColors.textMuted),
                const SizedBox(height: 12),
                Text(
                  widget.emptyMessage,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ],
            )
          : ListView.separated(
              controller: _scroll,
              physics: const AlwaysScrollableScrollPhysics(),
              padding: widget.padding,
              itemCount: _posts.length + (_hasMore ? 1 : 0),
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (context, i) {
                if (i >= _posts.length) {
                  return const Padding(
                    padding: EdgeInsets.all(16),
                    child: Center(
                      child: SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2.5),
                      ),
                    ),
                  );
                }
                final post = _posts[i];
                return VoltPostCard(
                  key: ValueKey(post.id),
                  post: post,
                  onChanged: _replace,
                  onRemoved: () => _remove(post.id),
                  onTap: () => _open(post),
                );
              },
            ),
    );
  }
}
