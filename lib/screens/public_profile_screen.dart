import 'package:material_ui/material_ui.dart';
import '../badges/badge_progress.dart';
import '../community/community_widgets.dart' show UserAvatar;
import '../data/volt_repository.dart';
import '../leaderboard/leagues.dart';
import '../theme/app_theme.dart';
import '../volt_badges.dart';
import '../widget/async_states.dart';

/// Another learner's profile, read-only: no avatar editing, no settings, no
/// email, no sign-out. Only what the leaderboard already makes public.
class PublicProfileScreen extends StatefulWidget {
  final String userId;

  /// Shown instantly while the full profile loads.
  final String? nameHint;
  const PublicProfileScreen({super.key, required this.userId, this.nameHint});

  @override
  State<PublicProfileScreen> createState() => _PublicProfileScreenState();
}

class _PublicProfileScreenState extends State<PublicProfileScreen> {
  late Future<(PublicProfile?, Set<String>)> _future = _load();

  Future<(PublicProfile?, Set<String>)> _load() async {
    final p = await VoltRepository.fetchPublicProfile(widget.userId);
    Set<String> keys = const {};
    try {
      keys = await VoltRepository.fetchBadgeKeysFor(widget.userId);
    } catch (_) {
      // Badges are a bonus; the profile still shows without them.
    }
    return (p, keys);
  }

  void _retry() => setState(() => _future = _load());

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.nameHint ?? 'Profile')),
      body: FutureBuilder<(PublicProfile?, Set<String>)>(
        future: _future,
        builder: (context, snap) {
          if (snap.hasError) return ErrorView(onRetry: _retry);
          if (snap.connectionState != ConnectionState.done) {
            return const LoadingView();
          }
          final p = snap.data?.$1;
          if (p == null) {
            return const Center(child: Text('This profile is not available.'));
          }
          return _Body(profile: p, badgeKeys: snap.data!.$2);
        },
      ),
    );
  }
}

String _fmt(int n) {
  final s = n.toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return b.toString();
}

String _joined(DateTime? d) {
  if (d == null) return '';
  const m = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  return 'Joined ${m[d.month - 1]} ${d.year}';
}

class _Body extends StatelessWidget {
  final PublicProfile profile;
  final Set<String> badgeKeys;
  const _Body({required this.profile, required this.badgeKeys});

  @override
  Widget build(BuildContext context) {
    final p = profile;
    final league = leagueForXp(p.xp);
    final next = nextLeague(p.xp);
    // Streak badges follow from the public streak; the rest are recorded
    // on the server. Badges that need private numbers only show once awarded.
    final earned = earnedBadgeIds(
      BadgeStats(lessonsCompleted: 0, streak: p.streak, circuitsSaved: 0),
      badgeKeys,
    );
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
      children: [
        Row(
          children: [
            UserAvatar(name: p.displayName, url: p.avatarUrl, radius: 34),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(p.isOwn ? '${p.displayName} (you)' : p.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 19, fontWeight: FontWeight.w800)),
                  if (p.username.isNotEmpty && p.username != p.displayName)
                    Text('@${p.username}',
                        style: const TextStyle(
                            color: AppColors.textSecondary, fontSize: 13)),
                  const SizedBox(height: 3),
                  Text('Level ${p.level}',
                      style: const TextStyle(
                          color: AppColors.textSecondary, fontSize: 13)),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: panelDecoration(
              color: AppColors.surfaceElevated, radius: 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Icon(league.icon, color: league.color),
                const SizedBox(width: 8),
                Text('${league.name} league',
                    style: TextStyle(
                        color: league.color, fontWeight: FontWeight.w800)),
              ]),
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(
                  value: leagueProgress(p.xp),
                  minHeight: 8,
                  color: league.color,
                  backgroundColor: AppColors.background,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                next == null
                    ? 'Top league'
                    : '${_fmt(next.minXp - p.xp)} XP to ${next.name}',
                style: const TextStyle(
                    color: AppColors.textMuted, fontSize: 11.5),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
                child: _Stat('XP', _fmt(p.xp), Icons.bolt_rounded,
                    AppColors.accent)),
            const SizedBox(width: 10),
            Expanded(
                child: _Stat('Streak', '${p.streak}d',
                    Icons.local_fire_department_rounded, AppColors.amber)),
          ],
        ),
        const SizedBox(height: 20),
        _BadgeShelf(
          badges: [
            for (final b in voltBadges)
              if (earned.contains(b.id)) b,
          ],
        ),
        if (_joined(p.joined).isNotEmpty) ...[
          const SizedBox(height: 16),
          Center(
            child: Text(_joined(p.joined),
                style: const TextStyle(
                    color: AppColors.textMuted, fontSize: 12)),
          ),
        ],
      ],
    );
  }
}

class _Stat extends StatelessWidget {
  final String label, value;
  final IconData icon;
  final Color color;
  const _Stat(this.label, this.value, this.icon, this.color);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14),
      decoration: panelDecoration(color: AppColors.surface, radius: 16),
      child: Column(children: [
        Icon(icon, color: color, size: 20),
        const SizedBox(height: 6),
        Text(value,
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
        Text(label,
            style:
                const TextStyle(color: AppColors.textMuted, fontSize: 11)),
      ]),
    );
  }
}

/// The badges this learner has collected (earned ones only).
class _BadgeShelf extends StatelessWidget {
  final List<VoltBadge> badges;
  const _BadgeShelf({required this.badges});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'BADGES · ${badges.length}',
          style: const TextStyle(
            color: AppColors.textMuted,
            fontSize: 11,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.2,
          ),
        ),
        const SizedBox(height: 10),
        if (badges.isEmpty)
          const Text('No badges collected yet.',
              style: TextStyle(color: AppColors.textSecondary, fontSize: 13))
        else
          Wrap(
            spacing: 12,
            runSpacing: 14,
            children: [
              for (final b in badges)
                SizedBox(
                  width: 84,
                  child: Column(
                    children: [
                      VoltBadgeView(badge: b, size: 72, animate: false),
                      const SizedBox(height: 4),
                      Text(
                        b.name,
                        maxLines: 2,
                        textAlign: TextAlign.center,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 10.5),
                      ),
                    ],
                  ),
                ),
            ],
          ),
      ],
    );
  }
}
