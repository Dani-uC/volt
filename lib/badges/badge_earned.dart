import '../data/volt_repository.dart';
import '../volt_badges.dart';
import 'badge_progress.dart';

/// Ids of every badge the learner holds right now (rule-based and
/// server-awarded), or null when it could not be read. Take one before and
/// one after an action to learn which badges that action earned.
Future<Set<String>?> snapshotEarnedBadges() async {
  try {
    final (profile, badges, circuits, done) = await (
      VoltRepository.fetchOwnProfile(),
      VoltRepository.fetchBadges(),
      VoltRepository.fetchCircuitCount(),
      VoltRepository.fetchCompletedLessonIds(),
    ).wait;
    final stats = BadgeStats(
      lessonsCompleted: done.length,
      streak: profile?.streak ?? 0,
      circuitsSaved: circuits,
    );
    return earnedBadgeIds(stats, [
      for (final b in badges)
        if (b.earned) b.key,
    ]);
  } catch (_) {
    return null;
  }
}

/// Badges present in [after] but not in [before], in catalogue order.
List<VoltBadge> newlyEarnedBadges(Set<String>? before, Set<String>? after) {
  if (before == null || after == null) return const [];
  return [
    for (final b in voltBadges)
      if (after.contains(b.id) && !before.contains(b.id)) b,
  ];
}
