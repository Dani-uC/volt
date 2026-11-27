import 'package:material_ui/material_ui.dart';
import '../data/volt_repository.dart';
import '../theme/app_theme.dart';
import '../admin/admin_lessons_screen.dart';
import '../admin/admin_panel_screen.dart';
import '../community/community_repository.dart';
import '../community/instructor_application_screen.dart';
import '../badges/badge_grid.dart';
import '../badges/badge_progress.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show SignOutScope;

class _ProfileData {
  final Profile? profile;
  final List<BadgeItem> badges;
  final int circuitCount;
  final int lessonsCompleted;
  const _ProfileData(
    this.profile,
    this.badges,
    this.circuitCount,
    this.lessonsCompleted,
  );
}

String _formatNumber(int n) {
  final s = n.toString();
  final buf = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) buf.write(',');
    buf.write(s[i]);
  }
  return buf.toString();
}

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  late Future<_ProfileData> _future = _load();

  Future<_ProfileData> _load() async {
    final profileF = VoltRepository.fetchOwnProfile();
    final badgesF = VoltRepository.fetchBadges();
    final countF = VoltRepository.fetchCircuitCount();
    final doneF = VoltRepository.fetchCompletedLessonIds();
    return _ProfileData(
      await profileF,
      await badgesF,
      await countF,
      (await doneF).length,
    );
  }

  void _retry() => setState(() => _future = _load());

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_ProfileData>(
      future: _future,
      builder: (context, snapshot) {
        final data = snapshot.data;
        final p = data?.profile;

        return CustomScrollView(
          slivers: [
            // Always visible, so Settings (and Log out) work even if loading fails.
            SliverAppBar(
              pinned: true,
              title: Text('Profile'),
              actions: [
                Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: IconButton(
                    tooltip: 'Settings',
                    icon: const Icon(Icons.settings_outlined),
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const SettingsScreen(),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
            if (snapshot.hasError)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text("Couldn't load your profile."),
                      const SizedBox(height: 12),
                      OutlinedButton(
                        onPressed: _retry,
                        child: Text('Retry'),
                      ),
                    ],
                  ),
                ),
              )
            else if (data == null)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: Center(child: CircularProgressIndicator()),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 6, 20, 32),
                sliver: SliverList(
                  delegate: SliverChildListDelegate([
                    Container(
                      padding: const EdgeInsets.all(20),
                      decoration: panelDecoration(
                        color: AppColors.surfaceElevated,
                        radius: 24,
                      ),
                      child: Column(
                        children: [
                          Container(
                            width: 78,
                            height: 78,
                            decoration: const BoxDecoration(
                              color: AppColors.accentTint,
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(Icons.person_rounded,
                                color: AppColors.accent, size: 39),
                          ),
                          const SizedBox(height: 14),
                          Text(p?.displayName ?? 'Learner',
                              style: const TextStyle(
                                  fontSize: 20, fontWeight: FontWeight.w800)),
                          const SizedBox(height: 4),
                          Text(
                            'Level ${p?.level ?? 1}',
                            style: const TextStyle(
                                color: AppColors.textSecondary, fontSize: 13),
                          ),
                          const SizedBox(height: 18),
                          Row(
                            children: [
                              Expanded(
                                child: _StatChip(
                                    label: 'XP',
                                    value: _formatNumber(p?.xp ?? 0),
                                    color: AppColors.accent),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: _StatChip(
                                    label: 'Streak',
                                    value: '${p?.streak ?? 0}d',
                                    color: AppColors.amber),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: _StatChip(
                                    label: 'Circuits',
                                    value: '${data.circuitCount}',
                                    color: AppColors.blue),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 28),
                    Text('BADGES',
                        style: Theme.of(context).textTheme.labelSmall),
                    const SizedBox(height: 12),
                    BadgeGrid(
                      stats: BadgeStats(
                        lessonsCompleted: data.lessonsCompleted,
                        streak: data.profile?.streak ?? 0,
                        circuitsSaved: data.circuitCount,
                      ),
                      earnedIds: earnedBadgeIds(
                        BadgeStats(
                          lessonsCompleted: data.lessonsCompleted,
                          streak: data.profile?.streak ?? 0,
                          circuitsSaved: data.circuitCount,
                        ),
                        [for (final b in data.badges) if (b.earned) b.key],
                      ),
                    ),
                    const _AdminEntry(),
                    const _OwnerPanelEntry(),
                  ]),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// "Admin · Lessons" tile. Only rendered for the account whose profile has
/// is_admin = true (see supabase/lessons_admin.sql); everyone else sees
/// nothing, and the database refuses their writes regardless.
class _AdminEntry extends StatelessWidget {
  const _AdminEntry();

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<bool>(
      future: VoltRepository.isAdmin(),
      builder: (context, snapshot) {
        if (snapshot.data != true) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: 28),
          child: _SettingsTile(
            icon: Icons.admin_panel_settings_outlined,
            label: 'Admin · Lessons',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const AdminLessonsScreen(),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// "Admin Panel" (instructor applications + reports). Rendered only when the
/// signed-in email is the owner's; the database enforces the same rule.
class _OwnerPanelEntry extends StatelessWidget {
  const _OwnerPanelEntry();

  @override
  Widget build(BuildContext context) {
    if (!CommunityRepository.isOwner) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: _SettingsTile(
        icon: Icons.shield_outlined,
        label: 'Admin Panel',
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const AdminPanelScreen()),
        ),
      ),
    );
  }
}

class _StatChip extends StatelessWidget {
  final String label;
  final String value;
  final Color color;

  const _StatChip({
    required this.label,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          Text(value,
              style: TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 16,
                  color: color)),
          const SizedBox(height: 3),
          Text(label,
              style: const TextStyle(
                  fontSize: 10, color: AppColors.textMuted)),
        ],
      ),
    );
  }
}

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('Settings'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        children: [
          _SettingsGroupTitle('PREFERENCES'),
          SizedBox(height: 10),
          _SettingsTile(
            icon: Icons.notifications_none_rounded,
            label: 'Notifications',
          ),
          _SettingsTile(
            icon: Icons.bar_chart_rounded,
            label: 'Progress stats',
          ),
          _SettingsTile(
            icon: Icons.download_outlined,
            label: 'Offline lessons',
          ),
          const SizedBox(height: 22),
          const _SettingsGroupTitle('COMMUNITY'),
          const SizedBox(height: 10),
          _SettingsTile(
            icon: Icons.verified_outlined,
            label: 'Apply to Become a Verified Instructor',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const InstructorApplicationScreen(),
              ),
            ),
          ),
          const SizedBox(height: 12),
          _SettingsGroupTitle('APP'),
          SizedBox(height: 10),
          _SettingsTile(
            icon: Icons.info_outline_rounded,
            label: 'About Volt',
          ),
          const SizedBox(height: 22),
          _SettingsTile(
            icon: Icons.logout_rounded,
            label: 'Log out',
            onTap: () => _signOut(context),
          ),
        ],
      ),
    );
  }
}


class _SettingsGroupTitle extends StatelessWidget {
  final String title;
  const _SettingsGroupTitle(this.title);

  @override
  Widget build(BuildContext context) {
    return Text(
      title,
      style: Theme.of(context).textTheme.labelSmall,
    );
  }
}

class _SettingsTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  const _SettingsTile({
    required this.icon,
    required this.label,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: panelDecoration(radius: 16),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap ?? () {},
          child: Padding(
            padding: const EdgeInsets.symmetric(
                horizontal: 16, vertical: 14),
            child: Row(
              children: [
                Icon(icon, size: 20, color: AppColors.textSecondary),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(label,
                      style: const TextStyle(
                          fontSize: 14, fontWeight: FontWeight.w600)),
                ),
                const Icon(Icons.chevron_right_rounded,
                    size: 20, color: AppColors.textMuted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> _signOut(BuildContext context) async {
  final navigator = Navigator.of(context);
  // Close Settings first; AuthGate then swaps HomeShell for the login screen.
  navigator.popUntil((route) => route.isFirst);
  if (DevSession.active.value) {
    DevSession.active.value = false; // leave the offline dev session
    return;
  }
  try {
    await supabase.auth.signOut();
  } catch (_) {
    // Offline (or the server is unreachable): still log out on this device.
    try {
      await supabase.auth.signOut(scope: SignOutScope.local);
    } catch (_) {}
  }
}
