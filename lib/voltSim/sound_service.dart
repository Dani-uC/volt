import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The app's sound effects (simulator + lesson/badge celebrations).
enum Sfx { add, remove, load, save, error, blown, complete, badge, correct, wrong }

/// Plays short effects (assets/sounds/*.wav). Every failure is swallowed:
/// a platform without audio support must never break the app.
class SoundService {
  SoundService._();
  static final SoundService instance = SoundService._();

  static const _prefsKey = 'sound_enabled';
  static const _appPrefsKey = 'app_sound_enabled';

  /// VoltSim's own switch (in its settings drawer): the simulator's effects.
  final ValueNotifier<bool> enabled = ValueNotifier<bool>(true);

  /// The app-wide switch (Settings screen): lesson, answer and badge sounds.
  /// It does not touch VoltSim, which has its own switch above.
  final ValueNotifier<bool> appEnabled = ValueNotifier<bool>(true);

  static bool _isAppSound(Sfx sfx) =>
      sfx == Sfx.complete ||
      sfx == Sfx.badge ||
      sfx == Sfx.correct ||
      sfx == Sfx.wrong;

  Future<void>? _loading;
  int _mutes = 0;
  final Map<Sfx, AudioPlayer> _players = {};

  /// Reads the saved on/off choice (once). Safe to call from anywhere; every
  /// caller waits for the same read, so [play] never races the saved setting.
  Future<void> ensureLoaded() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      enabled.value = prefs.getBool(_prefsKey) ?? true;
      appEnabled.value = prefs.getBool(_appPrefsKey) ?? true;
    } catch (_) {}
  }

  Future<void> setAppEnabled(bool value) async {
    appEnabled.value = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_appPrefsKey, value);
    } catch (_) {}
  }

  Future<void> setEnabled(bool value) async {
    enabled.value = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefsKey, value);
    } catch (_) {}
  }

  /// Run [body] without sounds (e.g. replacing the whole board on load).
  T quietly<T>(T Function() body) {
    _mutes++;
    try {
      return body();
    } finally {
      _mutes--;
    }
  }

  Future<void> play(Sfx sfx) async {
    // quietly() mutes by wrapping a synchronous block, so this must be checked
    // before the first await, while that block is still running.
    if (_mutes > 0) return;
    await ensureLoaded();
    if (!(_isAppSound(sfx) ? appEnabled.value : enabled.value)) return;
    try {
      final player = _players.putIfAbsent(sfx, () {
        final p = AudioPlayer();
        p.setReleaseMode(ReleaseMode.stop);
        // Answer feedback must land the instant you tap Check: low-latency
        // mode is made for very short effects like these.
        if (sfx == Sfx.correct || sfx == Sfx.wrong) {
          p.setPlayerMode(PlayerMode.lowLatency);
        }
        return p;
      });
      await player.stop();
      await player.play(AssetSource('sounds/${sfx.name}.wav'), volume: 0.8);
    } catch (_) {}
  }
}
