import 'package:flutter/foundation.dart' show kDebugMode, debugPrint;
import 'package:google_sign_in/google_sign_in.dart';
import '../account/delete_account_screen.dart';
import '../legal/privacy_policy_screen.dart';
import '../subscription/plus_screen.dart';
import '../notifications/notification_service.dart';
import 'package:voltsim/voltSim/sound_service.dart';
import '../notifications/notification_settings_screen.dart';
import 'package:material_ui/material_ui.dart';
import '../l10n/app_localizations.dart';
import '../widgets/language_selector.dart';
import '../data/media_repository.dart';
import '../data/volt_repository.dart';
import '../theme/app_theme.dart';
import '../widget/volt_item_card.dart';
import 'package:voltsim/widgets/volt_mascot.dart' show VoltEmotion;
import '../admin/admin_lessons_screen.dart';
import '../admin/admin_panel_screen.dart';
import '../community/community_widgets.dart'
    show UserAvatar, friendlyError, showSnack;
import '../community/image_tools.dart';
import '../community/instructor_application_screen.dart';
import '../badges/badge_grid.dart';
import '../badges/badge_progress.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show SignOutScope;
import '../notifications/push_notification_service.dart';

class _ProfileData {
  final Profile? profile;
  final List<BadgeItem> badges;
  final int circuitCount;
  final int lessonsCompleted;
  final List<CompletedLesson> completed;
  final Access access;
  const _ProfileData(
    this.profile,
    this.badges,
    this.circuitCount,
    this.lessonsCompleted,
    this.completed,
    this.access,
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

String _shortDate(DateTime? d) {
  if (d == null) return '';
  const m = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  return '${m[d.month - 1]} ${d.day}';
}

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key, this.active = false});

  /// True while the Profile tab is the one on screen. Each time it turns true
  /// the screen refetches, exactly like reopening the app would.
  final bool active;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  late Future<_ProfileData> _future = _load();
  bool _uploadingAvatar = false;

  @override
  void initState() {
    super.initState();
    // The tabs stay alive in the bottom navigation, so refresh the XP, level
    // and completed lessons whenever a lesson is finished.
    VoltRepository.progressRevision.addListener(_onProgress);
  }

  @override
  void dispose() {
    VoltRepository.progressRevision.removeListener(_onProgress);
    super.dispose();
  }

  @override
  void didUpdateWidget(ProfileScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) {
      if (kDebugMode) debugPrint('[volt-refresh] Profile tab opened -> reloading');
      _future = _load(); // build() follows, so no setState needed here
    }
  }

  void _onProgress() {
    if (kDebugMode) debugPrint('[volt-refresh] lesson saved -> Profile reloading');
    if (mounted) setState(() => _future = _load());
  }

  /// One failing piece (badges, circuits, ...) used to fail the whole
  /// profile, which showed "Learner" instead of the name. Now each piece
  /// falls back on its own and logs why in debug builds.
  Future<T> _safe<T>(Future<T> f, T fallback, String what) =>
      f.catchError((Object e) {
        if (kDebugMode) debugPrint('[volt-profile] $what failed: $e');
        return fallback;
      });

  Future<_ProfileData> _load() async {
    final (profile, badges, circuits, doneIds, completed, access) = await (
      // The name must always show: if the row can't be read, use the
      // sign-up name / email from the session.
      _safe<Profile?>(
        VoltRepository.fetchOwnProfile(),
        VoltRepository.currentUserId == null
            ? null
            : Profile(
                id: VoltRepository.currentUserId!,
                displayName: VoltRepository.fallbackName(),
                username: '',
                xp: 0,
                streak: 0,
                level: 1,
              ),
        'profile',
      ),
      _safe(VoltRepository.fetchBadges(), <BadgeItem>[], 'badges'),
      _safe(VoltRepository.fetchCircuitCount(), 0, 'circuit count'),
      _safe(VoltRepository.fetchCompletedLessonIds(), <int>{}, 'lesson ids'),
      _safe(
        VoltRepository.fetchCompletedLessons(),
        <CompletedLesson>[],
        'completed lessons',
      ),
      _safe(Access.fetch(), const Access(), 'access'),
    ).wait;
    return _ProfileData(
      profile,
      badges,
      circuits,
      doneIds.length,
      completed,
      access,
    );
  }

  Future<void> _reload() async {
    final f = _load();
    setState(() => _future = f);
    try {
      await f;
    } catch (_) {
      // FutureBuilder shows the error state.
    }
  }

  void _retry() => setState(() => _future = _load());

  // ---- profile picture -------------------------------------------------

  Future<void> _changeAvatar(bool hasAvatar) async {
    if (_uploadingAvatar) return;
    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.surface,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 16, 20, 6),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Profile picture',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                ),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Choose from gallery'),
              onTap: () => Navigator.pop(ctx, 'pick'),
            ),
            if (hasAvatar)
              ListTile(
                leading: const Icon(Icons.delete_outline_rounded,
                    color: AppColors.danger),
                title: const Text('Remove picture'),
                onTap: () => Navigator.pop(ctx, 'remove'),
              ),
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return;

    setState(() => _uploadingAvatar = true);
    try {
      if (choice == 'remove') {
        await MediaRepository.removeAvatar();
      } else {
        final raw = await pickRawImage();
        if (raw == null) {
          if (mounted) setState(() => _uploadingAvatar = false);
          return;
        }
        final small = await compressImage(
          raw,
          maxWidth: 512,
          targetBytes: 150 * 1024,
        );
        await MediaRepository.setAvatar(small);
      }
      if (!mounted) return;
      setState(() {
        _uploadingAvatar = false;
        _future = _load();
      });
    } on FormatException catch (e) {
      if (!mounted) return;
      setState(() => _uploadingAvatar = false);
      showSnack(context, e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _uploadingAvatar = false);
      final s = e.toString();
      showSnack(
        context,
        s.contains('permission denied') || s.contains('42501')
            ? 'Profile pictures need the latest database update '
                '(run supabase/volt_structure_roles_xp.sql).'
            : friendlyError(e),
      );
    }
  }

  // ---- owner / professional shortcuts ---------------------------------

  void _openTools(Access access) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.surface,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                access.label,
                style: const TextStyle(
                  color: AppColors.amber,
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.2,
                ),
              ),
              const SizedBox(height: 12),
              if (access.canAuthorLessons)
                _SettingsTile(
                  icon: Icons.edit_note_rounded,
                  label: access.seesAllLessons
                      ? 'Admin · Lessons'
                      : 'Professional · My lessons',
                  onTap: () {
                    Navigator.pop(ctx);
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const AdminLessonsScreen(),
                      ),
                    );
                  },
                ),
              if (access.isOwner) ...[
                const SizedBox(height: 10),
                _SettingsTile(
                  icon: Icons.shield_outlined,
                  label: 'Owner · Admin Panel',
                  onTap: () {
                    Navigator.pop(ctx);
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const AdminPanelScreen(),
                      ),
                    );
                  },
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  // ---- build -----------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_ProfileData>(
      future: _future,
      builder: (context, snapshot) {
        final data = snapshot.data;
        final p = data?.profile;
        final access = data?.access;
        final showTools = access != null &&
            (access.canAuthorLessons || access.isOwner || access.seesAllLessons);
        final toolsAccess = showTools ? access : null; // non-null when shown

        return DefaultTabController(
          length: 2,
          child: Column(
            children: [
              // Always visible, so Settings (and Log out) work even if loading fails.
              AppBar(
                automaticallyImplyLeading: false,
                title: const Text('Profile'),
                actions: [
                  if (toolsAccess != null)
                    IconButton(
                      tooltip: toolsAccess.label == 'PROFESSIONAL'
                          ? 'Professional tools'
                          : 'Admin tools',
                      icon: const Icon(Icons.admin_panel_settings_outlined),
                      onPressed: () => _openTools(toolsAccess),
                    ),
                  Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: IconButton(
                      tooltip: 'Settings',
                      icon: ValueListenableBuilder<int>(
                        valueListenable: AppNotifications.instance.unread,
                        builder: (_, n, child) => Badge(
                          isLabelVisible: n > 0,
                          smallSize: 8,
                          child: child,
                        ),
                        child: const Icon(Icons.settings_outlined),
                      ),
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

              // The profile card is always on screen, whichever tab is open.
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                child: _ProfileCard(
                  profile: p,
                  loading: data == null && !snapshot.hasError,
                  circuitCount: data?.circuitCount,
                  roleLabel: (access != null && access.label != 'STUDENT')
                      ? access.label
                      : null,
                  uploading: _uploadingAvatar,
                  onAvatarTap: () => _changeAvatar(
                    (p?.avatarUrl ?? '').isNotEmpty,
                  ),
                ),
              ),

              const TabBar(
                indicatorColor: AppColors.accent,
                labelColor: AppColors.accent,
                unselectedLabelColor: AppColors.textMuted,
                labelStyle: TextStyle(fontWeight: FontWeight.w800),
                tabs: [
                  Tab(text: 'Badges'),
                  Tab(text: 'Lessons'),
                ],
              ),

              Expanded(
                child: snapshot.hasError
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Text("Couldn't load your profile."),
                            const SizedBox(height: 12),
                            OutlinedButton(
                              onPressed: _retry,
                              child: const Text('Retry'),
                            ),
                          ],
                        ),
                      )
                    : data == null
                    ? const Center(child: CircularProgressIndicator())
                    : TabBarView(
                        children: [
                          _BadgesTab(data: data, onRefresh: _reload),
                          _LessonsTab(data: data, onRefresh: _reload),
                        ],
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Avatar + name + level + XP / streak / circuits. Stays visible on every tab.
class _ProfileCard extends StatelessWidget {
  const _ProfileCard({
    required this.profile,
    required this.loading,
    required this.circuitCount,
    required this.roleLabel,
    required this.uploading,
    required this.onAvatarTap,
  });

  final Profile? profile;
  final bool loading;
  final int? circuitCount;
  final String? roleLabel;
  final bool uploading;
  final VoidCallback onAvatarTap;

  @override
  Widget build(BuildContext context) {
    final p = profile;
    final name = p?.displayName ?? VoltRepository.fallbackName();
    String stat(String? v) => loading ? '–' : (v ?? '0');

    // No card: avatar and name sit straight on the screen background.
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Column(
        children: [
          Row(
            children: [
              GestureDetector(
                onTap: onAvatarTap,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    UserAvatar(name: name, url: p?.avatarUrl, radius: 34),
                    if (uploading)
                      Positioned.fill(
                        child: DecoratedBox(
                          decoration: const BoxDecoration(
                            color: Colors.black54,
                            shape: BoxShape.circle,
                          ),
                          child: const Padding(
                            padding: EdgeInsets.all(20),
                            child: CircularProgressIndicator(strokeWidth: 3),
                          ),
                        ),
                      ),
                    Positioned(
                      right: -2,
                      bottom: -2,
                      child: Container(
                        padding: const EdgeInsets.all(5),
                        decoration: BoxDecoration(
                          color: AppColors.accent,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: AppColors.background,
                            width: 2,
                          ),
                        ),
                        child: const Icon(
                          Icons.photo_camera_rounded,
                          size: 13,
                          color: Color(0xFF04201A),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        Text(
                          loading ? 'Level –' : 'Level ${p?.level ?? 1}',
                          style: const TextStyle(
                            color: AppColors.textSecondary,
                            fontSize: 13,
                          ),
                        ),
                        if (roleLabel != null) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.amber.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              roleLabel!,
                              style: const TextStyle(
                                color: AppColors.amber,
                                fontSize: 9.5,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.8,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _StatChip(
                  label: 'XP',
                  icon: Icons.bolt_rounded,
                  value: loading ? '–' : _formatNumber(p?.xp ?? 0),
                  color: AppColors.accent,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _StatChip(
                  label: 'Streak',
                  icon: Icons.local_fire_department_rounded,
                  value: loading ? '–' : '${p?.streak ?? 0}d',
                  color: AppColors.amber,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _StatChip(
                  label: 'Circuits',
                  icon: Icons.memory_rounded,
                  value: stat(circuitCount?.toString()),
                  color: AppColors.blue,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _BadgesTab extends StatelessWidget {
  const _BadgesTab({required this.data, required this.onRefresh});

  final _ProfileData data;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    final stats = BadgeStats(
      lessonsCompleted: data.lessonsCompleted,
      streak: data.profile?.streak ?? 0,
      circuitsSaved: data.circuitCount,
    );
    return RefreshIndicator(
      onRefresh: onRefresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
        children: [
          BadgeGrid(
            stats: stats,
            earnedIds: earnedBadgeIds(stats, [
              for (final b in data.badges)
                if (b.earned) b.key,
            ]),
          ),
        ],
      ),
    );
  }
}

class _LessonsTab extends StatelessWidget {
  const _LessonsTab({required this.data, required this.onRefresh});

  final _ProfileData data;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    final lessons = data.completed;
    final totalXp = lessons.fold<int>(0, (sum, l) => sum + l.xp);
    return RefreshIndicator(
      onRefresh: onRefresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
        children: [
          if (lessons.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 40),
              child: Center(
                child: Text(
                  'No lessons completed yet.\nFinish a lesson and it shows up here.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppColors.textSecondary, height: 1.5),
                ),
              ),
            )
          else ...[
            Text(
              '${lessons.length} lesson${lessons.length == 1 ? '' : 's'} completed'
              ' · $totalXp XP',
              style: Theme.of(context).textTheme.labelSmall,
            ),
            const SizedBox(height: 12),
            for (final l in lessons) ...[
              VoltItemCard(
                leading: const VoltDisc(
                  color: AppColors.accent,
                  child: Icon(
                    Icons.check_rounded,
                    size: 20,
                    color: AppColors.background,
                  ),
                ),
                title: l.title,
                subtitle: [
                  if (l.courseTitle.isNotEmpty) l.courseTitle,
                  _shortDate(l.completedAt),
                ].where((s) => s.isNotEmpty).join(' · '),
                caption: Text(
                  '+${l.xp} XP',
                  style: const TextStyle(
                    color: AppColors.amber,
                    fontWeight: FontWeight.w800,
                    fontSize: 12.5,
                  ),
                ),
                mascot: VoltEmotion.happy,
              ),
              const SizedBox(height: 10),
            ],
          ],
        ],
      ),
    );
  }
}

/// Inverted stat: the colour fills the chip and the icon / text are dark, so
/// XP, streak and circuits stand out from the background.
class _StatChip extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;
  final Color color;

  const _StatChip({
    required this.label,
    required this.value,
    required this.icon,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    const ink = AppColors.background;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          Icon(icon, size: 22, color: ink),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              style: const TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 17,
                color: ink,
              ),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              color: ink.withValues(alpha: 0.72),
            ),
          ),
        ],
      ),
    );
  }
}

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.settingsTitle),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        children: [
          _SettingsGroupTitle(l10n.settingsPreferences),
          SizedBox(height: 10),
          _SettingsTile(
            icon: Icons.notifications_none_rounded,
            label: l10n.settingsNotifications,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const NotificationSettingsScreen(),
              ),
            ),
          ),
          const _SoundTile(),
          const LanguageSettingsTile(),
          const SizedBox(height: 22),
          _SettingsGroupTitle(l10n.settingsCommunity),
          const SizedBox(height: 10),
          _SettingsTile(
            icon: Icons.verified_outlined,
            label: l10n.settingsInstructor,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const InstructorApplicationScreen(),
              ),
            ),
          ),
          const SizedBox(height: 22),
          _SettingsTile(
            icon: Icons.bolt_rounded,
            label: 'Volt Plus',
            onTap: () => PlusScreen.open(context),
          ),
          const SizedBox(height: 22),
          _SettingsGroupTitle(l10n.settingsPrivacyAccount),
          const SizedBox(height: 10),
          _SettingsTile(
            icon: Icons.privacy_tip_outlined,
            label: l10n.settingsPrivacyPolicy,
            onTap: () => PrivacyPolicyScreen.open(context),
          ),
          _SettingsTile(
            icon: Icons.delete_forever_outlined,
            label: l10n.settingsDeleteAccount,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const DeleteAccountScreen(),
              ),
            ),
          ),
          const SizedBox(height: 12),
          _SettingsTile(
            icon: Icons.logout_rounded,
            label: l10n.settingsLogOut,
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

/// One switch for the app's sounds (lessons, answers, badges). VoltSim keeps
/// its own switch in its settings drawer.
class _SoundTile extends StatelessWidget {
  const _SoundTile();

  @override
  Widget build(BuildContext context) {
    final sound = SoundService.instance;
    sound.ensureLoaded();
    return ValueListenableBuilder<bool>(
      valueListenable: sound.appEnabled,
      builder: (context, on, _) => Container(
        margin: const EdgeInsets.only(bottom: 10),
        decoration: panelDecoration(radius: 16),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Row(
          children: [
            Icon(
              on ? Icons.volume_up_rounded : Icons.volume_off_rounded,
              size: 20,
              color: AppColors.textSecondary,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    AppLocalizations.of(context).settingsSoundTitle,
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    AppLocalizations.of(context).settingsSoundSubtitle,
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: AppColors.textMuted,
                    ),
                  ),
                ],
              ),
            ),
            Switch(value: on, onChanged: sound.setAppEnabled),
          ],
        ),
      ),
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
  await PushNotificationService.instance.unregisterCurrentDevice();
  try {
    await GoogleSignIn.instance.signOut();
  } catch (e) {
    debugPrint('Google sign-out failed: $e');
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
