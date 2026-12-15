import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../data/volt_repository.dart';
import '../firebase_options.dart';
import 'notification_service.dart';

@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(
  RemoteMessage message,
) async {
  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );
}

class PushNotificationService {
  PushNotificationService._();

  static final PushNotificationService instance =
      PushNotificationService._();

  static const _enabledKey = 'volt_push_notifications_enabled';

  bool _initialized = false;

  StreamSubscription<AuthState>? _authSubscription;
  StreamSubscription<String>? _tokenSubscription;
  StreamSubscription<RemoteMessage>? _messageSubscription;

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  SupabaseClient get _db => Supabase.instance.client;

  Future<bool> isEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_enabledKey) ?? false;
  }

  Future<bool> setEnabled(bool enabled) async {
    if (!_isAndroid) return false;

    final prefs = await SharedPreferences.getInstance();

    if (!enabled) {
      await prefs.setBool(_enabledKey, false);
      await unregisterCurrentDevice();
      return true;
    }

    try {
      final settings =
          await FirebaseMessaging.instance.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );

      final granted =
          settings.authorizationStatus == AuthorizationStatus.authorized;

      if (!granted) {
        await prefs.setBool(_enabledKey, false);
        return false;
      }

      await prefs.setBool(_enabledKey, true);

      if (!DevSession.active.value &&
          _db.auth.currentSession != null) {
        await _registerCurrentToken();
      }

      return true;
    } catch (e) {
      debugPrint('Could not enable Volt push notifications: $e');
      return false;
    }
  }

  Future<void> init() async {
    if (!_isAndroid || _initialized) return;

    try {
      FirebaseMessaging.onBackgroundMessage(
        firebaseMessagingBackgroundHandler,
      );

      _messageSubscription =
          FirebaseMessaging.onMessage.listen(_handleForegroundMessage);

      _tokenSubscription =
          FirebaseMessaging.instance.onTokenRefresh.listen((token) {
        unawaited(_registerToken(token));
      });

      _authSubscription = _db.auth.onAuthStateChange.listen((state) {
        if (state.session != null && !DevSession.active.value) {
          unawaited(_registerCurrentToken());
        }
      });

      _initialized = true;

      if (_db.auth.currentSession != null &&
          !DevSession.active.value) {
        await _registerCurrentToken();
      }

      debugPrint('Volt push notifications initialized.');
    } catch (e) {
      debugPrint('Volt push initialization failed: $e');
    }
  }

  Future<void> _handleForegroundMessage(RemoteMessage message) async {
    final notification = message.notification;

    final title = notification?.title ??
        message.data['title']?.toString() ??
        'Volt';

    final body =
        notification?.body ?? message.data['body']?.toString() ?? '';

    if (body.isEmpty) return;

    final id = message.data['id']?.toString() ??
        message.messageId ??
        DateTime.now().microsecondsSinceEpoch.toString();

    await AppNotifications.instance.showPush(
      id: id,
      title: title,
      body: body,
      kind: message.data['kind']?.toString() ?? 'announcement',
    );
  }

  Future<void> _registerCurrentToken() async {
    if (!_isAndroid || DevSession.active.value) return;
    if (!await isEnabled()) return;

    try {
      final settings =
          await FirebaseMessaging.instance.getNotificationSettings();

      if (settings.authorizationStatus !=
          AuthorizationStatus.authorized) {
        return;
      }

      final token = await FirebaseMessaging.instance.getToken();

      if (token != null) {
        await _registerToken(token);
      }
    } catch (e) {
      debugPrint('Could not obtain Volt FCM token: $e');
    }
  }

  Future<void> _registerToken(String token) async {
    if (!_isAndroid || DevSession.active.value) return;
    if (!await isEnabled()) return;
    if (_db.auth.currentUser == null) return;

    try {
      await _db.rpc(
        'register_device_token',
        params: {
          'p_token': token,
          'p_platform': 'android',
        },
      );

      debugPrint('Volt FCM device token registered.');
    } catch (e) {
      debugPrint('Could not register Volt FCM token: $e');
    }
  }

  /// Call this before signing out, while the Supabase session is active.
  Future<void> unregisterCurrentDevice() async {
    if (!_isAndroid || DevSession.active.value) return;
    if (_db.auth.currentUser == null) return;

    try {
      final token = await FirebaseMessaging.instance.getToken();

      if (token == null) return;

      await _db.rpc(
        'unregister_device_token',
        params: {'p_token': token},
      );

      debugPrint('Volt FCM device token unregistered.');
    } catch (e) {
      debugPrint('Could not unregister Volt FCM token: $e');
    }
  }

  Future<void> dispose() async {
    await _authSubscription?.cancel();
    await _tokenSubscription?.cancel();
    await _messageSubscription?.cancel();

    _authSubscription = null;
    _tokenSubscription = null;
    _messageSubscription = null;

    _initialized = false;
  }
}
