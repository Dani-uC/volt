import 'package:flutter_test/flutter_test.dart';
import 'package:volt/lessons/lesson_models.dart';
import 'package:voltsim/voltSim/sim_display_options.dart';
import 'package:voltsim/voltSim/voltSim_Engine/sim_controller.dart';
import 'package:voltsim/voltSim/voltsim_prefs.dart';

void main() {
  test('lesson settings are stored with the window and survive JSON', () {
    const w = WindowSpec(
      circuit: {'components': []},
      settings: {'timeScale': 0.5, 'nodeVoltages': true},
    );
    final back = WindowSpec.fromJson(Map<String, dynamic>.from(w.toJson()));
    expect(back.settings['timeScale'], 0.5);
    expect(back.settings['nodeVoltages'], true);
    expect(w.copyWith(circuit: const {}).settings, w.settings);

    const plain = WindowSpec(circuit: {});
    expect(plain.toJson().containsKey('settings'), isFalse);
  });

  test('scoped display options never touch the user settings', () {
    final user = SimDisplayOptions.instance;
    final before = user.toJson();
    final lesson = SimDisplayOptions.scoped({'nodeVoltages': true});
    lesson.setWireCurrentValues(true);
    expect(lesson.nodeVoltages, isTrue);
    expect(lesson.wireCurrentValues, isTrue);
    expect(user.toJson(), before);
  });

  test('apply and capture round-trip speed, time step and switches', () {
    final sim = SimController();
    final opts = SimDisplayOptions.scoped();
    LessonSimSettings.apply(sim, opts, {
      'timeScale': 0.25,
      'autoTimeStep': true,
      'manualTimeStep': 1e-4,
      'floatingSpeed': true,
    });
    expect(sim.timeScale, 0.25);
    expect(sim.autoTimeStep, isTrue);
    expect(opts.floatingSpeed, isTrue);
    final m = LessonSimSettings.capture(sim, opts);
    expect(m['timeScale'], 0.25);
    expect(m['floatingSpeed'], true);
  });

  test('track reports a change once', () {
    final sim = SimController();
    final opts = SimDisplayOptions.scoped();
    final seen = <Map<String, dynamic>>[];
    final stop = LessonSimSettings.track(sim, opts, seen.add);
    opts.setNodeVoltages(true);
    opts.setNodeVoltages(true);
    expect(seen.length, 1);
    expect(seen.single['nodeVoltages'], true);
    stop();
    opts.setNodeVoltages(false);
    expect(seen.length, 1);
  });

  test('inline scope switch and height survive JSON; default stays out', () {
    const w = WindowSpec(circuit: {}, showScope: true, scopeHeight: 300);
    final back = WindowSpec.fromJson(Map<String, dynamic>.from(w.toJson()));
    expect(back.showScope, isTrue);
    expect(back.scopeHeight, 300);

    const off = WindowSpec(circuit: {});
    expect(off.toJson().containsKey('showScope'), isFalse);
    expect(WindowSpec.fromJson({'circuit': {}, 'scopeHeight': 9999}).scopeHeight,
        480);
  });

  test('panel locks are stored with the window; off stays out of the JSON', () {
    const w = WindowSpec(circuit: {}, lockParts: true, lockSettings: true);
    final back = WindowSpec.fromJson(Map<String, dynamic>.from(w.toJson()));
    expect(back.lockParts, isTrue);
    expect(back.lockSettings, isTrue);
    expect(w.copyWith(lockParts: false).lockSettings, isTrue);

    final off = const WindowSpec(circuit: {}).toJson();
    expect(off.containsKey('lockParts'), isFalse);
    expect(off.containsKey('lockSettings'), isFalse);
  });

  test('simulator type: digital is stored; analog (default) stays out', () {
    const d = WindowSpec(circuit: {}, simulator: 'digital');
    final back = WindowSpec.fromJson(Map<String, dynamic>.from(d.toJson()));
    expect(back.isDigital, isTrue);
    expect(d.copyWith(showScope: true).simulator, 'digital');
    expect(d.copyWith(simulator: 'analog').isDigital, isFalse);
    expect(const WindowSpec(circuit: {}).toJson().containsKey('simulator'),
        isFalse);
    expect(WindowSpec.fromJson({'circuit': {}, 'simulator': 'bogus'}).isDigital,
        isFalse);
  });

  test('simulator type follows a loaded digital circuit', () {
    final w = WindowSpec.fromJson({
      'circuit': {'simulator': 'digital', 'components': []},
    });
    expect(w.isDigital, isTrue);
    expect(WindowSpec.circuitSimulator(w.circuit), 'digital');
    expect(
      WindowSpec.fromJson({
        'circuit': {'simulator': 'digital'},
        'simulator': 'analog',
      }).isDigital,
      isTrue, // the circuit itself is digital, so it can only run there
    );
  });
}
