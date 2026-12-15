import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart'
    show AppLifecycleState, WidgetsBinding, WidgetsBindingObserver;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

/// One message from the Volt team.
class Announcement {
  const Announcement({
    required this.id,
    required this.title,
    required this.body,
    required this.createdAt,
    this.kind = 'announcement',
  });

  final String id;
  final String title;
  final String body;
  final DateTime createdAt;

  /// 'announcement' from the team, or a personal kind ('overtaken',
  /// 'streak', 'inactive') generated automatically for this user.
  final String kind;

  factory Announcement.fromRow(Map<String, dynamic> r) => Announcement(
    id: r['id'] as String,
    title: (r['title'] as String?) ?? '',
    body: (r['body'] as String?) ?? '',
    createdAt: DateTime.parse(r['created_at'] as String).toLocal(),
    kind: (r['kind'] as String?) ?? 'announcement',
  );
}

/// Study reminders (scheduled on the device, work offline and when the app
/// is closed) and announcements from the Volt team (delivered live while the
/// app is open, and always waiting in the inbox).
class AppNotifications with WidgetsBindingObserver {
  AppNotifications._();
  static final AppNotifications instance = AppNotifications._();

  static const _kReminders = 'notif.reminders';
  static const _kHour = 'notif.hour';
  static const _kMinute = 'notif.minute';
  static const _kSeen = 'notif.announcementsSeen';

  static const _reminderBaseId = 100; // 100..106, one per weekday slot
  static const _messages = [
    ('Time to charge up ⚡', 'A 5-minute lesson keeps your streak alive.'),
    ('You are closer than you think', 'One more lesson today builds real skill.'),
    ('Circuits are waiting', 'Open VoltSim and build something small today.'),
    ('Small steps, big voltage', 'Practice a little every day and it adds up.'),
    ('Keep your streak glowing', 'Do today’s lesson before the day ends.'),
    ('Mistakes are how engineers learn', 'Try a lesson or a circuit today.'),
    ('Ready for something new?', 'Pick up where you left off in Volt.'),
  ];

  /// How long a notification may sit in the tray unopened before it removes
  /// itself (Android). The message always stays in the in-app inbox.
  static const _trayLifetime = Duration(hours: 4);

  /// A message that arrives while the app is on screen only flashes briefly.
  static const _foregroundLifetime = Duration(seconds: 8);

  final _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;
  bool _foreground = true;
  bool _observing = false;

  /// Announcements the user has not opened yet.
  final ValueNotifier<int> unread = ValueNotifier<int>(0);

  RealtimeChannel? _channel;
  RealtimeChannel? _personalChannel;
  StreamSubscription<AuthState>? _auth;

  bool get _supported => !kIsWeb;

  // ------------------------------------------------------------------ init

  Future<void> init() async {
    if (!_supported || _ready) return;
    try {
      tzdata.initializeTimeZones();
      tz.setLocalLocation(tz.getLocation('UTC'));
      await _plugin.initialize(
        const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
          iOS: DarwinInitializationSettings(
            requestAlertPermission: false,
            requestBadgePermission: false,
            requestSoundPermission: false,
          ),
        ),
      );
      final androidPlugin = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      await androidPlugin?.createNotificationChannel(
        const AndroidNotificationChannel(
          'announcements',
          'Messages from Volt',
          description: 'Announcements and personal messages from Volt.',
          importance: Importance.high,
        ),
      );
      _ready = true;
      if (!_observing) {
        _observing = true;
        WidgetsBinding.instance.addObserver(this);
      }
      await clearDelivered();
    } catch (e) {
      debugPrint('Notifications unavailable: $e');
    }
    _auth ??= Supabase.instance.client.auth.onAuthStateChange.listen((s) {
      if (s.session == null) {
        _stopListening();
        unread.value = 0;
      } else {
        unawaited(_startListening());
      }
    });
    if (Supabase.instance.client.auth.currentSession != null) {
      unawaited(_startListening());
    }
  }

  /// Opening the app counts as reading: everything Volt left in the tray
  /// is removed, then the repeating reminders are put back.
  Future<void> clearDelivered() async {
    if (!_ready) return;
    try {
      // cancelAll also drops the pending reminders, so schedule them again.
      await _plugin.cancelAll();
    } catch (_) {}
    await applyReminders();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) {
      unawaited(clearDelivered());
      unawaited(refreshUnread());
    }
  }

  /// Asks the OS for permission to show notifications. Returns whether it
  /// was granted.
  Future<bool> requestPermission() async {
    if (!_ready) return false;
    try {
      final android = _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      if (android != null) {
        return await android.requestNotificationsPermission() ?? false;
      }
      final ios = _plugin
          .resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin
          >();
      return await ios?.requestPermissions(
            alert: true,
            badge: true,
            sound: true,
          ) ??
          false;
    } catch (_) {
      return false;
    }
  }

  // ------------------------------------------------------------- reminders

  Future<({bool enabled, int hour, int minute})> reminderSettings() async {
    final p = await SharedPreferences.getInstance();
    return (
      enabled: p.getBool(_kReminders) ?? false,
      hour: p.getInt(_kHour) ?? 18,
      minute: p.getInt(_kMinute) ?? 0,
    );
  }

  /// Saves the reminder settings and (re)schedules them. Returns false when
  /// the user turned reminders on but the OS refused permission.
  Future<bool> setReminders({
    required bool enabled,
    int? hour,
    int? minute,
  }) async {
    var granted = true;
    if (enabled) granted = await requestPermission();
    final p = await SharedPreferences.getInstance();
    await p.setBool(_kReminders, enabled && granted);
    if (hour != null) await p.setInt(_kHour, hour);
    if (minute != null) await p.setInt(_kMinute, minute);
    await applyReminders();
    return granted;
  }

  Future<void> applyReminders() async {
    if (!_ready) return;
    try {
      for (var i = 0; i < 7; i++) {
        await _plugin.cancel(_reminderBaseId + i);
      }
      final s = await reminderSettings();
      if (!s.enabled) return;
      final now = DateTime.now();
      for (var d = 0; d < 7; d++) {
        var at = DateTime(now.year, now.month, now.day + d, s.hour, s.minute);
        if (!at.isAfter(now)) {
          at = DateTime(now.year, now.month, now.day + d + 7, s.hour, s.minute);
        }
        final msg = _messages[at.weekday - 1];
        await _plugin.zonedSchedule(
          _reminderBaseId + d,
          msg.$1,
          msg.$2,
          tz.TZDateTime.from(at, tz.UTC),
          _details('reminders', 'Study reminders'),
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          matchDateTimeComponents: DateTimeComponents.dayOfWeekAndTime,
        );
      }
    } catch (e) {
      debugPrint('Could not schedule reminders: $e');
    }
  }

  NotificationDetails _details(
    String channel,
    String name, {
    Duration? lifetime = _trayLifetime,
  }) =>
      NotificationDetails(
        android: AndroidNotificationDetails(
          channel,
          name,
          importance: Importance.high,
          priority: Priority.high,
          autoCancel: true,
          timeoutAfter: lifetime?.inMilliseconds,
        ),
        iOS: const DarwinNotificationDetails(),
      );

  // --------------------------------------------------------- announcements

  SupabaseClient get _db => Supabase.instance.client;

  Future<List<Announcement>> fetchAnnouncements({int limit = 50}) async {
    final rows = await _db
        .from('app_announcements')
        .select('id, title, body, created_at')
        .order('created_at', ascending: false)
        .limit(limit);
    return [for (final r in rows) Announcement.fromRow(r)];
  }

  Future<void> send({required String title, required String body}) async {
    await _db.from('app_announcements').insert({
      'title': title.trim(),
      'body': body.trim(),
    });
  }

  Future<void> delete(String id) async {
    await _db.from('app_announcements').delete().eq('id', id);
  }

  /// Everything for the inbox, newest first: team announcements plus the
  /// automatic personal messages (overtaken, streak, inactivity).
  Future<List<Announcement>> fetchInbox({int limit = 50}) async {
    final all = await fetchAnnouncements(limit: limit);
    try {
      final uid = _db.auth.currentUser?.id;
      if (uid != null) {
        final rows = await _db
            .from('user_notifications')
            .select('id, kind, title, body, created_at')
            .eq('user_id', uid)
            .order('created_at', ascending: false)
            .limit(limit);
        all.addAll([for (final r in rows) Announcement.fromRow(r)]);
      }
    } catch (_) {} // table not created yet: announcements still work
    all.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return all.take(limit).toList();
  }

  Future<void> markAllSeen() async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_kSeen, DateTime.now().toUtc().toIso8601String());
    unread.value = 0;
    unawaited(clearDelivered());
    try {
      await _db
          .from('user_notifications')
          .update({'read_at': DateTime.now().toUtc().toIso8601String()})
          .isFilter('read_at', null);
    } catch (_) {}
  }

  Future<void> refreshUnread() async {
    try {
      final p = await SharedPreferences.getInstance();
      final seen = p.getString(_kSeen);
      if (seen == null) {
        // First run: do not flood a new install with old messages.
        await p.setString(_kSeen, DateTime.now().toUtc().toIso8601String());
        unread.value = 0;
        return;
      }
      final rows = await _db
          .from('app_announcements')
          .select('id')
          .gt('created_at', seen);
      var count = rows.length;
      try {
        final mine = await _db
            .from('user_notifications')
            .select('id')
            .isFilter('read_at', null);
        count += mine.length;
      } catch (_) {}
      unread.value = count;
    } catch (_) {}
  }

  Future<void> _startListening() async {
    await refreshUnread();
    if (_channel != null) return;
    final uid = _db.auth.currentUser?.id;
    try {
      if (uid != null) {
        _personalChannel = _db
            .channel('user_notifications_$uid')
            .onPostgresChanges(
              event: PostgresChangeEvent.insert,
              schema: 'public',
              table: 'user_notifications',
              filter: PostgresChangeFilter(
                type: PostgresChangeFilterType.eq,
                column: 'user_id',
                value: uid,
              ),
              callback: (payload) {
                final a = Announcement.fromRow(payload.newRecord);
                unread.value = unread.value + 1;
                // Push display is handled by Firebase Cloud Messaging.
              },
            )
            .subscribe();
      }
    } catch (_) {}
    try {
      _channel = _db
          .channel('app_announcements')
          .onPostgresChanges(
            event: PostgresChangeEvent.insert,
            schema: 'public',
            table: 'app_announcements',
            callback: (payload) {
              final a = Announcement.fromRow(payload.newRecord);
              unread.value = unread.value + 1;
              // Push display is handled by Firebase Cloud Messaging.
            },
          )
          .subscribe();
    } catch (_) {}
  }

  void _stopListening() {
    final c = _channel;
    _channel = null;
    if (c != null) unawaited(_db.removeChannel(c));
    final pc = _personalChannel;
    _personalChannel = null;
    if (pc != null) unawaited(_db.removeChannel(pc));
  }

Future<void> _show(Announcement a) async {
  await showPush(
    id: a.id,
    title: a.title,
    body: a.body,
    kind: a.kind,
  );
}

Future<void> showPush({
  required String id,
  required String title,
  required String body,
  String kind = 'announcement',
}) async {
  if (!_ready || body.isEmpty) return;

  try {
    await _plugin.show(
      id.hashCode & 0x7fffffff,
      title,
      body,
      _details(
        'announcements',
        'Messages from Volt',
        lifetime: _foreground ? _foregroundLifetime : _trayLifetime,
      ),
    );
  } catch (e) {
    debugPrint('Could not display notification: $e');
  }
}
}