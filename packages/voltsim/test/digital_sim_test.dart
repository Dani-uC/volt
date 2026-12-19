import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:voltsim/digitalSim/digital_netlist.dart';
import 'package:voltsim/digitalSim/digital_palette.dart';
import 'package:voltsim/digitalSim/digital_sim_controller.dart';
import 'package:voltsim/digitalSim/engine/digital_parts_info.dart';
import 'package:voltsim/digitalSim/engine/logic.dart';
import 'package:voltsim/voltSim/circuit_model.dart';

ComponentDef _def(String type) =>
    kDigitalPalette.firstWhere((d) => d.type == type);

/// Places parts far apart so collision handling never moves them.
class Bench {
  final board = CircuitBoard();
  var _x = 2.0;

  String add(String type) {
    final id = board.addComponent(_def(type), Offset(_x, 2));
    _x += 14;
    return id;
  }

  PlacedComponent c(String id) => board.components[id]!;

  void wire(String a, int pa, String b, int pb) =>
      board.addWire(PinRef(a, pa), PinRef(b, pb));
}

void main() {
  group('palette', () {
    test('every digital part has a valid footprint and unique pin spots', () {
      expect(kDigitalPalette.length, kDigitalParts.length);
      for (final def in kDigitalPalette) {
        final info = kDigitalParts.firstWhere((p) => p.type == def.type);
        expect(def.pins.length, info.pinCount, reason: def.type);
        expect(
          def.pins.toSet().length,
          def.pins.length,
          reason: '${def.type}: two pins share a spot',
        );
        expect(def.defaultRotationQuarterTurns, 0);
        expect(def.engineType, info.engineType);
      }
    });

    test('inputs are on the left and outputs on the right of logic blocks', () {
      for (final info in kDigitalParts) {
        if (info.category == kCatInputs ||
            info.category == kCatOutputs ||
            info.category == kCatMcu) {
          continue; // the MCU board has its own pin layout
        }
        final def = _def(info.type);
        for (var i = 0; i < info.pinCount; i++) {
          final onLeft = def.pins[i].dx == 0;
          final onRight = def.pins[i].dx == def.size.width;
          expect(
            info.isOutputPin(i) ? onRight : onLeft,
            isTrue,
            reason: '${info.type} pin $i',
          );
        }
      }
    });

    test('categories cover every part exactly once and in order', () {
      // the extra "Annotations" group holds the text label, not a part
      final parts = kDigitalCategories.where((e) => e.key != 'Annotations');
      final names = parts.map((e) => e.key).toList();
      expect(names, kDigitalCategoryOrder);
      final all = parts.expand((e) => e.value).toList();
      // Mixed-only parts (the MCU) are not in the Digital mode palette.
      final mixedOnly = kDigitalParts.where((p) => p.category == kCatMcu).length;
      expect(all.length, kDigitalPalette.length - mixedOnly);
      expect(all.map((d) => d.type).toSet().length, all.length);
      for (final e in parts) {
        expect(e.value, isNotEmpty, reason: e.key);
      }
    });

    test('isDigitalDef separates digital from analog definitions', () {
      expect(isDigitalDef(_def('NOT')), isTrue);
      expect(
        isDigitalDef(
          ComponentDef(
            type: 'Resistor',
            size: const Size(6, 2),
            pins: const [Offset(0, 1), Offset(6, 1)],
            engineType: 'resistor',
          ),
        ),
        isFalse,
      );
    });

    test('new parts get readable reference designators', () {
      final b = Bench();
      final ids = {
        'AND (2-input)': 'G1',
        'D flip-flop': 'FF1',
        'Toggle switch': 'SW1',
        'Clock': 'CK1',
        'LED': 'LED1',
        '4-bit counter': 'CNT1',
        'Half adder': 'U1',
      };
      ids.forEach((type, label) {
        expect(b.c(b.add(type)).label, label, reason: type);
      });
      expect(b.c(b.add('AND (2-input)')).label, 'G2');
    });
  });

  group('netlist', () {
    test('toggle -> AND -> LED becomes three connected nets', () {
      final b = Bench();
      final s1 = b.add('Toggle switch');
      final s2 = b.add('Toggle switch');
      final g = b.add('AND (2-input)');
      final led = b.add('LED');
      b.wire(s1, 0, g, 0);
      b.wire(s2, 0, g, 1);
      b.wire(g, 2, led, 0);

      final n = buildDigitalNetlist(b.board);
      expect(n.errors, isEmpty);
      expect(n.netCount, 3);
      expect(n.specs.length, 4);
      final and = n.specs.firstWhere((s) => s.engineType == 'dgAnd');
      expect(and.nets.every((x) => x >= 0), isTrue);
      expect(and.nets.toSet().length, 3);
      expect(n.pinNet[PinRef(led, 0)], and.nets[2]);
      expect(
        n.signals.map((s) => s.name),
        containsAll(['SW1.Y', 'SW2.Y', 'G1.Y']),
      );
    });

    test('unwired pins stay unconnected (-1) and make no net', () {
      final b = Bench();
      final g = b.add('NAND (2-input)');
      final s = b.add('Toggle switch');
      b.wire(s, 0, g, 0);
      final n = buildDigitalNetlist(b.board);
      final nand = n.specs.firstWhere((x) => x.engineType == 'dgNand');
      expect(nand.nets[1], -1);
      expect(nand.nets[2], -1);
      expect(n.netCount, 1);
    });

    test('wires chained through a pin merge into one net', () {
      final b = Bench();
      final s = b.add('Toggle switch');
      final a = b.add('NOT');
      final c = b.add('NOT');
      b.wire(s, 0, a, 0);
      b.wire(s, 0, c, 0);
      final n = buildDigitalNetlist(b.board);
      expect(n.pinNet[PinRef(a, 0)], n.pinNet[PinRef(c, 0)]);
      expect(n.pinNet[PinRef(a, 0)], n.pinNet[PinRef(s, 0)]);
    });

    test('clock nets are flagged for the analyzer', () {
      final b = Bench();
      final k = b.add('Clock');
      final ff = b.add('T flip-flop');
      b.wire(k, 0, ff, 1);
      final n = buildDigitalNetlist(b.board);
      expect(n.signals.where((s) => s.isClock).map((s) => s.name).toList(), [
        'CK1.Y',
      ]);
    });

    test('duplicate labels and analog parts are reported', () {
      final b = Bench();
      final a = b.add('NOT');
      final c = b.add('NOT');
      b.c(c).label = b.c(a).label;
      expect(buildDigitalNetlist(b.board).errors.join(), contains('Duplicate'));

      final b2 = Bench();
      b2.board.addComponent(
        ComponentDef(
          type: 'Resistor',
          size: const Size(6, 2),
          pins: const [Offset(0, 1), Offset(6, 1)],
          engineType: 'resistor',
        ),
        const Offset(2, 2),
      );
      expect(
        buildDigitalNetlist(b2.board).errors.join(),
        contains('not a digital part'),
      );
    });

    test('an empty board is valid', () {
      expect(buildDigitalNetlist(CircuitBoard()).errors, isEmpty);
    });
  });

  group('controller', () {
    /// Toggle -> NOT -> LED
    ({Bench b, DigitalSimController sim, String sw, String not, String led})
    inverter() {
      final b = Bench();
      final sw = b.add('Toggle switch');
      final not = b.add('NOT');
      final led = b.add('LED');
      b.wire(sw, 0, not, 0);
      b.wire(not, 1, led, 0);
      final sim = DigitalSimController()..rebuild(b.board);
      return (b: b, sim: sim, sw: sw, not: not, led: led);
    }

    test('initial values are visible before the sim runs', () {
      final r = inverter();
      r.sim.advanceNs(10);
      expect(r.sim.pinLogic(PinRef(r.led, 0)), Logic.one);
      expect(r.sim.errors, isEmpty);
      expect(r.sim.hasCircuit, isTrue);
      expect(r.sim.running, isFalse);
      r.sim.dispose();
    });

    test(
      'toggling a switch updates the LED immediately, even while paused',
      () {
        final r = inverter();
        r.sim.advanceNs(10);
        expect(r.sim.pinLogic(PinRef(r.led, 0)), Logic.one);

        // Press the floating button: it only edits the board...
        expect(r.sim.floatingToggleLabel(r.b.c(r.sw)), '0');
        r.sim.pressFloatingToggle(r.b.c(r.sw), r.b.board);
        expect(r.b.c(r.sw).params['value'], 1);
        expect(r.sim.floatingToggleLabel(r.b.c(r.sw)), '1');
        expect(r.sim.floatingToggleOn(r.b.c(r.sw)), isTrue);

        // ...and the canvas forwards the change as a live value.
        r.sim.setValue(r.b.c(r.sw).label, 'dgToggle', 1, r.b.board);
        r.sim.advanceNs(10);
        expect(r.sim.pinLogic(PinRef(r.led, 0)), Logic.zero);
        r.sim.dispose();
      },
    );

    test('4-bit input cycles through hex digits', () {
      final b = Bench();
      final i4 = b.add('4-bit input (0-15)');
      final sim = DigitalSimController()..rebuild(b.board);
      final seen = <String>[];
      for (var n = 0; n < 17; n++) {
        seen.add(sim.floatingToggleLabel(b.c(i4))!);
        sim.pressFloatingToggle(b.c(i4), b.board);
      }
      expect(seen.take(3).toList(), ['0', '1', '2']);
      expect(seen[15], 'F');
      expect(seen[16], '0', reason: 'wraps');
      sim.dispose();
    });

    test('a clocked counter drives LEDs through real engine time', () {
      final b = Bench();
      final k = b.add('Clock');
      final cnt = b.add('4-bit counter');
      b.c(k).params['frequencyHz'] = 1000000.0;
      b.wire(k, 0, cnt, 0);
      final leds = [for (var i = 0; i < 4; i++) b.add('LED')];
      for (var i = 0; i < 4; i++) {
        b.wire(cnt, 3 + i, leds[i], 0); // Q0..Q3 -> LEDs
      }
      final sim = DigitalSimController()..rebuild(b.board);
      String count() =>
          [for (final l in leds) sim.pinLogic(PinRef(l, 0))!.symbol].reversed
              .join();

      sim.advanceNs(100);
      expect(count(), '0000');
      sim.advanceNs(3100); // 1 MHz: rising edges at 500, 1500, 2500 ns -> 3
      expect(count(), '0011');
      sim.advanceNs(1000); // edge at 3500 ns -> 4
      expect(count(), '0100');
      expect(sim.timeNs, 4200);
      expect(sim.snapshot!.simTime, closeTo(4.2e-6, 1e-12));
      sim.dispose();
    });

    test('analyzer records transitions of watched signals', () {
      final b = Bench();
      final k = b.add('Clock');
      final t = b.add('T flip-flop');
      final one = b.add('Constant 1');
      b.c(k).params['frequencyHz'] = 1000000.0;
      b.wire(k, 0, t, 1);
      b.wire(one, 0, t, 0);
      final sim = DigitalSimController()..rebuild(b.board);
      sim.advanceNs(6000);
      final clockNet = sim.signals.firstWhere((s) => s.isClock).net;
      final trace = sim.traces[clockNet]!;
      expect(sim.watched, contains(clockNet));
      final rising = trace.where((p) => p.value == Logic.one).length;
      expect(rising, 6);
      expect(
        trace.where((p) => p.value == Logic.zero).length,
        greaterThanOrEqualTo(6),
      );
      sim.dispose();
    });

    test('watch can be toggled and zoom changes the window', () {
      final r = inverter();
      final net = r.sim.signals.first.net;
      final was = r.sim.watched.contains(net);
      r.sim.toggleWatch(net);
      expect(r.sim.watched.contains(net), !was);
      final w = r.sim.windowNs;
      r.sim.zoomIn();
      expect(r.sim.windowNs, w / 2);
      r.sim.zoomOut();
      r.sim.zoomOut();
      expect(r.sim.windowNs, w * 2);
      r.sim.dispose();
    });

    test('stateText, pin levels and colours', () {
      final r = inverter();
      r.sim.advanceNs(10);
      final text = r.sim.stateText(r.b.c(r.not))!;
      expect(text, contains('A=0'));
      expect(text, contains('Y=1'));
      expect(r.sim.pinLevels(r.b.c(r.led)), [1]);
      expect(
        r.sim.logicColorAtPin(PinRef(r.led, 0)),
        DigitalSimController.colorHigh,
      );
      expect(
        r.sim.logicColorAtPin(PinRef(r.sw, 0)),
        DigitalSimController.colorLow,
      );
      expect(
        DigitalSimController.colorOf(Logic.x),
        DigitalSimController.colorUnknown,
      );
      expect(
        DigitalSimController.colorOf(Logic.z),
        DigitalSimController.colorFloating,
      );
      r.sim.dispose();
    });

    test('floating wires show as unknown (X), not as a clean level', () {
      final b = Bench();
      final g = b.add('AND (2-input)');
      final led = b.add('LED');
      final s = b.add('Toggle switch');
      b.wire(s, 0, g, 0);
      b.wire(g, 2, led, 0);
      final sim = DigitalSimController()..rebuild(b.board);
      sim.setValue('SW1', 'dgToggle', 1, b.board);
      sim.advanceNs(10);
      expect(sim.pinLogic(PinRef(led, 0)), Logic.x);
      sim.dispose();
    });

    test('speed presets include real time and labels read well', () {
      final sim = DigitalSimController();
      expect(sim.speed, 1.0);
      expect(DigitalSimController.speedLabel(1.0), '1x');
      expect(DigitalSimController.speedLabel(1000.0), '1000x');
      expect(DigitalSimController.speedLabel(1e-3), '1/1000x');
      sim.setSpeedIndex(99);
      expect(sim.speedIndex, DigitalSimController.speeds.length - 1);
      sim.setSpeedIndex(-5);
      expect(sim.speedIndex, 0);
      sim.dispose();
    });

    test('invalid circuits do not start and explain why', () {
      final b = Bench();
      final a = b.add('NOT');
      final c = b.add('NOT');
      b.c(c).label = b.c(a).label;
      final sim = DigitalSimController()..rebuild(b.board);
      expect(sim.errors, isNotEmpty);
      expect(sim.hasCircuit, isFalse);
      sim.start();
      expect(sim.running, isFalse);
      sim.dispose();
    });

    test('an oscillating circuit stops with an explanation', () {
      final b = Bench();
      final s = b.add('Toggle switch');
      final nand = b.add('NAND (2-input)');
      b.c(nand).params['delayNs'] = 0;
      b.wire(s, 0, nand, 0);
      b.wire(nand, 2, nand, 1);
      final sim = DigitalSimController()..rebuild(b.board);
      sim.advanceNs(10);
      expect(sim.engineError, isNull);
      sim.setValue('SW1', 'dgToggle', 1, b.board);
      expect(sim.engineError, contains('does not settle'));
      sim.dispose();
    });

    test('step advances to the next event and reset restarts at t = 0', () {
      final b = Bench();
      final k = b.add('Clock');
      final led = b.add('LED');
      b.c(k).params['frequencyHz'] = 1000.0;
      b.wire(k, 0, led, 0);
      final sim = DigitalSimController()..rebuild(b.board);
      expect(sim.supportsStepping, isTrue);
      sim.stepOnce();
      expect(sim.timeNs, 500000, reason: 'first rising edge at 500 us');
      sim.stepOnce();
      expect(sim.timeNs, 1000000);
      sim.reset(b.board);
      expect(sim.timeNs, 0);
      expect(sim.running, isFalse);
      sim.dispose();
    });

    test('rebuild keeps the same watched signals by name', () {
      final b = Bench();
      final k = b.add('Clock');
      final led = b.add('LED');
      b.wire(k, 0, led, 0);
      final sim = DigitalSimController()..rebuild(b.board);
      final name = sim.signals.first.name;
      sim.rebuild(b.board);
      expect(sim.signals.first.name, name);
      expect(sim.watched, isNotEmpty);
      sim.dispose();
    });

    test('live parameter keys and SimView defaults', () {
      final sim = DigitalSimController();
      expect(sim.liveParamKey('dgToggle'), 'value');
      expect(sim.liveParamKey('dgInput4'), 'value');
      expect(sim.liveParamKey('dgClock'), 'frequencyHz');
      expect(sim.liveParamKey('dgAnd'), isNull);
      expect(sim.isDigital, isTrue);
      expect(sim.title, contains('Digital'));
      expect(sim.voltageAtPin(const PinRef('a', 0)), isNull);
      sim.dispose();
    });

    test(
      'a real-time run with a fast clock makes progress and can be stopped',
      () async {
        final b = Bench();
        final k = b.add('Clock');
        final led = b.add('LED');
        b.c(k).params['frequencyHz'] = 100.0;
        b.wire(k, 0, led, 0);
        final sim = DigitalSimController()..rebuild(b.board);
        sim.setSpeedIndex(7); // 10x
        sim.start();
        expect(sim.running, isTrue);
        await Future<void>.delayed(const Duration(milliseconds: 400));
        sim.stop();
        expect(sim.running, isFalse);
        // 0.4 s real at 10x ~= 4 s simulated (generous bounds for CI timing)
        expect(sim.snapshot!.simTime, greaterThan(1.0));
        expect(sim.snapshot!.simTime, lessThan(8.0));
        sim.dispose();
      },
    );
  });
}
