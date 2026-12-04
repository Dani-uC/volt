import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';
import 'volt_mascot.dart';

/// The list card used across the app (Learn lessons, Lab circuits, Profile
/// completed lessons): a tonal tile with no border, a leading disc or icon,
/// title + subtitle, an optional small caption, Volt on the right, and a
/// trailing action.
///
///   [leading]  title  [badge]            caption  (Volt)  [trailing]
///              subtitle
class VoltItemCard extends StatelessWidget {
  const VoltItemCard({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.badge,
    this.badgeColor,
    this.caption,
    this.mascot,
    this.trailing,
    this.highlighted = false,
    this.dimmed = false,
    this.subtitleColor,
    this.subtitleBold = false,
    this.onTap,
    this.semanticLabel,
  });

  final String title;
  final String? subtitle;

  /// Usually a [VoltDisc].
  final Widget? leading;

  /// Small tag after the title, e.g. "CLOUD".
  final String? badge;
  final Color? badgeColor;

  /// Short text right before the mascot, e.g. "+40 XP".
  final Widget? caption;

  /// Mood of the mascot on the right; null hides him.
  final VoltEmotion? mascot;

  /// Rightmost widget: an icon, a delete button, ...
  final Widget? trailing;

  /// The "next up" tint.
  final bool highlighted;

  /// Greyed out (locked).
  final bool dimmed;
  final Color? subtitleColor;
  final bool subtitleBold;
  final VoidCallback? onTap;
  final String? semanticLabel;

  /// Mascot size inside the card.
  static const double mascotSize = 40;

  @override
  Widget build(BuildContext context) {
    final tagColor = badgeColor ?? AppColors.accent;
    return Opacity(
      opacity: dimmed ? 0.6 : 1,
      child: Semantics(
        button: onTap != null,
        label: semanticLabel ?? (subtitle == null ? title : '$title, $subtitle'),
        child: Material(
          // "Next up" cards get a solid green outline rather than a faded
          // green fill, so the text and Volt stay easy to read.
          color: AppColors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: highlighted
                ? const BorderSide(color: AppColors.accent, width: 2)
                : BorderSide.none,
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
              child: Row(
                children: [
                  if (leading != null) ...[leading!, const SizedBox(width: 13)],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: dimmed
                                      ? AppColors.textMuted
                                      : AppColors.textPrimary,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  height: 1.25,
                                ),
                              ),
                            ),
                            if (badge != null) ...[
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: tagColor,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  badge!,
                                  style: const TextStyle(
                                    color: AppColors.background,
                                    fontSize: 9,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.6,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        if (subtitle != null) ...[
                          const SizedBox(height: 3),
                          Text(
                            subtitle!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: subtitleColor ?? AppColors.textMuted,
                              fontSize: 11.5,
                              fontWeight: subtitleBold
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (caption != null) ...[const SizedBox(width: 8), caption!],
                  if (mascot != null) ...[
                    const SizedBox(width: 6),
                    SizedBox(
                      width: mascotSize,
                      height: mascotSize,
                      child: VoltMascot(size: mascotSize, emotion: mascot!),
                    ),
                  ],
                  if (trailing != null) ...[
                    const SizedBox(width: 4),
                    trailing!,
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The filled disc (or rounded square) at the start of a [VoltItemCard].
class VoltDisc extends StatelessWidget {
  const VoltDisc({
    super.key,
    required this.color,
    required this.child,
    this.rounded = false,
    this.size = 38,
  });

  final Color color;
  final Widget child;

  /// Rounded square instead of a circle.
  final bool rounded;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color,
        shape: rounded ? BoxShape.rectangle : BoxShape.circle,
        borderRadius: rounded ? BorderRadius.circular(size * 0.32) : null,
      ),
      child: child,
    );
  }
}
