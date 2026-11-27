import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';
import '../volt_badges.dart';
import 'badge_progress.dart';

/// All Volt badges, grouped by category. Earned badges are drawn in full
/// colour; locked ones are dimmed; secret badges stay hidden (shown as a
/// lock) until earned. Tap a badge for its rule and progress.
class BadgeGrid extends StatelessWidget {
  const BadgeGrid({super.key, required this.stats, required this.earnedIds});

  final BadgeStats stats;
  final Set<String> earnedIds;

  static const _titles = <BadgeCategory, String>{
    BadgeCategory.learning: 'Learning',
    BadgeCategory.analog: 'Analog electronics',
    BadgeCategory.digital: 'Digital electronics',
    BadgeCategory.practical: 'VoltSim practice',
    BadgeCategory.community: 'Consistency & community',
    BadgeCategory.secret: 'Secret',
  };

  @override
  Widget build(BuildContext context) {
    final total = voltBadges.length;
    final have = voltBadges.where((b) => earnedIds.contains(b.id)).length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '$have of $total earned',
          style: const TextStyle(
            color: AppColors.textMuted,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
        for (final cat in BadgeCategory.values) ..._section(context, cat),
      ],
    );
  }

  List<Widget> _section(BuildContext context, BadgeCategory cat) {
    final items = voltBadges.where((b) => b.category == cat).toList();
    if (items.isEmpty) return const [];
    return [
      const SizedBox(height: 18),
      Text(
        _titles[cat]!.toUpperCase(),
        style: Theme.of(context).textTheme.labelSmall,
      ),
      const SizedBox(height: 10),
      LayoutBuilder(
        builder: (context, c) {
          final w = (c.maxWidth - 20) / 3;
          return Wrap(
            spacing: 10,
            runSpacing: 12,
            children: [
              for (final b in items)
                SizedBox(
                  width: w,
                  child: _BadgeTile(
                    badge: b,
                    earned: earnedIds.contains(b.id),
                    onTap: () => _showDetails(context, b),
                  ),
                ),
            ],
          );
        },
      ),
    ];
  }

  void _showDetails(BuildContext context, VoltBadge b) {
    final earned = earnedIds.contains(b.id);
    final secret = b.hidden && !earned;
    final progress = badgeProgress(b, stats);

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.surface,
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              VoltBadgeView(badge: b, size: 120, earned: earned),
              const SizedBox(height: 12),
              Text(
                secret ? 'Secret badge' : b.name,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                secret
                    ? 'Keep exploring VoltSim and the lessons to uncover this one.'
                    : b.rule,
                textAlign: TextAlign.center,
                style: const TextStyle(color: AppColors.textPrimary),
              ),
              if (!secret) ...[
                const SizedBox(height: 6),
                Text(
                  b.description,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: AppColors.textMuted, fontSize: 13),
                ),
              ],
              if (!secret && progress != null) ...[
                const SizedBox(height: 14),
                LinearProgressIndicator(
                  value: (progress.current / progress.target).clamp(0.0, 1.0),
                  minHeight: 8,
                  borderRadius: BorderRadius.circular(4),
                ),
                const SizedBox(height: 6),
                Text(
                  '${progress.current.clamp(0, progress.target)} / ${progress.target} ${progress.unit}',
                  style: const TextStyle(color: AppColors.textMuted, fontSize: 12),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _BadgeTile extends StatelessWidget {
  const _BadgeTile({
    required this.badge,
    required this.earned,
    required this.onTap,
  });

  final VoltBadge badge;
  final bool earned;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final secret = badge.hidden && !earned;
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Column(
        children: [
          VoltBadgeView(badge: badge, size: 84, earned: earned),
          const SizedBox(height: 6),
          Text(
            secret ? '???' : badge.name,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: earned ? AppColors.textPrimary : AppColors.textMuted,
            ),
          ),
        ],
      ),
    );
  }
}
