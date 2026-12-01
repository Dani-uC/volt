import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';
import 'lesson_ui.dart';

/// Shape of the picture window in a lesson step (width / height). The crop
/// editor in the step editor cuts uploads to exactly this shape, so a cropped
/// picture fills the window with nothing cut off or left empty.
const double kLessonImageAspect = 16 / 10;

/// A picture inside a lesson step: fills its window edge to edge (no border,
/// no padding) and is not zoomable. Used by the player and the admin preview.
class LessonImage extends StatelessWidget {
  const LessonImage({super.key, required this.url, this.caption = ''});

  final String url;
  final String caption;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: AspectRatio(
            aspectRatio: kLessonImageAspect,
            child: ColoredBox(
              color: LessonColors.panel,
              child: CachedNetworkImage(
                imageUrl: url,
                // Cropped uploads already have this exact shape, so cover
                // shows them whole; older uploads are centre-cropped to fit.
                fit: BoxFit.cover,
                width: double.infinity,
                height: double.infinity,
                placeholder: (_, __) =>
                    const Center(child: CircularProgressIndicator()),
                errorWidget: (_, __, ___) => const Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.broken_image_outlined,
                          color: AppColors.textMuted),
                      SizedBox(height: 6),
                      Text(
                        'Picture unavailable',
                        style: TextStyle(
                          color: AppColors.textMuted,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        if (caption.trim().isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            caption,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 12.5,
              height: 1.4,
            ),
          ),
        ],
      ],
    );
  }
}
