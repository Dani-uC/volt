import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';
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
    final bodyText = stripSharedCircuitMarker(post.body);
    final headline = (post.authorIsVerifiedPro &&
            (post.authorProfessionalTitle ?? '').isNotEmpty)
        ? post.authorProfessionalTitle!
        : (post.courseTitle.isNotEmpty ? post.courseTitle : '');

    // LinkedIn-style: a flat, full-width post on the surface colour. The
    // feed separates posts with a band of the page background.
    return Material(
      color: AppColors.surface,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // ---- author row + menu ----------------------------
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 4, 0),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    UserAvatar(
                      name: post.authorName,
                      url: post.avatarUrl,
                      anonymous: post.isAnonymous,
                      userId: post.authorId,
                      radius: 24,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 2),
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
                                      fontSize: 15,
                                    ),
                                  ),
                                ),
                                if (post.authorIsVerifiedPro) ...[
                                  const SizedBox(width: 5),
                                  const VerifiedBadge(),
                                ],
                              ],
                            ),
                            if (headline.isNotEmpty)
                              Text(
                                headline,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: AppColors.textMuted,
                                  fontSize: 12.5,
                                ),
                              ),
                            Text(
                              timeAgo(post.createdAt),
                              style: const TextStyle(
                                color: AppColors.textMuted,
                                fontSize: 12.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    PopupMenuButton<String>(
                      tooltip: 'More',
                      icon: const Icon(Icons.more_vert_rounded,
                          color: AppColors.textSecondary),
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
              ),
              const SizedBox(height: 10),

              // ---- title + text -----------------------------------
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(post.title, style: theme.textTheme.titleMedium),
                    if (bodyText.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      _ClampedText(
                        text: bodyText,
                        style: theme.textTheme.bodyMedium ??
                            const TextStyle(fontSize: 14),
                        maxLines: 3,
                        full: full,
                      ),
                    ],
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        TagPill(
                          label: post.postType.label,
                          color: AppColors.background,
                          background: AppColors.accent,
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
                            color: AppColors.background,
                            background: AppColors.accent,
                          ),
                      ],
                    ),
                    if (post.shared != null) ...[
                      const SizedBox(height: 10),
                      SharedProgressCard(
                        kind: post.shared!.kind,
                        title: post.shared!.title,
                        subtitle: post.shared!.subtitle,
                      ),
                    ],
                  ],
                ),
              ),

              // ---- media: edge to edge, frame fits the pictures ------
              if (post.mediaUrls.isNotEmpty) ...[
                const SizedBox(height: 10),
                PostImageGallery(
                  urls: post.mediaUrls,
                  crops: post.mediaCrops,
                ),
              ],

              // ---- shared circuit: "Open in VoltSim" under the picture -
              if (sharedCircuitIdIn(post.body) != null)
                Padding(
                  padding: post.mediaUrls.isEmpty
                      ? const EdgeInsets.fromLTRB(16, 10, 16, 0)
                      : EdgeInsets.zero,
                  child: SharedCircuitCard(
                    circuitId: sharedCircuitIdIn(post.body)!,
                    attachedToMedia: post.mediaUrls.isNotEmpty,
                  ),
                ),
              const SizedBox(height: 4),

              // ---- actions ----------------------------------------
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(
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
                    const SizedBox(width: 4),
                    _ActionButton(
                      icon: Icons.chat_bubble_outline_rounded,
                      label: '${post.comments}',
                      tooltip: 'Comments',
                      onTap: onTap,
                    ),
                    const Spacer(),
                    _ActionButton(
                      icon: post.isBookmarked
                          ? Icons.bookmark_rounded
                          : Icons.bookmark_border_rounded,
                      label: '',
                      active: post.isBookmarked,
                      tooltip:
                          post.isBookmarked ? 'Remove from saved' : 'Save',
                      onTap: () => _toggleBookmark(context),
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

/// Body text clamped to [maxLines] with an inline "…more" (LinkedIn style).
/// Tapping the post opens the full thread, so "more" needs no handler.
class _ClampedText extends StatelessWidget {
  final String text;
  final TextStyle style;
  final int maxLines;
  final bool full;

  const _ClampedText({
    required this.text,
    required this.style,
    required this.maxLines,
    required this.full,
  });

  @override
  Widget build(BuildContext context) {
    if (full) return Text(text, style: style);
    return LayoutBuilder(
      builder: (context, box) {
        final tp = TextPainter(
          text: TextSpan(text: text, style: style),
          maxLines: maxLines,
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: box.maxWidth);
        if (!tp.didExceedMaxLines) return Text(text, style: style);

        final more = TextPainter(
          text: TextSpan(text: '…more', style: style),
          textDirection: TextDirection.ltr,
        )..layout();
        final cut = tp
            .getPositionForOffset(
              Offset(
                math.max(0.0, box.maxWidth - more.width - 6),
                math.max(0.0, tp.height - 2),
              ),
            )
            .offset
            .clamp(0, text.length)
            .toInt();
        final head = text.substring(0, cut).trimRight();
        return Text.rich(
          TextSpan(
            style: style,
            children: [
              TextSpan(text: head),
              TextSpan(
                text: '…more',
                style: style.copyWith(color: AppColors.textMuted),
              ),
            ],
          ),
          maxLines: maxLines,
          overflow: TextOverflow.clip,
        );
      },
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
        borderRadius: BorderRadius.circular(24),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 24, color: color),
              if (label.isNotEmpty) ...[
                const SizedBox(width: 7),
                Text(label,
                    style: TextStyle(
                        color: color,
                        fontWeight: FontWeight.w700,
                        fontSize: 14)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Edge-to-edge picture block laid out like LinkedIn's feed:
///  * 1 picture  -> full width at the picture's own shape (clamped between
///                  3:4 portrait and 1.91:1 landscape); an author crop is
///                  shown as chosen;
///  * 2 pictures -> landscape first picture: stacked; otherwise side by side;
///  * 3 pictures -> one large + two small (large on top for landscape,
///                  on the left for portrait);
///  * 4+         -> one large + three small, the last tile shows "+N".
/// The first picture's shape decides the orientation, as on LinkedIn.
/// Tapping any tile opens the FULL, uncropped pictures in a zoomable viewer.
class PostImageGallery extends StatefulWidget {
  final List<String> urls;
  final List<PostCrop?> crops;
  const PostImageGallery({
    super.key,
    required this.urls,
    this.crops = const [],
  });

  static const double _gap = 2;
  static const double _minAspect = 0.75; // 3:4 portrait
  static const double _maxAspect = 1.91; // wide landscape

  /// Picture shapes (width / height) already measured, shared by every card
  /// so scrolling a post back into view never re-jumps its size.
  static final Map<String, double> aspects = {};

  @override
  State<PostImageGallery> createState() => _PostImageGalleryState();
}

class _PostImageGalleryState extends State<PostImageGallery> {
  ImageStream? _stream;
  ImageStreamListener? _listener;

  List<String> get _display => widget.urls;

  PostCrop? _crop(int i) => i < widget.crops.length ? widget.crops[i] : null;

  @override
  void initState() {
    super.initState();
    _measureFirst();
  }

  @override
  void didUpdateWidget(covariant PostImageGallery old) {
    super.didUpdateWidget(old);
    if (old.urls.firstOrNull != widget.urls.firstOrNull) _measureFirst();
  }

  /// The first picture's shape picks the multi-picture layout.
  void _measureFirst() {
    _detach();
    if (widget.urls.length < 2 || _crop(0) != null) return;
    final url = widget.urls.first;
    if (PostImageGallery.aspects.containsKey(url)) return;
    final stream =
        CachedNetworkImageProvider(url).resolve(ImageConfiguration.empty);
    final listener = ImageStreamListener((info, _) {
      final h = info.image.height;
      if (h <= 0) return;
      PostImageGallery.aspects[url] = info.image.width / h;
      if (mounted) setState(() {});
    }, onError: (_, __) {});
    stream.addListener(listener);
    _stream = stream;
    _listener = listener;
  }

  void _detach() {
    final l = _listener;
    if (l != null) _stream?.removeListener(l);
    _stream = null;
    _listener = null;
  }

  @override
  void dispose() {
    _detach();
    super.dispose();
  }

  double? get _firstAspect {
    final c = _crop(0);
    if (c != null) return (c.w * c.ar) / c.h;
    return PostImageGallery.aspects[widget.urls.first];
  }

  void _open(BuildContext context, int index) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => _FullScreenImages(urls: _display, initial: index),
      ),
    );
  }

  Widget _tile(BuildContext context, int i, double w, double h,
      {int moreCount = 0}) {
    return GestureDetector(
      onTap: () => _open(context, i),
      child: SizedBox(
        width: w,
        height: h,
        child: Stack(
          fit: StackFit.expand,
          children: [
            _CoverPicture(
              url: _display[i],
              crop: _crop(i),
              width: w,
              height: h,
            ),
            if (moreCount > 0)
              Container(
                color: Colors.black54,
                alignment: Alignment.center,
                child: Text(
                  '+$moreCount',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 26,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.urls.isEmpty) return const SizedBox.shrink();
    const gap = PostImageGallery._gap;
    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth;
        final count = widget.urls.length;

        // ---- one picture: as big as its own shape allows -------------
        if (count == 1) {
          final c = _crop(0);
          if (c != null) {
            final a = ((c.w * c.ar) / c.h).clamp(
                PostImageGallery._minAspect, PostImageGallery._maxAspect);
            return _tile(context, 0, w, w / a);
          }
          return GestureDetector(
            onTap: () => _open(context, 0),
            child: _AdaptivePicture(url: _display[0], width: w),
          );
        }

        // Unknown shape yet: treat as landscape (the commonest photo).
        final landscape = (_firstAspect ?? 4 / 3) >= 1.0;

        // ---- two pictures ------------------------------------------
        if (count == 2) {
          if (landscape) {
            final h = w / 1.91 * 1.1;
            return Column(children: [
              _tile(context, 0, w, h),
              const SizedBox(height: gap),
              _tile(context, 1, w, h),
            ]);
          }
          final cw = (w - gap) / 2;
          final h = cw / 0.8;
          return Row(children: [
            _tile(context, 0, cw, h),
            const SizedBox(width: gap),
            _tile(context, 1, cw, h),
          ]);
        }

        // ---- three or more: one large + a strip of small -----------
        final small = math.min(count - 1, 3);
        final more = count - 1 - small;

        if (landscape) {
          final bigH = w * 9 / 16;
          final sw = (w - gap * (small - 1)) / small;
          final sh = small == 2 ? sw * 0.75 : sw;
          return Column(children: [
            _tile(context, 0, w, bigH),
            const SizedBox(height: gap),
            Row(children: [
              for (var i = 0; i < small; i++) ...[
                if (i > 0) const SizedBox(width: gap),
                _tile(context, i + 1, sw, sh,
                    moreCount: i == small - 1 ? more : 0),
              ],
            ]),
          ]);
        }

        final totalH = w / 0.9;
        final bigW = (w - gap) * 2 / 3;
        final sw = w - gap - bigW;
        final sh = (totalH - gap * (small - 1)) / small;
        return Row(children: [
          _tile(context, 0, bigW, totalH),
          const SizedBox(width: gap),
          Column(children: [
            for (var i = 0; i < small; i++) ...[
              if (i > 0) const SizedBox(height: gap),
              _tile(context, i + 1, sw, sh,
                  moreCount: i == small - 1 ? more : 0),
            ],
          ]),
        ]);
      },
    );
  }
}

Widget _greyBox(double w, double h, {bool broken = false}) => Container(
      width: w,
      height: h,
      color: AppColors.surfaceHighest,
      child: broken
          ? const Icon(Icons.broken_image_outlined, color: AppColors.textMuted)
          : null,
    );

/// A [width] x [height] window onto a picture. With a [crop] the chosen part
/// of the picture is scaled to cover the window (placed from the stored
/// fractions, no need to load the image first); otherwise the picture simply
/// covers the window.
class _CoverPicture extends StatelessWidget {
  final String url;
  final PostCrop? crop;
  final double width;
  final double height;
  const _CoverPicture({
    required this.url,
    required this.crop,
    required this.width,
    required this.height,
  });

  @override
  Widget build(BuildContext context) {
    final c = crop;
    if (c == null) {
      return CachedNetworkImage(
        imageUrl: url,
        width: width,
        height: height,
        fit: BoxFit.cover,
        placeholder: (_, __) => _greyBox(width, height),
        errorWidget: (_, __, ___) => _greyBox(width, height, broken: true),
      );
    }
    // Full-picture width F so the crop region covers the whole window.
    final fullW = math.max(width / c.w, height * c.ar / c.h);
    final fullH = fullW / c.ar;
    final left = -(c.x * fullW) - ((c.w * fullW - width) / 2);
    final top = -(c.y * fullH) - ((c.h * fullH - height) / 2);
    return SizedBox(
      width: width,
      height: height,
      child: ClipRect(
        child: Stack(
          clipBehavior: Clip.hardEdge,
          children: [
            Positioned(
              left: left,
              top: top,
              width: fullW,
              height: fullH,
              child: CachedNetworkImage(
                imageUrl: url,
                fit: BoxFit.fill,
                placeholder: (_, __) => _greyBox(fullW, fullH),
                errorWidget: (_, __, ___) => _greyBox(fullW, fullH, broken: true),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A single, uncropped picture: reads the image's own shape and sizes the
/// frame to fit it (clamped so a very tall or very wide image stays tidy).
class _AdaptivePicture extends StatefulWidget {
  final String url;
  final double width;
  const _AdaptivePicture({required this.url, required this.width});

  @override
  State<_AdaptivePicture> createState() => _AdaptivePictureState();
}

class _AdaptivePictureState extends State<_AdaptivePicture> {
  static Map<String, double> get _aspects => PostImageGallery.aspects;

  double? _aspect;
  ImageStream? _stream;
  ImageStreamListener? _listener;

  @override
  void initState() {
    super.initState();
    _aspect = _aspects[widget.url];
    if (_aspect == null) _resolve();
  }

  void _resolve() {
    final stream = CachedNetworkImageProvider(widget.url)
        .resolve(ImageConfiguration.empty);
    final listener = ImageStreamListener((info, _) {
      final h = info.image.height;
      if (h <= 0) return;
      final a = info.image.width / h;
      _aspects[widget.url] = a;
      if (mounted) setState(() => _aspect = a);
    }, onError: (_, __) {});
    stream.addListener(listener);
    _stream = stream;
    _listener = listener;
  }

  @override
  void dispose() {
    final l = _listener;
    if (l != null) _stream?.removeListener(l);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final a = (_aspect ?? 4 / 3)
        .clamp(PostImageGallery._minAspect, PostImageGallery._maxAspect);
    final h = widget.width / a;
    return AnimatedSize(
      duration: const Duration(milliseconds: 150),
      alignment: Alignment.topCenter,
      child: SizedBox(
        width: widget.width,
        height: h,
        child: CachedNetworkImage(
          imageUrl: widget.url,
          width: widget.width,
          height: h,
          fit: BoxFit.cover,
          placeholder: (_, __) => _greyBox(widget.width, h),
          errorWidget: (_, __, ___) => _greyBox(widget.width, h, broken: true),
        ),
      ),
    );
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
