import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// One supported UI / lesson language.
class VoltLanguage {
  const VoltLanguage(this.code, this.nativeName);
  final String code;
  final String nativeName;
  Locale get locale => Locale(code);
}

/// To add a language later: add it here, add `app_<code>.arb`, and (for lessons)
/// translate rows into `*_translations`. Nothing else needs restructuring.
const List<VoltLanguage> kVoltLanguages = [
  VoltLanguage('en', 'English'),
  VoltLanguage('fr', 'Français'),
  VoltLanguage('es', 'Español'),
  VoltLanguage('pt', 'Português'),
  VoltLanguage('ja', '日本語'),
  VoltLanguage('de', 'Deutsch'),
];

const Locale kFallbackLocale = Locale('en');

List<Locale> get kSupportedLocales => [for (final l in kVoltLanguages) l.locale];

/// Holds the active app language.
///
/// First launch: use the device language when supported, otherwise English.
/// A manual choice is stored separately and always wins afterwards, so device
/// detection never overrides it.
class LocaleController extends ChangeNotifier {
  static const _manualKey = 'volt.locale.manual';

  Locale _locale = kFallbackLocale;
  Locale get locale => _locale;
  String get languageCode => _locale.languageCode;

  bool _manual = false;
  bool get hasManualChoice => _manual;

  /// Call once before runApp.
  Future<void> load() async {
    String? saved;
    try {
      final prefs = await SharedPreferences.getInstance();
      saved = prefs.getString(_manualKey);
    } catch (_) {/* fall through to device detection */}
    if (saved != null && _isSupported(saved)) {
      _manual = true;
      _locale = Locale(saved);
    } else {
      _manual = false;
      _locale = _detectDeviceLocale();
    }
  }

  /// User picked a language in Settings: apply now, persist, never auto-override.
  Future<void> setLocale(Locale locale) async {
    if (!_isSupported(locale.languageCode)) return;
    final next = Locale(locale.languageCode);
    final changed = next != _locale;
    _locale = next;
    _manual = true;
    if (changed) notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_manualKey, next.languageCode);
    } catch (_) {/* still applied for this session */}
  }

  static bool _isSupported(String code) =>
      kVoltLanguages.any((l) => l.code == code);

  static Locale _detectDeviceLocale() {
    for (final l in PlatformDispatcher.instance.locales) {
      if (_isSupported(l.languageCode)) return Locale(l.languageCode);
    }
    return kFallbackLocale;
  }
}

final localeController = LocaleController();
