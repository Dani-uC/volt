import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The simulator's sound effects.
enum Sfx { add, remove, load, save, error, blown }

/// Plays short effects (assets/sounds/*.wav). Every failure is swallowed:
/// a platform without audio support must never break the simulator.
class SoundService {
  SoundService._();
  static final SoundService instance = SoundService._();

  static const _prefsKey = 'sound_enabled';

  /// Listen to this for the settings switch.
  final ValueNotifier<bool> enabled = ValueNotifier<bool>(true);

  bool _loaded = false;
  int _mutes = 0;
  final Map<Sfx, AudioPlayer> _players = {};

  /// Reads the saved on/off choice (once).
  Future<void> ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      enabled.value = prefs.getBool(_prefsKey) ?? true;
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
    if (!enabled.value || _mutes > 0) return;
    try {
      final player = _players.putIfAbsent(sfx, () {
        final p = AudioPlayer();
        p.setReleaseMode(ReleaseMode.stop);
        return p;
      });
      await player.stop();
      await player.play(AssetSource('sounds/${sfx.name}.wav'), volume: 0.8);
    } catch (_) {}
  }
}
