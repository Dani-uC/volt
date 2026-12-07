import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'circuit_model.dart';
import 'circuit_serializer.dart';
import '../digitalSim/digital_sim_controller.dart';
import 'voltSim_Engine/sim_controller.dart';

/// VoltSim settings that survive closing VoltSim and restarting the app:
/// simulation speed and time step (analog), speed (digital). They change
/// only when the user changes them in the settings drawer.
class VoltSimPrefs {
  VoltSimPrefs._();

  static const _kTimeScale = 'voltsim.timeScale';
  static const _kAutoStep = 'voltsim.autoTimeStep';
  static const _kManualStep = 'voltsim.manualTimeStep';
  static const _kDigitalSpeed = 'voltsim.digitalSpeedIndex';

  /// Applies the saved settings to [sim], then keeps saving them whenever
  /// they change. Returns a function that stops the saving (call on
  /// dispose).
  static VoidCallback attach(Listenable sim) {
    var applying = true;
    () async {
      try {
        final p = await SharedPreferences.getInstance();
        if (sim is SimController) {
          final auto = p.getBool(_kAutoStep);
          final step = p.getDouble(_kManualStep);
          final scale = p.getDouble(_kTimeScale);
          if (step != null) sim.setManualTimeStep(step);
          if (auto != null) sim.setAutoTimeStep(auto);
          if (scale != null) sim.setTimeScale(scale);
        } else if (sim is DigitalSimController) {
          final i = p.getInt(_kDigitalSpeed);
          if (i != null) sim.setSpeedIndex(i);
        }
      } catch (_) {
        // Settings are a convenience: defaults are fine if storage fails.
      } finally {
        applying = false;
      }
    }();

    // Snapshot of what was last written, so unrelated notifications (every
    // simulation frame) do not hit storage.
    String? last;
    void save() {
      if (applying) return;
      final String now;
      if (sim is SimController) {
        now = '${sim.timeScale}|${sim.autoTimeStep}|${sim.manualTimeStep}';
      } else if (sim is DigitalSimController) {
        now = '${sim.speedIndex}';
      } else {
        return;
      }
      if (now == last) return;
      last = now;
      unawaited(() async {
        try {
          final p = await SharedPreferences.getInstance();
          if (sim is SimController) {
            await p.setDouble(_kTimeScale, sim.timeScale);
            await p.setBool(_kAutoStep, sim.autoTimeStep);
            await p.setDouble(_kManualStep, sim.manualTimeStep);
          } else if (sim is DigitalSimController) {
            await p.setInt(_kDigitalSpeed, sim.speedIndex);
          }
        } catch (_) {}
      }());
    }

    sim.addListener(save);
    return () => sim.removeListener(save);
  }
}

/// A circuit that was being edited when VoltSim was last closed.
class VoltSimDraft {
  const VoltSimDraft({
    required this.json,
    required this.savedAt,
    this.cloudId,
    this.cloudName,
  });

  final String json;
  final DateTime savedAt;
  final String? cloudId;
  final String? cloudName;
}

/// Autosaves the board while you work, so closing VoltSim by mistake (or the
/// app being killed) never loses a circuit. One draft per simulator.
class VoltSimDrafts {
  VoltSimDrafts._();

  static String _key(String simulator) => 'voltsim.draft.$simulator';

  static Future<VoltSimDraft?> load(String simulator) async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(_key(simulator));
      if (raw == null) return null;
      final m = jsonDecode(raw) as Map<String, dynamic>;
      final json = m['circuit'] as String?;
      if (json == null || json.isEmpty) return null;
      return VoltSimDraft(
        json: json,
        savedAt:
            DateTime.tryParse(m['savedAt'] as String? ?? '') ?? DateTime.now(),
        cloudId: m['cloudId'] as String?,
        cloudName: m['cloudName'] as String?,
      );
    } catch (_) {
      return null;
    }
  }

  static Future<void> save(
    String simulator,
    CircuitBoard board, {
    String? cloudId,
    String? cloudName,
  }) async {
    try {
      // Encode now (synchronously), before the board can change again.
      final payload = board.components.isEmpty && board.notes.isEmpty
          ? null
          : jsonEncode({
              'circuit':
                  encodeCircuit(board, pretty: false, simulator: simulator),
              'savedAt': DateTime.now().toIso8601String(),
              if (cloudId != null) 'cloudId': cloudId,
              if (cloudName != null) 'cloudName': cloudName,
            });
      final p = await SharedPreferences.getInstance();
      if (payload == null) {
        // An empty board is a deliberate "clear": nothing to bring back.
        await p.remove(_key(simulator));
      } else {
        await p.setString(_key(simulator), payload);
      }
    } catch (_) {}
  }

  static Future<void> clear(String simulator) async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.remove(_key(simulator));
    } catch (_) {}
  }
}

/// Saves [board] to its draft a moment after every change (and immediately
/// on [flush]). Create one per VoltSim screen.
class DraftAutosaver {
  DraftAutosaver({
    required this.board,
    required this.simulator,
    required this.source,
    this.delay = const Duration(milliseconds: 700),
  }) {
    board.addListener(_changed);
  }

  final CircuitBoard board;
  final String simulator;

  /// Where the circuit came from in the cloud (id, name), if anywhere.
  final (String, String)? Function() source;
  final Duration delay;

  Timer? _timer;
  bool _dirty = false;
  bool _paused = false;

  void _changed() {
    if (_paused) return;
    _dirty = true;
    _timer?.cancel();
    _timer = Timer(delay, flush);
  }

  /// Ignore changes made inside [body] (e.g. restoring the draft itself).
  void quietly(VoidCallback body) {
    _paused = true;
    try {
      body();
    } finally {
      _paused = false;
    }
  }

  Future<void> flush() async {
    _timer?.cancel();
    if (!_dirty) return;
    _dirty = false;
    final s = source();
    await VoltSimDrafts.save(
      simulator,
      board,
      cloudId: s?.$1,
      cloudName: s?.$2,
    );
  }

  void dispose() {
    board.removeListener(_changed);
    // Save whatever is pending before the screen goes away.
    unawaited(flush());
  }
}
