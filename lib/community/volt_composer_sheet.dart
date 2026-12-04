import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';
import 'community_constants.dart';
import 'community_models.dart';
import 'community_repository.dart';
import 'community_widgets.dart';
import 'image_tools.dart';
import 'post_image_crop_screen.dart';
import 'shared_progress_card.dart';
import 'shared_circuit.dart';

/// Bottom sheet to write a post. Pre-fill [initialSpace] / [initialLessonId]
/// to open it already tagged (used by "Ask in Community" on a lesson).
/// Resolves to true when a post was created.
class VoltComposerSheet extends StatefulWidget {
  final CourseSpace? initialSpace;
  final int? initialLessonId;
  final PostType initialType;

  /// Set to start a "share my progress" post (lesson, module or course).
  final ShareDraft? share;
  /// A circuit already uploaded with `SharedCircuits.share`; the post carries
  /// it as an "Open in VoltSim" card.
  final String? sharedCircuitId;
  final String initialTitle;
  final String initialBody;

  /// Pictures to start with (already compressed), e.g. a cropped picture of
  /// the VoltSim canvas.
  final List<Uint8List> initialImages;

  const VoltComposerSheet({
    super.key,
    this.initialSpace,
    this.initialLessonId,
    this.initialType = PostType.question,
    this.share,
    this.sharedCircuitId,
    this.initialTitle = '',
    this.initialBody = '',
    this.initialImages = const [],
  });

  static Future<bool> show(
    BuildContext context, {
    CourseSpace? space,
    int? lessonId,
    PostType type = PostType.question,
    ShareDraft? share,
    String? sharedCircuitId,
    String initialTitle = '',
    String initialBody = '',
    List<Uint8List> initialImages = const [],
  }) async {
    final created = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => VoltComposerSheet(
        initialSpace: space,
        initialLessonId: lessonId,
        initialType: type,
        share: share,
        sharedCircuitId: sharedCircuitId,
        initialTitle: initialTitle,
        initialBody: initialBody,
        initialImages: initialImages,
      ),
    );
    return created == true;
  }

  @override
  State<VoltComposerSheet> createState() => _VoltComposerSheetState();
}

class _VoltComposerSheetState extends State<VoltComposerSheet> {
  final _title = TextEditingController();
  final _body = TextEditingController();

  List<CourseSpace> _spaces = [];
  List<SpaceLesson> _lessons = [];
  CourseSpace? _space;
  int? _lessonId;
  late PostType _type = widget.share != null
      ? PostType.milestone
      : widget.initialType == PostType.milestone
      ? PostType.discussion
      : widget.initialType;
  bool _anonymous = false;
  final List<Uint8List> _images = [];
  final List<PostCrop?> _crops = []; // one per image; null = centre
  bool _loadingSpaces = true;
  bool _compressing = false;
  bool _posting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final share = widget.share;
    if (share != null) {
      _title.text = share.suggestedTitle;
      _body.text = share.suggestedBody;
    } else {
      _title.text = widget.initialTitle;
      _body.text = widget.initialBody;
    }
    for (final im in widget.initialImages.take(kMaxPostImages)) {
      _images.add(im);
      _crops.add(null);
    }
    _loadSpaces();
  }

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  Future<void> _loadSpaces() async {
    try {
      final spaces = await CommunityRepository.fetchSpaces();
      if (!mounted) return;
      CourseSpace? chosen;
      final want = widget.initialSpace?.id;
      for (final s in spaces) {
        if (s.id == want) chosen = s;
      }
      chosen ??= spaces.where((s) => s.enrolled).firstOrNull ??
          spaces.firstOrNull;
      setState(() {
        _spaces = spaces;
        _space = chosen;
        _loadingSpaces = false;
      });
      if (chosen != null) {
        await _loadLessons(chosen, keepLesson: widget.initialLessonId);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loadingSpaces = false;
          _error = friendlyError(e);
        });
      }
    }
  }

  Future<void> _loadLessons(CourseSpace space, {int? keepLesson}) async {
    try {
      final lessons = await CommunityRepository.fetchCourseLessons(space.courseId);
      if (!mounted || _space?.id != space.id) return;
      setState(() {
        _lessons = lessons;
        _lessonId = lessons.any((l) => l.id == keepLesson) ? keepLesson : null;
      });
    } catch (_) {
      if (mounted) setState(() => _lessons = []);
    }
  }

  Future<void> _pickSpace() async {
    final r = await showPickerSheet<String>(
      context,
      title: 'Course space',
      selected: _space?.id,
      options: [for (final s in _spaces) (s.name, s.id)],
    );
    if (r == null) return;
    final space = _spaces.firstWhere((s) => s.id == r.value);
    setState(() {
      _space = space;
      _lessonId = null;
      _lessons = [];
    });
    await _loadLessons(space);
  }

  Future<void> _pickLesson() async {
    final r = await showPickerSheet<int?>(
      context,
      title: 'Tag a lesson',
      selected: _lessonId,
      options: [
        ('No specific lesson', null),
        for (final l in _lessons) (l.title, l.id),
      ],
    );
    if (r != null) setState(() => _lessonId = r.value);
  }

  Future<void> _addImage() async {
    if (_images.length >= kMaxPostImages || _compressing) return;
    try {
      final raw = await pickRawImage();
      if (raw == null) return;
      setState(() => _compressing = true);
      final small = await compressImage(raw);
      if (!mounted) return;
      setState(() {
        _images.add(small);
        _crops.add(null);
        _compressing = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _compressing = false);
      showSnack(context, friendlyError(e));
    }
  }

  /// Opens the crop editor for photo [i]. The photo itself is kept whole.
  Future<void> _editCrop(int i) async {
    final res = await Navigator.of(context).push<PostCrop>(
      MaterialPageRoute<PostCrop>(
        fullscreenDialog: true,
        builder: (_) => PostImageCropScreen(bytes: _images[i], initial: _crops[i]),
      ),
    );
    if (res != null && mounted && i < _crops.length) {
      setState(() => _crops[i] = res);
    }
  }

  bool get _canPost =>
      !_posting &&
      !_compressing &&
      _space != null &&
      _title.text.trim().length >= 3;

  Future<void> _submit() async {
    if (!_canPost) return;
    final space = _space!;
    setState(() {
      _posting = true;
      _error = null;
    });
    try {
      final urls = await Future.wait([
        for (final bytes in _images) CommunityRepository.uploadPostImage(bytes),
      ]);
      String? lessonTitle;
      for (final l in _lessons) {
        if (l.id == _lessonId) lessonTitle = l.title;
      }
      final result = await CommunityRepository.createPost(
        space: space,
        lessonId: _lessonId,
        lessonTitle: lessonTitle,
        type: _type,
        title: _title.text.trim(),
        body: widget.sharedCircuitId == null
            ? _body.text.trim()
            : withSharedCircuitMarker(_body.text, widget.sharedCircuitId!),
        mediaUrls: urls,
        anonymous: _anonymous,
      );
      // Crops and the shared lesson/module/course ride along as a second step.
      final extrasOk = await CommunityRepository.savePostExtras(
        result.postId,
        crops: _crops,
        share: widget.share,
      );
      if (!mounted) return;
      // Posted, or accepted into the review queue: either way tell the author.
      showSnack(
        context,
        extrasOk
            ? result.message
            : '${result.message} (The crop or shared card could not be attached.)',
      );
      Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _posting = false;
          _error = friendlyError(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.of(context).viewInsets.bottom;
    String lessonLabel = 'No specific lesson';
    for (final l in _lessons) {
      if (l.id == _lessonId) lessonLabel = l.title;
    }

    return Padding(
      padding: EdgeInsets.only(bottom: inset),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.border,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: Text(
                      widget.share != null ? 'Share your progress' : 'New post',
                      style: Theme.of(context).textTheme.titleLarge),
                ),
                IconButton(
                  tooltip: 'Close',
                  icon: const Icon(Icons.close_rounded),
                  onPressed: _posting ? null : () => Navigator.of(context).pop(false),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (_loadingSpaces)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Center(child: CircularProgressIndicator()),
              )
            else ...[
              PickerField(
                label: 'COURSE SPACE',
                value: _space?.name ?? 'No course available',
                onTap: _spaces.length > 1 ? _pickSpace : null,
              ),
              const SizedBox(height: 10),
              PickerField(
                label: 'LESSON (OPTIONAL)',
                value: lessonLabel,
                onTap: _lessons.isEmpty ? null : _pickLesson,
              ),
              const SizedBox(height: 14),
              if (widget.share != null) ...[
                SharedProgressCard(
                  kind: widget.share!.kind,
                  title: widget.share!.title,
                  subtitle: widget.share!.subtitle,
                ),
                const SizedBox(height: 14),
              ],
              if (widget.share == null)
              Wrap(
                spacing: 8,
                children: [
                  for (final t in const [
                    PostType.question,
                    PostType.discussion,
                    PostType.note,
                  ])
                    ChoiceChip(
                      label: Text(t.label),
                      selected: _type == t,
                      onSelected: (_) => setState(() => _type = t),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _title,
                maxLength: 140,
                textCapitalization: TextCapitalization.sentences,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: _type == PostType.question
                      ? 'What do you want to know?'
                      : 'Title',
                  counterText: '',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _body,
                minLines: 4,
                maxLines: 9,
                maxLength: 5000,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  hintText: 'Add details, circuit values, what you tried...',
                  counterText: '',
                ),
              ),
              const SizedBox(height: 12),

              // ---- images ---------------------------------------
              SizedBox(
                height: 84,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    for (var i = 0; i < _images.length; i++)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: _Thumb(
                          bytes: _images[i],
                          cropped: _crops[i] != null,
                          onCrop: () => _editCrop(i),
                          onRemove: () => setState(() {
                            _images.removeAt(i);
                            _crops.removeAt(i);
                          }),
                        ),
                      ),
                    if (_images.length < kMaxPostImages)
                      InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: _compressing ? null : _addImage,
                        child: Container(
                          width: 84,
                          height: 84,
                          decoration: panelDecoration(radius: 14),
                          child: _compressing
                              ? const Center(
                                  child: SizedBox(
                                    width: 22,
                                    height: 22,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2.5),
                                  ),
                                )
                              : const Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(Icons.add_photo_alternate_outlined,
                                        color: AppColors.textSecondary),
                                    SizedBox(height: 4),
                                    Text('Photo',
                                        style: TextStyle(
                                            fontSize: 12,
                                            color: AppColors.textSecondary)),
                                  ],
                                ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Tap a photo to choose the part shown in the feed. Everyone can still open the full picture.',
                style: Theme.of(context).textTheme.labelSmall,
              ),
              const SizedBox(height: 8),

              // ---- anonymous ------------------------------------
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _anonymous,
                onChanged: (v) => setState(() => _anonymous = v),
                title: const Text('Post anonymously',
                    style: TextStyle(fontWeight: FontWeight.w700)),
                subtitle: const Text(
                    'Other students see "Anonymous Student". Moderators can still act on reports.'),
              ),
              if (_error != null) ...[
                const SizedBox(height: 4),
                Text(_error!,
                    style: const TextStyle(color: AppColors.danger)),
              ],
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: _posting
                    ? const SizedBox(
                        height: 52,
                        child: Center(child: CircularProgressIndicator()),
                      )
                    : VoltButton(
                        label: 'Post',
                        icon: Icons.send_rounded,
                        onPressed: _canPost ? _submit : null,
                      ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Thumb extends StatelessWidget {
  final Uint8List bytes;
  final bool cropped;
  final VoidCallback onCrop;
  final VoidCallback onRemove;
  const _Thumb({
    required this.bytes,
    required this.cropped,
    required this.onCrop,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        GestureDetector(
          onTap: onCrop,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: Image.memory(bytes, width: 84, height: 84, fit: BoxFit.cover),
          ),
        ),
        Positioned(
          top: 2,
          right: 2,
          child: GestureDetector(
            onTap: onRemove,
            child: Container(
              padding: const EdgeInsets.all(3),
              decoration: const BoxDecoration(
                color: Colors.black54,
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.close_rounded,
                  size: 14, color: Colors.white),
            ),
          ),
        ),
        Positioned(
          right: 4,
          bottom: 4,
          child: IgnorePointer(
            child: Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: cropped ? AppColors.accent : Colors.black54,
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.crop_rounded,
                size: 14,
                color: cropped ? AppColors.background : Colors.white,
              ),
            ),
          ),
        ),
        Positioned(
          left: 6,
          bottom: 4,
          child: IgnorePointer(
            child: Text(
              '${(bytes.length / 1024).round()} KB',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 10,
                fontWeight: FontWeight.w700,
                shadows: [Shadow(blurRadius: 4)],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
