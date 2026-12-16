import 'package:material_ui/material_ui.dart';
import '../l10n/app_localizations.dart';
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, TargetPlatform;

import '../theme/app_theme.dart';
import 'notification_service.dart';
import 'push_notification_service.dart';

/// Settings > Notifications: study reminders and messages from the Volt team.
class NotificationSettingsScreen extends StatefulWidget {
  const NotificationSettingsScreen({super.key});

  @override
  State<NotificationSettingsScreen> createState() =>
      _NotificationSettingsScreenState();
}

class _NotificationSettingsScreenState
    extends State<NotificationSettingsScreen> {
  final _svc = AppNotifications.instance;
  bool _enabled = false;
  bool _pushEnabled = false;
  TimeOfDay _time = const TimeOfDay(hour: 18, minute: 0);
  bool _loaded = false;
  List<Announcement>? _messages;
  String? _error;

  bool get _pushAvailable =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final s = await _svc.reminderSettings();
    final pushEnabled =
        await PushNotificationService.instance.isEnabled();
    if (!mounted) return;
    setState(() {
      _enabled = s.enabled;
      _pushEnabled = pushEnabled;
      _time = TimeOfDay(hour: s.hour, minute: s.minute);
      _loaded = true;
    });
    try {
      final list = await _svc.fetchInbox();
      if (!mounted) return;
      setState(() {
        _messages = list;
        _error = null;
      });
      await _svc.markAllSeen();
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = "Couldn't load messages. Check your connection.");
    }
  }

  Future<void> _toggle(bool on) async {
    setState(() => _enabled = on);
    final ok = await _svc.setReminders(
      enabled: on,
      hour: _time.hour,
      minute: _time.minute,
    );
    if (!mounted) return;
    if (on && !ok) {
      setState(() => _enabled = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            AppLocalizations.of(context).notifBlocked,
          ),
        ),
      );
    }
  }

  Future<void> _togglePush(bool on) async {
    final ok = await PushNotificationService.instance.setEnabled(on);
    if (!mounted) return;

    setState(() => _pushEnabled = ok && on);

    if (on && !ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            AppLocalizations.of(context).notifNotEnabled,
          ),
        ),
      );
    }
  }

  Future<void> _pickTime() async {
    final t = await showTimePicker(context: context, initialTime: _time);
    if (t == null || !mounted) return;
    setState(() => _time = t);
    if (_enabled) {
      await _svc.setReminders(enabled: true, hour: t.hour, minute: t.minute);
    } else {
      final p = await _svc.reminderSettings();
      await _svc.setReminders(
        enabled: p.enabled,
        hour: t.hour,
        minute: t.minute,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: Text(AppLocalizations.of(context).settingsNotifications)),
      body: !_loaded
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(22, 12, 22, 36),
              children: [
                Text(
                  AppLocalizations.of(context).notifIntro,
                  style: theme.textTheme.bodyMedium,
                ),

                const SizedBox(height: 30),
                _SectionHeading(title: AppLocalizations.of(context).notifRoutine),

                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const _SettingIcon(
                    icon: Icons.notifications_active_outlined,
                    color: AppColors.accent,
                  ),
                  title: Text(
                    AppLocalizations.of(context).notifDailyReminder,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: Text(
                    AppLocalizations.of(context).notifDailyReminderSub,
                  ),
                  trailing: Switch(
                    value: _enabled,
                    onChanged: _toggle,
                  ),
                ),

                AnimatedOpacity(
                  opacity: _enabled ? 1 : 0.45,
                  duration: const Duration(milliseconds: 180),
                  child: ListTile(
                    contentPadding: const EdgeInsets.only(left: 56),
                    enabled: _enabled,
                    leading: const Icon(
                      Icons.schedule_rounded,
                      color: AppColors.textMuted,
                      size: 20,
                    ),
                    title: Text(AppLocalizations.of(context).notifReminderTime),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _time.format(context),
                          style: const TextStyle(
                            color: AppColors.accent,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(width: 6),
                        const Icon(
                          Icons.chevron_right_rounded,
                          color: AppColors.textMuted,
                        ),
                      ],
                    ),
                    onTap: _enabled ? _pickTime : null,
                  ),
                ),

                if (_pushAvailable) ...[
                  const SizedBox(height: 26),
                  const Divider(color: AppColors.border, height: 1),
                  const SizedBox(height: 24),
                  _SectionHeading(title: AppLocalizations.of(context).notifUpdates),

                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const _SettingIcon(
                      icon: Icons.campaign_outlined,
                      color: AppColors.blue,
                    ),
                    title: Text(
                      AppLocalizations.of(context).notifMessages,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    subtitle: Text(
                      AppLocalizations.of(context).notifMessagesSub,
                    ),
                    trailing: Switch(
                      value: _pushEnabled,
                      onChanged: _togglePush,
                    ),
                  ),
                ],

                const SizedBox(height: 26),
                const Divider(color: AppColors.border, height: 1),
                const SizedBox(height: 24),
                _SectionHeading(title: AppLocalizations.of(context).notifInbox),

                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      _error!,
                      style: const TextStyle(color: AppColors.textSecondary),
                    ),
                  )
                else if (_messages == null)
                  const Padding(
                    padding: EdgeInsets.all(20),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (_messages!.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 28),
                    child: Column(
                      children: [
                        Icon(
                          Icons.mark_email_unread_outlined,
                          size: 34,
                          color: AppColors.textMuted.withValues(alpha: 0.7),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          AppLocalizations.of(context).notifEmptyTitle,
                          style: const TextStyle(
                            color: AppColors.textPrimary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          AppLocalizations.of(context).notifEmptySub,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: AppColors.textMuted,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  for (final m in _messages!)
                    Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            width: 3,
                            height: 42,
                            decoration: BoxDecoration(
                              color: AppColors.accent,
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          const SizedBox(width: 13),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(
                                      child: Text(
                                        m.title,
                                        style: const TextStyle(
                                          color: AppColors.textPrimary,
                                          fontWeight: FontWeight.w700,
                                          fontSize: 14,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      _when(m.createdAt),
                                      style: const TextStyle(
                                        color: AppColors.textMuted,
                                        fontSize: 11,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 7),
                                Text(
                                  m.body,
                                  style: const TextStyle(
                                    color: AppColors.textSecondary,
                                    fontSize: 13,
                                    height: 1.5,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
              ],
            ),
    );
  }

  static String _when(DateTime d) {
    final diff = DateTime.now().difference(d);
    if (diff.inMinutes < 1) return 'Just now';
    if (diff.inHours < 1) return '${diff.inMinutes} min ago';
    if (diff.inDays < 1) return '${diff.inHours} h ago';
    if (diff.inDays < 7) return '${diff.inDays} d ago';
    return '${d.day}/${d.month}/${d.year}';
  }
}


class _SectionHeading extends StatelessWidget {
  final String title;

  const _SectionHeading({required this.title});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Text(
        title,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: AppColors.textMuted,
              letterSpacing: 1.1,
            ),
      ),
    );
  }
}

class _SettingIcon extends StatelessWidget {
  final IconData icon;
  final Color color;

  const _SettingIcon({
    required this.icon,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 42,
      height: 42,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(13),
      ),
      child: Icon(icon, color: color, size: 21),
    );
  }
}
