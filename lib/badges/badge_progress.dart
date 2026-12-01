import '../volt_badges.dart';

/// Numbers the app already has about a learner.
class BadgeStats {
  const BadgeStats({
    required this.lessonsCompleted,
    required this.streak,
    required this.circuitsSaved,
  });

  final int lessonsCompleted;
  final int streak;
  final int circuitsSaved;
}

/// Progress towards a counted badge, e.g. 3 of 5 lessons.
class BadgeProgress {
  const BadgeProgress(this.current, this.target, this.unit);
  final int current;
  final int target;
  final String unit;
}

/// Badges the app can decide from [BadgeStats] alone, keyed by badge id,
/// following each badge's rule text. Everything else (modules, courses,
/// assessments, challenges, community) is earned server-side and arrives
/// through the `user_badges` table.
const Map<String, BadgeProgress Function(BadgeStats)> _computed = {
  'first_spark': _lessons1,
  'curious_mind': _lessons5,
  'knowledge_seeker': _lessons20,
  'dedicated_learner': _lessons50,
  'bookworm': _lessons100,
  'circuit_creator': _circuits1,
  'the_mad_scientist': _circuits50,
  'three_day_streak': _streak3,
  'week_warrior': _streak7,
  'monthly_champion': _streak30,
};

BadgeProgress _lessons1(BadgeStats s) => BadgeProgress(s.lessonsCompleted, 1, 'lessons');
BadgeProgress _lessons5(BadgeStats s) => BadgeProgress(s.lessonsCompleted, 5, 'lessons');
BadgeProgress _lessons20(BadgeStats s) => BadgeProgress(s.lessonsCompleted, 20, 'lessons');
BadgeProgress _lessons50(BadgeStats s) => BadgeProgress(s.lessonsCompleted, 50, 'lessons');
BadgeProgress _lessons100(BadgeStats s) => BadgeProgress(s.lessonsCompleted, 100, 'lessons');
BadgeProgress _circuits1(BadgeStats s) => BadgeProgress(s.circuitsSaved, 1, 'circuits');
BadgeProgress _circuits50(BadgeStats s) => BadgeProgress(s.circuitsSaved, 50, 'circuits');
BadgeProgress _streak3(BadgeStats s) => BadgeProgress(s.streak, 3, 'days');
BadgeProgress _streak7(BadgeStats s) => BadgeProgress(s.streak, 7, 'days');
BadgeProgress _streak30(BadgeStats s) => BadgeProgress(s.streak, 30, 'days');

/// Progress for [badge], or null when it is not a counted badge.
BadgeProgress? badgeProgress(VoltBadge badge, BadgeStats stats) =>
    _computed[badge.id]?.call(stats);

/// Ids of every badge the learner has: those whose rule is met by [stats],
/// plus any recorded in `user_badges` ([serverKeys] are badge ids/keys).
Set<String> earnedBadgeIds(BadgeStats stats, Iterable<String> serverKeys) {
  // Older seed rows used different keys for two of the badges.
  const legacy = {'streak_7': 'week_warrior', 'logic_master': 'logic_legend'};
  final earned = <String>{for (final k in serverKeys) legacy[k] ?? k};
  for (final b in voltBadges) {
    final p = badgeProgress(b, stats);
    if (p != null && p.current >= p.target) earned.add(b.id);
  }
  return earned;
}
