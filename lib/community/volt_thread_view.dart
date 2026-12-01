import 'package:material_ui/material_ui.dart';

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

  @override
  void initState() {
    super.initState();
    _post = widget.initialPost;
    _load();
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
          title: 'Delete reply?',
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

  // Flattens the reply tree depth-first: (comment, depth).
  List<(VoltComment, int)> _flatten() {
    final byParent = <String?, List<VoltComment>>{};
    final ids = {for (final c in _comments) c.id};
    for (final c in _comments) {
      // A reply whose parent is gone (deleted/blocked) is shown top-level.
      final key = (c.parentId != null && ids.contains(c.parentId))
          ? c.parentId
          : null;
      byParent.putIfAbsent(key, () => []).add(c);
    }
    final out = <(VoltComment, int)>[];
    void walk(String? parent, int depth) {
      for (final c in byParent[parent] ?? const <VoltComment>[]) {
        out.add((c, depth));
        walk(c.id, depth + 1);
      }
    }

    walk(null, 0);
    return out;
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
    final flat = _flatten();

    return RefreshIndicator(
      onRefresh: () => _load(silent: true),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          if (post.isSolved && accepted != null) ...[
            _VerifiedAnswerCard(comment: accepted),
            const SizedBox(height: 12),
          ],
          VoltPostCard(
            post: post,
            full: true,
            onChanged: (p) => setState(() => _post = p),
            onRemoved: () => Navigator.of(context).pop(),
          ),
          const SizedBox(height: 18),
          Text(
            _comments.isEmpty
                ? 'NO REPLIES YET'
                : '${_comments.length} ${_comments.length == 1 ? 'REPLY' : 'REPLIES'}',
            style: Theme.of(context).textTheme.labelSmall,
          ),
          const SizedBox(height: 10),
          for (final (c, depth) in flat)
            Padding(
              padding: EdgeInsets.only(
                bottom: 10,
                left: 18.0 * (depth > 3 ? 3 : depth),
              ),
              child: _CommentTile(
                comment: c,
                canAccept: _viewer.canAcceptAnswers,
                onReply: () {
                  setState(() => _replyTo = c);
                  _focus.requestFocus();
                },
                onAccept: () => _toggleAccepted(c),
                onMenu: (a) => _commentMenu(c, a),
              ),
            ),
        ],
      ),
    );
  }

  Widget _replyBar() {
    return Material(
      color: AppColors.surface,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_replyTo != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    children: [
                      const Icon(Icons.subdirectory_arrow_right_rounded,
                          size: 16, color: AppColors.textMuted),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'Replying to ${_replyTo!.authorName}',
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ),
                      InkWell(
                        onTap: () => setState(() => _replyTo = null),
                        child: const Padding(
                          padding: EdgeInsets.all(4),
                          child: Icon(Icons.close_rounded, size: 18),
                        ),
                      ),
                    ],
                  ),
                ),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _input,
                      focusNode: _focus,
                      minLines: 1,
                      maxLines: 5,
                      maxLength: 3000,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(
                        hintText: 'Write a reply...',
                        counterText: '',
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  _sending
                      ? const Padding(
                          padding: EdgeInsets.all(12),
                          child: SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(strokeWidth: 2.5),
                          ),
                        )
                      : IconButton(
                          tooltip: 'Send',
                          onPressed: _send,
                          icon: const Icon(Icons.send_rounded,
                              color: AppColors.accent),
                        ),
                ],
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
        color: AppColors.accentTint,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.accent.withValues(alpha: 0.6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.check_circle_rounded,
                  color: AppColors.accent, size: 20),
              SizedBox(width: 8),
              Text(
                'Verified Answer',
                style: TextStyle(
                  color: AppColors.accent,
                  fontWeight: FontWeight.w800,
                  fontSize: 15,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(comment.body, style: Theme.of(context).textTheme.bodyLarge),
          const SizedBox(height: 10),
          Row(
            children: [
              UserAvatar(
                name: comment.authorName,
                url: comment.avatarUrl,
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

class _CommentTile extends StatelessWidget {
  final VoltComment comment;
  final bool canAccept;
  final VoidCallback onReply;
  final VoidCallback onAccept;
  final ValueChanged<String> onMenu;

  const _CommentTile({
    required this.comment,
    required this.canAccept,
    required this.onReply,
    required this.onAccept,
    required this.onMenu,
  });

  @override
  Widget build(BuildContext context) {
    final c = comment;
    final accepted = c.isAcceptedAnswer;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 4, 6),
      decoration: panelDecoration(
        radius: 16,
        color: accepted ? AppColors.accentTint : AppColors.surface,
        borderColor: accepted ? AppColors.accent : AppColors.border,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              UserAvatar(
                name: c.authorName,
                url: c.avatarUrl,
                radius: 13,
                anonymous: c.authorId == null,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 6,
                  children: [
                    Text(c.authorName,
                        style: const TextStyle(
                            fontWeight: FontWeight.w800, fontSize: 13)),
                    if (c.authorIsVerifiedPro) const VerifiedBadge(size: 14),
                    if ((c.authorProfessionalTitle ?? '').isNotEmpty)
                      Text(c.authorProfessionalTitle!,
                          style: const TextStyle(
                              color: AppColors.blue,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600)),
                    if (c.isPostAuthor)
                      const TagPill(label: 'OP', color: AppColors.amber),
                    Text(timeAgo(c.createdAt),
                        style: Theme.of(context).textTheme.labelSmall),
                  ],
                ),
              ),
              PopupMenuButton<String>(
                tooltip: 'More',
                icon: const Icon(Icons.more_horiz_rounded,
                    size: 20, color: AppColors.textMuted),
                color: AppColors.surfaceElevated,
                onSelected: onMenu,
                itemBuilder: (_) => [
                  if (c.isMine)
                    const PopupMenuItem(
                        value: 'delete', child: Text('Delete reply'))
                  else ...const [
                    PopupMenuItem(value: 'report', child: Text('Report')),
                    PopupMenuItem(value: 'block', child: Text('Block user')),
                  ],
                ],
              ),
            ],
          ),
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: Text(c.body, style: Theme.of(context).textTheme.bodyLarge),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              TextButton.icon(
                onPressed: onReply,
                icon: const Icon(Icons.reply_rounded, size: 18),
                label: const Text('Reply'),
              ),
              if (accepted)
                const Padding(
                  padding: EdgeInsets.only(left: 4),
                  child: TagPill(
                    label: 'Verified',
                    icon: Icons.check_circle_rounded,
                    color: AppColors.accent,
                    background: AppColors.accentTint,
                  ),
                ),
              const Spacer(),
              if (canAccept)
                TextButton.icon(
                  onPressed: onAccept,
                  icon: Icon(
                    accepted
                        ? Icons.remove_done_rounded
                        : Icons.check_circle_outline_rounded,
                    size: 18,
                  ),
                  label: Text(accepted ? 'Remove' : 'Accept Answer'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
