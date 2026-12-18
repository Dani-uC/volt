import 'package:flutter/foundation.dart'
    show kIsWeb, defaultTargetPlatform, TargetPlatform, debugPrint;
import 'package:purchases_flutter/purchases_flutter.dart';

import '../data/volt_repository.dart' show supabase;

/// RevenueCat public Android SDK key (starts with "goog_"). It is safe to ship
/// in the app. Never put the secret key here.
const revenueCatAndroidKey = '';

/// Buys and restores Volt Plus. Whether someone HAS Plus is decided by the
/// server (volt_plans), never by the app.
class SubscriptionService {
  SubscriptionService._();

  static bool get available =>
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android &&
      revenueCatAndroidKey.isNotEmpty;

  /// Ties RevenueCat to the signed-in Volt account before any store call.
  static Future<void> _identify() async {
    final user = supabase.auth.currentUser;
    if (user == null) throw StateError('Not signed in');
    if (!await Purchases.isConfigured) {
      await Purchases.configure(
        PurchasesConfiguration(revenueCatAndroidKey)..appUserID = user.id,
      );
    } else if (await Purchases.appUserID != user.id) {
      await Purchases.logIn(user.id);
    }
  }

  static Future<List<Package>> packages() async {
    await _identify();
    final offerings = await Purchases.getOfferings();
    return offerings.current?.availablePackages ?? const [];
  }

  static Future<void> buy(Package package) async {
    await _identify();
    await Purchases.purchase(PurchaseParams.package(package));
  }

  static Future<void> restore() async {
    await _identify();
    await Purchases.restorePurchases();
  }

  /// Asks the server to check the store now instead of waiting for the webhook.
  static Future<void> sync() async {
    try {
      await supabase.functions.invoke('sync-plan');
    } catch (e) {
      debugPrint('Plan sync failed: $e');
    }
  }

  static Future<bool> hasPlus() async {
    final user = supabase.auth.currentUser;
    if (user == null) return false;
    final row = await supabase
        .from('volt_plans')
        .select('expires_at')
        .eq('user_id', user.id)
        .maybeSingle();
    if (row == null) return false;
    final ends = DateTime.tryParse(row['expires_at'] as String? ?? '');
    return ends == null || ends.isAfter(DateTime.now());
  }
}
