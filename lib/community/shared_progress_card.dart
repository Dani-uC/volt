import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';

/// "Completed a lesson / finished a module / finished a course" card. Shown
/// inside a post and as the preview in the composer.
class SharedProgressCard extends StatelessWidget {
  const SharedProgressCard({
    super.key,
    required this.kind,
    required this.title,
    this.subtitle,
  });

  /// 'lesson' | 'module' | 'course'
  final String kind;
  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final IconData icon;
    final String label;
    switch (kind) {
      case 'module':
        icon = Icons.view_module_rounded;
        label = 'FINISHED A MODULE';
      case 'course':
        icon = Icons.school_rounded;
        label = 'FINISHED A COURSE';
      default:
        icon = Icons.bolt_rounded;
        label = 'COMPLETED A LESSON';
    }
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 12, 14, 12),
      decoration: BoxDecoration(
        color: AppColors.accent,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: const BoxDecoration(
              color: AppColors.background,
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: AppColors.accent, size: 24),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    color: AppColors.background.withValues(alpha: 0.72),
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.8,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AppColors.background,
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    height: 1.2,
                  ),
                ),
                if ((subtitle ?? '').isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: AppColors.background.withValues(alpha: 0.72),
                      fontSize: 12,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          const Icon(
            Icons.check_circle_rounded,
            color: AppColors.background,
            size: 22,
          ),
        ],
      ),
    );
  }
}
