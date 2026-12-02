import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';
import 'community_constants.dart';
import 'community_models.dart';
import 'community_repository.dart';
import 'community_widgets.dart';
import 'shared_progress_card.dart';
import 'shared_circuit.dart';

/// One post in the feed (and the header of a thread).
///
/// Stateless on purpose: the parent owns the [VoltPost] and swaps it through
/// [onChanged], which is how the upvote stays optimistic.
class VoltPostCard extends StatelessWidget {
  final VoltPost post;
  final ValueChanged<VoltPost> onChanged;

  /// Called after the post was deleted or its author was blocked.
  final VoidCallback onRemoved;

  /// Null inside the thread screen (card isn't tappable there).
  final VoidCallback? onTap;

  /// Thread view shows the whole body; the feed clamps it.
  final bool full;

  const VoltPostCard({
    super.key,
    required this.post,
    required this.onChanged,
    required this.onRemoved,
    this.onTap,
    this.full = false,
  });

  Future<void> _toggleUpvote(BuildContext context) async {
    final was = post.hasUpvoted;
    onChanged(post.copyWith(
      hasUpvoted: !was,
      upvotes: math.max(0, post.upvotes + (was ? -1 : 1)),
    ));
    try {
      await CommunityRepository.setUpvote(post.id, on: !was);
    } catch (e) {
      onChanged(post); // roll back
      if (context.mounted) showSnack(context, friendlyError(e));
    }
  }

  Future<void> _toggleBookmark(BuildContext context) async {
    final was = post.isBookmarked;
    onChanged(post.copyWith(isBookmarked: !was));
    try {
      await CommunityRepository.setBookmark(post.id, on: !was);
      if (context.mounted) {
        showSnack(context, was ? 'Removed from saved.' : 'Saved to your bookmarks.');
      }
    } catch (e) {
      onChanged(post); // roll back
      if (context.mounted) showSnack(context, friendlyError(e));
    }
  }

  Future<void> _onMenu(BuildContext context, String action) async {
    switch (action) {
      case 'report':
        await showReportDialog(context,
            targetType: 'post', targetId: post.id);
      case 'block':
        if (!await confirmBlockDialog(context, post.authorName)) return;
        try {
          await CommunityRepository.blockPostAuthor(post.id);
          if (context.mounted) showSnack(context, 'User blocked.');
          onRemoved();
        } catch (e) {
          if (context.mounted) showSnack(context, friendlyError(e));
        }
      case 'delete':
        if (!await confirmDialog(
          context,
          title: 'Delete post?',
          message: 'This removes the post and all its replies.',
          confirmLabel: 'Delete',
          destructive: true,
        )) {
          return;
        }
        try {
          await CommunityRepository.deletePost(post.id);
          onRemoved();
        } catch (e) {
          if (context.mounted) showSnack(context, friendlyError(e));
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      decoration: panelDecoration(radius: 20),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 6, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // ---- author row + menu ------------------------------
                Row(
                  children: [
                    UserAvatar(
                      name: post.authorName,
                      url: post.avatarUrl,
                      anonymous: post.isAnonymous,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  post.authorName,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 14,
                                  ),
                                ),
                              ),
                              if (post.authorIsVerifiedPro) ...[
                                const SizedBox(width: 5),
                                const VerifiedBadge(),
                              ],
                              const SizedBox(width: 8),
                              Text(timeAgo(post.createdAt),
                                  style: theme.textTheme.labelSmall),
                            ],
                          ),
                          if (post.authorIsVerifiedPro &&
                              (post.authorProfessionalTitle ?? '').isNotEmpty)
                            Text(
                              post.authorProfessionalTitle!,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: AppColors.blue,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                        ],
                      ),
                    ),
                    PopupMenuButton<String>(
                      tooltip: 'More',
                      icon: const Icon(Icons.more_horiz_rounded,
                          color: AppColors.textMuted),
                      color: AppColors.surfaceElevated,
                      onSelected: (a) => _onMenu(context, a),
                      itemBuilder: (_) => [
                        if (post.isMine)
                          const PopupMenuItem(
                              value: 'delete', child: Text('Delete post'))
                        else ...const [
                          PopupMenuItem(
                              value: 'report', child: Text('Report')),
                          PopupMenuItem(
                              value: 'block', child: Text('Block user')),
                        ],
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 10),

                // ---- tags -------------------------------------------
                Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      TagPill(
                        label: post.postType.label,
                        color: AppColors.accent,
                        background: AppColors.accentTint,
                      ),
                      if (post.courseTitle.isNotEmpty)
                        TagPill(
                            label: post.courseTitle,
                            icon: Icons.menu_book_rounded),
                      if (post.lessonTitle != null)
                        TagPill(
                            label: post.lessonTitle!,
                            icon: Icons.bolt_rounded),
                      if (post.isPendingReview)
                        const TagPill(
                          label: 'Under review',
                          icon: Icons.hourglass_top_rounded,
                        ),
                      if (post.isCultureAdjacent)
                        const TagPill(
                          label: 'Community & culture',
                          icon: Icons.groups_rounded,
                        ),
                      if (post.isSolved)
                        const TagPill(
                          label: 'Solved',
                          icon: Icons.check_circle_rounded,
                          color: AppColors.accent,
                          background: AppColors.accentTint,
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),

                // ---- content ----------------------------------------
                Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(post.title, style: theme.textTheme.titleMedium),
                      if (stripSharedCircuitMarker(post.body).isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          stripSharedCircuitMarker(post.body),
                          maxLines: full ? null : 4,
                          overflow:
                              full ? TextOverflow.visible : TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium,
                        ),
                      ],
                      if (post.shared != null) ...[
                        const SizedBox(height: 10),
                        SharedProgressCard(
                          kind: post.shared!.kind,
                          title: post.shared!.title,
                          subtitle: post.shared!.subtitle,
                        ),
                      ],
                      if (sharedCircuitIdIn(post.body) != null) ...[
                        const SizedBox(height: 10),
                        SharedCircuitCard(
                          circuitId: sharedCircuitIdIn(post.body)!,
                        ),
                      ],
                      if (post.mediaUrls.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        PostImageGallery(
                          urls: post.mediaUrls,
                          crops: post.mediaCrops,
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 8),

                // ---- actions ----------------------------------------
                Row(
                  children: [
                    _ActionButton(
                      icon: post.hasUpvoted
                          ? Icons.arrow_circle_up_rounded
                          : Icons.arrow_circle_up_outlined,
                      label: '${post.upvotes}',
                      active: post.hasUpvoted,
                      tooltip: post.hasUpvoted ? 'Remove upvote' : 'Upvote',
                      onTap: () => _toggleUpvote(context),
                    ),
                    const SizedBox(width: 6),
                    _ActionButton(
                      icon: Icons.chat_bubble_outline_rounded,
                      label: '${post.comments}',
                      tooltip: 'Replies',
                      onTap: onTap,
                    ),
                    const Spacer(),
                    _ActionButton(
                      icon: post.isBookmarked
                          ? Icons.bookmark_rounded
                          : Icons.bookmark_border_rounded,
                      label: '',
                      active: post.isBookmarked,
                      tooltip: post.isBookmarked ? 'Remove from saved' : 'Save',
                      onTap: () => _toggleBookmark(context),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;
  final String tooltip;
  final VoidCallback? onTap;

  const _ActionButton({
    required this.icon,
    required this.label,
    required this.tooltip,
    this.active = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = active ? AppColors.accent : AppColors.textSecondary;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: active ? AppColors.accentTint : Colors.transparent,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 20, color: color),
              if (label.isNotEmpty) ...[
                const SizedBox(width: 6),
                Text(label,
                    style: TextStyle(
                        color: color,
                        fontWeight: FontWeight.w700,
                        fontSize: 13)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Cached image gallery. One image fills the card, several scroll sideways.
/// Each window is [kPostImageAspect] (4:3) and shows the part the author chose
/// ([crops]); tapping opens the FULL, uncropped picture in a zoomable viewer.
class PostImageGallery extends StatelessWidget {
  final List<String> urls;
  final List<PostCrop?> crops;
  const PostImageGallery({super.key, required this.urls, this.crops = const []});

  void _open(BuildContext context, int index) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => _FullScreenImages(urls: urls, initial: index),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final single = urls.length == 1;
        final tileW =
            single ? box.maxWidth : math.min(box.maxWidth * 0.82, 280.0);
        final tileH = tileW / kPostImageAspect;
        Widget tile(int i) => GestureDetector(
              onTap: () => _open(context, i),
              child: _PostPicture(
                url: urls[i],
                crop: i < crops.length ? crops[i] : null,
                width: tileW,
              ),
            );
        if (single) {
          return SizedBox(width: box.maxWidth, height: tileH, child: tile(0));
        }
        return SizedBox(
          height: tileH,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: urls.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (context, i) => tile(i),
          ),
        );
      },
    );
  }
}

/// One picture window. With a [crop] it shows just that part of the image,
/// placed from the stored fractions (no need to load the image first).
class _PostPicture extends StatelessWidget {
  final String url;
  final PostCrop? crop;
  final double width;
  const _PostPicture({required this.url, required this.crop, required this.width});

  @override
  Widget build(BuildContext context) {
    final height = width / kPostImageAspect;
    Widget grey() => Container(width: width, height: height, color: AppColors.surfaceHighest);
    Widget broken() => Container(
          width: width,
          height: height,
          color: AppColors.surfaceHighest,
          child: const Icon(Icons.broken_image_outlined, color: AppColors.textMuted),
        );
    final c = crop;
    final Widget image;
    if (c == null) {
      image = CachedNetworkImage(
        imageUrl: url,
        width: width,
        height: height,
        fit: BoxFit.cover,
        placeholder: (_, __) => grey(),
        errorWidget: (_, __, ___) => broken(),
      );
    } else {
      // Scale the whole picture so the chosen part fills the window, then
      // slide it into place; everything outside the window is clipped.
      final fullW = width / c.w;
      final fullH = fullW / c.ar;
      image = SizedBox(
        width: width,
        height: height,
        child: Stack(
          clipBehavior: Clip.hardEdge,
          children: [
            Positioned(
              left: -c.x * fullW,
              top: -c.y * fullH,
              width: fullW,
              height: fullH,
              child: CachedNetworkImage(
                imageUrl: url,
                fit: BoxFit.fill,
                placeholder: (_, __) => grey(),
                errorWidget: (_, __, ___) => broken(),
              ),
            ),
          ],
        ),
      );
    }
    return ClipRRect(borderRadius: BorderRadius.circular(14), child: image);
  }
}

class _FullScreenImages extends StatelessWidget {
  final List<String> urls;
  final int initial;
  const _FullScreenImages({required this.urls, required this.initial});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
      ),
      body: PageView.builder(
        controller: PageController(initialPage: initial),
        itemCount: urls.length,
        itemBuilder: (_, i) => InteractiveViewer(
          child: Center(
            child: CachedNetworkImage(
              imageUrl: urls[i],
              fit: BoxFit.contain,
              placeholder: (_, __) =>
                  const Center(child: CircularProgressIndicator()),
              errorWidget: (_, __, ___) => const Icon(
                  Icons.broken_image_outlined,
                  color: Colors.white54),
            ),
          ),
        ),
      ),
    );
  }
}
