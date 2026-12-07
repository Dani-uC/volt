import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';
import 'notification_service.dart';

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
  TimeOfDay _time = const TimeOfDay(hour: 18, minute: 0);
  bool _loaded = false;
  List<Announcement>? _messages;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final s = await _svc.reminderSettings();
    if (!mounted) return;
    setState(() {
      _enabled = s.enabled;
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
        const SnackBar(
          content: Text(
            'Notifications are blocked. Allow them for Volt in your phone settings.',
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
      appBar: AppBar(title: const Text('Notifications')),
      body: !_loaded
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
              children: [
                Text('STUDY REMINDER', style: theme.textTheme.labelSmall),
                const SizedBox(height: 10),
                Container(
                  decoration: panelDecoration(radius: 16),
                  child: Column(
                    children: [
                      SwitchListTile(
                        value: _enabled,
                        onChanged: _toggle,
                        title: const Text('Daily reminder'),
                        subtitle: const Text(
                          'A friendly nudge to keep learning and keep your streak.',
                        ),
                      ),
                      ListTile(
                        enabled: _enabled,
                        leading: const Icon(Icons.schedule_rounded),
                        title: const Text('Reminder time'),
                        trailing: Text(_time.format(context)),
                        onTap: _enabled ? _pickTime : null,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 22),
                Text('MESSAGES FROM VOLT', style: theme.textTheme.labelSmall),
                const SizedBox(height: 10),
                if (_error != null)
                  Text(_error!)
                else if (_messages == null)
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (_messages!.isEmpty)
                  const Text('Nothing yet. Updates and encouragement will show up here.')
                else
                  for (final m in _messages!)
                    Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.all(14),
                      decoration: panelDecoration(radius: 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            m.title,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 14,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(m.body),
                          const SizedBox(height: 6),
                          Text(
                            _when(m.createdAt),
                            style: theme.textTheme.labelSmall,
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
