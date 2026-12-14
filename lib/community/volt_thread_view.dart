import 'package:material_ui/material_ui.dart';

import '../data/volt_repository.dart' show VoltRepository;
import '../theme/app_theme.dart';
import '../widget/async_states.dart';
import 'community_models.dart';
import 'community_repository.dart';
import 'community_widgets.dart';
import 'volt_post_card.dart';

/// Full post + nested replies. A solved question pins its "Verified Answer"
/// at the top; verified instructors get an "Accept answer" button.
class VoltThreadView extends StatefulWidget {
  final String postId;
  final VoltPost? initialPost;

  const VoltThreadView({super.key, required this.postId, this.initialPost});

  @override
  State<VoltThreadView> createState() => _VoltThreadViewState();
}

class _VoltThreadViewState extends State<VoltThreadView> {
  VoltPost? _post;
  List<VoltComment> _comments = [];
  CommunityViewer _viewer = const CommunityViewer();
  bool _loading = true;
  bool _error = false;

  final _input = TextEditingController();
  final _focus = FocusNode();
  VoltComment? _replyTo;
  bool _sending = false;

  // "Most relevant" (default) or "Newest", like LinkedIn's comment sorter.
  bool _newestFirst = false;

  // The viewer's own picture/name for the comment box.
  String _meName = 'You';
  String? _meAvatar;

  @override
  void initState() {
    super.initState();
    _post = widget.initialPost;
    _load();
    _loadMe();
  }

  Future<void> _loadMe() async {
    try {
      final me = await VoltRepository.fetchOwnProfile();
      if (!mounted || me == null) return;
      setState(() {
        _meName = me.displayName;
        _meAvatar = me.avatarUrl;
      });
    } catch (_) {}
  }

  @override
  void dispose() {
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = _post == null);
    try {
      final results = await Future.wait([
        CommunityRepository.fetchPost(widget.postId),
        CommunityRepository.fetchComments(widget.postId),
        CommunityRepository.fetchViewer(),
      ]);
      if (!mounted) return;
      final post = results[0] as VoltPost?;
      setState(() {
        _post = post ?? _post;
        _comments = results[1] as List<VoltComment>;
        _viewer = results[2] as CommunityViewer;
        _loading = false;
        _error = post == null && _post == null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _post == null;
      });
    }
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      await CommunityRepository.addComment(
        postId: widget.postId,
        body: text,
        parentId: _replyTo?.id,
      );
      _input.clear();
      _replyTo = null;
      FocusScope.of(context).unfocus();
      await _load(silent: true);
    } catch (e) {
      if (mounted) showSnack(context, friendlyError(e));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _toggleAccepted(VoltComment c) async {
    final accept = !c.isAcceptedAnswer;
    try {
      await CommunityRepository.setAcceptedAnswer(c.id, accepted: accept);
      await _load(silent: true);
    } catch (e) {
      if (mounted) showSnack(context, friendlyError(e));
    }
  }

  Future<void> _commentMenu(VoltComment c, String action) async {
    switch (action) {
      case 'report':
        await showReportDialog(context,
            targetType: 'comment', targetId: c.id);
      case 'block':
        if (!await confirmBlockDialog(context, c.authorName)) return;
        try {
          await CommunityRepository.blockCommentAuthor(c.id);
          if (mounted) showSnack(context, 'User blocked.');
          await _load(silent: true);
        } catch (e) {
          if (mounted) showSnack(context, friendlyError(e));
        }
      case 'delete':
        if (!await confirmDialog(
          context,
          title: 'Delete comment?',
          message: 'This also removes replies to it.',
          confirmLabel: 'Delete',
          destructive: true,
        )) {
          return;
        }
        try {
          await CommunityRepository.deleteComment(c.id);
          await _load(silent: true);
        } catch (e) {
          if (mounted) showSnack(context, friendlyError(e));
        }
    }
  }

  /// Builds the reply tree. Roots are sorted by the chosen order; replies
  /// always read oldest-first, like a conversation.
  List<_CNode> _tree() {
    final nodes = {for (final c in _comments) c.id: _CNode(c)};
    final roots = <_CNode>[];
    for (final n in nodes.values) {
      final parent = n.c.parentId == null ? null : nodes[n.c.parentId];
      // A reply whose parent is gone (deleted/blocked) is shown top-level.
      if (parent == null) {
        roots.add(n);
      } else {
        parent.kids.add(n);
      }
    }
    int byOldest(_CNode a, _CNode b) => a.c.createdAt.compareTo(b.c.createdAt);
    void sortKids(_CNode n) {
      n.kids.sort(byOldest);
      for (final k in n.kids) {
        sortKids(k);
      }
    }

    for (final r in roots) {
      sortKids(r);
    }
    if (_newestFirst) {
      roots.sort((a, b) => b.c.createdAt.compareTo(a.c.createdAt));
    } else {
      roots.sort((a, b) {
        if (a.c.isAcceptedAnswer != b.c.isAcceptedAnswer) {
          return a.c.isAcceptedAnswer ? -1 : 1;
        }
        final byReplies = b.total.compareTo(a.total);
        return byReplies != 0 ? byReplies : byOldest(a, b);
      });
    }
    return roots;
  }

  @override
  Widget build(BuildContext context) {
    final post = _post;
    return Scaffold(
      appBar: AppBar(title: const Text('Thread')),
      body: _loading
          ? const LoadingView()
          : (post == null || _error)
              ? ErrorView(
                  onRetry: _load,
                  message: 'This post is no longer available.',
                )
              : Column(
                  children: [
                    Expanded(child: _content(post)),
                    _replyBar(),
                  ],
                ),
    );
  }

  Widget _content(VoltPost post) {
    final accepted =
        _comments.where((c) => c.isAcceptedAnswer).firstOrNull;
    final roots = _tree();

    return RefreshIndicator(
      onRefresh: () => _load(silent: true),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          if (post.isSolved && accepted != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: _VerifiedAnswerCard(comment: accepted),
            ),
          VoltPostCard(
            post: post,
            full: true,
            onChanged: (p) => setState(() => _post = p),
            onRemoved: () => Navigator.of(context).pop(),
          ),
          const SizedBox(height: 8),
          Container(
            color: AppColors.surface,
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    PopupMenuButton<bool>(
                      tooltip: 'Sort comments',
                      color: AppColors.surfaceElevated,
                      onSelected: (newest) =>
                          setState(() => _newestFirst = newest),
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: false, child: Text('Most relevant')),
                        PopupMenuItem(value: true, child: Text('Newest')),
                      ],
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _newestFirst ? 'Newest' : 'Most relevant',
                              style: const TextStyle(
                                  fontWeight: FontWeight.w700, fontSize: 15),
                            ),
                            const Icon(Icons.arrow_drop_down_rounded),
                          ],
                        ),
                      ),
                    ),
                    const Spacer(),
                    Text(
                      '${_comments.length} ${_comments.length == 1 ? 'comment' : 'comments'}',
                      style: const TextStyle(
                          color: AppColors.textMuted, fontSize: 13),
                    ),
                  ],
                ),
                if (roots.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 28),
                    child: Center(
                      child: Text(
                        'No comments yet. Start the conversation.',
                        style: TextStyle(color: AppColors.textMuted),
                      ),
                    ),
                  ),
                for (final r in roots)
                  _CommentThread(
                    node: r,
                    depth: 0,
                    canAccept: _viewer.canAcceptAnswers,
                    onReply: (c) {
                      setState(() => _replyTo = c);
                      _focus.requestFocus();
                    },
                    onAccept: _toggleAccepted,
                    onMenu: _commentMenu,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _replyBar() {
    final replying = _replyTo;
    return Material(
      color: AppColors.surface,
      child: Container(
        decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: AppColors.border)),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (replying != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
                  child: Row(
                    children: [
                      const Icon(Icons.subdirectory_arrow_right_rounded,
                          size: 16, color: AppColors.textMuted),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'Replying to ${replying.authorName}',
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: AppColors.textSecondary, fontSize: 13),
                        ),
                      ),
                      InkWell(
                        onTap: () => setState(() => _replyTo = null),
                        child: const Padding(
                          padding: EdgeInsets.all(6),
                          child: Icon(Icons.close_rounded, size: 18),
                        ),
                      ),
                    ],
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: UserAvatar(
                          name: _meName, url: _meAvatar, radius: 18),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _input,
                        focusNode: _focus,
                        minLines: 1,
                        maxLines: 5,
                        maxLength: 3000,
                        textCapitalization: TextCapitalization.sentences,
                        decoration: InputDecoration(
                          hintText: replying == null
                              ? 'Add a comment...'
                              : 'Reply to ${replying.authorName}...',
                          counterText: '',
                          isDense: true,
                          filled: true,
                          fillColor: AppColors.surfaceElevated,
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 12),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(26),
                            borderSide:
                                const BorderSide(color: AppColors.border),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(26),
                            borderSide:
                                const BorderSide(color: AppColors.border),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(26),
                            borderSide:
                                const BorderSide(color: AppColors.accent),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    _sending
                        ? const Padding(
                            padding: EdgeInsets.all(12),
                            child: SizedBox(
                              width: 22,
                              height: 22,
                              child:
                                  CircularProgressIndicator(strokeWidth: 2.5),
                            ),
                          )
                        : ValueListenableBuilder<TextEditingValue>(
                            valueListenable: _input,
                            builder: (_, v, __) => IconButton(
                              tooltip: 'Post comment',
                              onPressed:
                                  v.text.trim().isEmpty ? null : _send,
                              icon: Icon(
                                Icons.send_rounded,
                                color: v.text.trim().isEmpty
                                    ? AppColors.textMuted
                                    : AppColors.accent,
                              ),
                            ),
                          ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Pinned at the top of a solved thread.
class _VerifiedAnswerCard extends StatelessWidget {
  final VoltComment comment;
  const _VerifiedAnswerCard({required this.comment});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.accent, width: 2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: AppColors.accent,
              borderRadius: BorderRadius.circular(20),
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.check_circle_rounded,
                    color: AppColors.background, size: 18),
                SizedBox(width: 6),
                Text(
                  'Verified Answer',
                  style: TextStyle(
                    color: AppColors.background,
                    fontWeight: FontWeight.w800,
                    fontSize: 14,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Text(comment.body, style: Theme.of(context).textTheme.bodyLarge),
          const SizedBox(height: 10),
          Row(
            children: [
              UserAvatar(
                name: comment.authorName,
                url: comment.avatarUrl,
                userId: comment.authorId,
                radius: 12,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  comment.authorName,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontWeight: FontWeight.w700, fontSize: 13),
                ),
              ),
              if (comment.authorIsVerifiedPro) ...[
                const SizedBox(width: 4),
                const VerifiedBadge(size: 14),
              ],
              if ((comment.authorProfessionalTitle ?? '').isNotEmpty) ...[
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    comment.authorProfessionalTitle!,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: AppColors.blue,
                        fontSize: 12,
                        fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

/// One comment plus its tree of replies.
class _CNode {
  final VoltComment c;
  final List<_CNode> kids = [];

  /// Set on flattened replies that answer another reply (not the top
  /// comment), so the body can start with "@name" like YouTube.
  final String? replyingTo;
  _CNode(this.c, {this.replyingTo});

  /// This comment and everything below it.
  int get total => 1 + kids.fold<int>(0, (a, k) => a + k.total);

  /// Replies below this comment, at any depth.
  int get replyCount => total - 1;

  /// Every descendant as a flat, childless list (oldest first). Replies to
  /// replies remember who they answered.
  List<_CNode> flatDescendants() {
    final out = <_CNode>[];
    void walk(_CNode n, {required bool isRoot}) {
      for (final k in n.kids) {
        out.add(_CNode(k.c, replyingTo: isRoot ? null : n.c.authorName));
        walk(k, isRoot: false);
      }
    }

    walk(this, isRoot: true);
    out.sort((a, b) => a.c.createdAt.compareTo(b.c.createdAt));
    return out;
  }
}

/// YouTube-style thread: a top-level comment, then ONE level of replies
/// behind a "N replies" toggle. Replies to replies stay at that same indent
/// and start with "@name", so the layout never drifts off the right edge
/// however deep the conversation goes.
class _CommentThread extends StatefulWidget {
  final _CNode node;
  final int depth; // kept for call-site compatibility; only 0 is used
  final bool canAccept;
  final ValueChanged<VoltComment> onReply;
  final ValueChanged<VoltComment> onAccept;
  final void Function(VoltComment, String) onMenu;

  const _CommentThread({
    required this.node,
    required this.depth,
    required this.canAccept,
    required this.onReply,
    required this.onAccept,
    required this.onMenu,
  });

  @override
  State<_CommentThread> createState() => _CommentThreadState();
}

class _CommentThreadState extends State<_CommentThread> {
  static const double _rootAvatar = 40;
  static const double _replyAvatar = 28;
  static const double _gap = 10;

  bool? _open; // null = decide automatically

  @override
  Widget build(BuildContext context) {
    final node = widget.node;
    final replies = node.flatDescendants();
    // Open by default if the accepted answer is hidden inside, otherwise
    // collapsed like YouTube.
    final open =
        _open ?? replies.any((r) => r.c.isAcceptedAnswer);

    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _row(node, _rootAvatar),
          if (replies.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(left: _rootAvatar + _gap - 8),
              child: TextButton.icon(
                onPressed: () => setState(() => _open = !open),
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.accent,
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                icon: Icon(
                  open
                      ? Icons.keyboard_arrow_up_rounded
                      : Icons.keyboard_arrow_down_rounded,
                  size: 20,
                ),
                label: Text(
                  '${replies.length} ${replies.length == 1 ? 'reply' : 'replies'}',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ),
          if (open && replies.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(left: _rootAvatar + _gap, top: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final r in replies)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: _row(r, _replyAvatar),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _row(_CNode n, double avatar) {
    final c = n.c;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        UserAvatar(
          name: c.authorName,
          url: c.avatarUrl,
          radius: avatar / 2,
          anonymous: c.authorId == null,
          userId: c.authorId,
        ),
        const SizedBox(width: _gap),
        Expanded(
          child: _CommentBody(
            comment: c,
            replyingTo: n.replyingTo,
            canAccept: widget.canAccept,
            onReply: () {
              setState(() => _open = true);
              widget.onReply(c);
            },
            onAccept: () => widget.onAccept(c),
            onMenu: (a) => widget.onMenu(c, a),
          ),
        ),
      ],
    );
  }
}

class _CommentBody extends StatelessWidget {
  final VoltComment comment;
  final String? replyingTo;
  final bool canAccept;
  final VoidCallback onReply;
  final VoidCallback onAccept;
  final ValueChanged<String> onMenu;

  const _CommentBody({
    required this.comment,
    this.replyingTo,
    required this.canAccept,
    required this.onReply,
    required this.onAccept,
    required this.onMenu,
  });

  @override
  Widget build(BuildContext context) {
    final c = comment;
    final accepted = c.isAcceptedAnswer;
    final title = c.authorProfessionalTitle ?? '';
    final bodyStyle = Theme.of(context).textTheme.bodyLarge;

    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 6,
                    runSpacing: 2,
                    children: [
                      Text(c.authorName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontWeight: FontWeight.w800, fontSize: 14.5)),
                      if (c.authorIsVerifiedPro) const VerifiedBadge(size: 14),
                      if (c.isPostAuthor)
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 1),
                          decoration: BoxDecoration(
                            color: AppColors.surfaceHighest,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: const Text(
                            'Author',
                            style: TextStyle(
                              color: AppColors.textSecondary,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      Text(timeAgo(c.createdAt),
                          style: const TextStyle(
                              color: AppColors.textMuted, fontSize: 12)),
                    ],
                  ),
                  if (title.isNotEmpty)
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: AppColors.textMuted, fontSize: 12),
                    ),
                ],
              ),
            ),
            PopupMenuButton<String>(
              tooltip: 'More',
              padding: EdgeInsets.zero,
              iconSize: 20,
              constraints: const BoxConstraints(minWidth: 34, minHeight: 30),
              icon: const Icon(Icons.more_vert_rounded,
                  color: AppColors.textSecondary),
              color: AppColors.surfaceElevated,
              onSelected: onMenu,
              itemBuilder: (_) => [
                if (c.isMine)
                  const PopupMenuItem(
                      value: 'delete', child: Text('Delete comment'))
                else ...const [
                  PopupMenuItem(value: 'report', child: Text('Report comment')),
                  PopupMenuItem(value: 'block', child: Text('Block user')),
                ],
              ],
            ),
          ],
        ),
        const SizedBox(height: 2),
        Text.rich(
          TextSpan(children: [
            if (replyingTo != null)
              TextSpan(
                text: '@$replyingTo ',
                style: const TextStyle(
                    color: AppColors.blue, fontWeight: FontWeight.w600),
              ),
            TextSpan(text: c.body),
          ]),
          style: bodyStyle,
        ),
        const SizedBox(height: 2),
        // Wrap (not Row + Spacer): on a narrow width "Accept Answer" drops
        // to the next line instead of overflowing the screen.
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 0,
          children: [
            InkWell(
              onTap: onReply,
              borderRadius: BorderRadius.circular(6),
              child: const Padding(
                padding: EdgeInsets.symmetric(vertical: 8, horizontal: 2),
                child: Text(
                  'Reply',
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                  ),
                ),
              ),
            ),
            if (accepted)
              const TagPill(
                label: 'Verified',
                icon: Icons.check_circle_rounded,
                color: AppColors.background,
                background: AppColors.accent,
              ),
            if (canAccept)
              InkWell(
                onTap: onAccept,
                borderRadius: BorderRadius.circular(6),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        accepted
                            ? Icons.remove_done_rounded
                            : Icons.check_circle_outline_rounded,
                        size: 17,
                        color: AppColors.accent,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        accepted ? 'Remove' : 'Accept Answer',
                        style: const TextStyle(
                          color: AppColors.accent,
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ],
    );

    if (!accepted) return body;
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 4, 0),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.accent, width: 2),
      ),
      child: body,
    );
  }
}
