import 'package:flutter_test/flutter_test.dart';

import 'package:voltsim/digitalSim/engine/digital_build.dart';
import 'package:voltsim/digitalSim/engine/digital_circuit.dart';
import 'package:voltsim/digitalSim/engine/digital_elements.dart';
import 'package:voltsim/digitalSim/engine/digital_parts_info.dart';
import 'package:voltsim/digitalSim/engine/logic.dart';

/// Tiny test rig: nets are created by name, parts are added by engine type.
class Rig {
  final Map<String, int> _nets = {};
  final List<DigitalSpec> _specs = [];
  late final DigitalCircuit c;

  int net(String name) => _nets.putIfAbsent(name, () => _nets.length);

  void add(
    String type,
    String label,
    List<String?> nets, [
    Map<String, dynamic> params = const {},
  ]) {
    _specs.add(
      DigitalSpec(type, label, [
        for (final n in nets) n == null ? -1 : net(n),
      ], params),
    );
  }

  Rig build() {
    c = buildDigitalCircuit(_nets.length, _specs);
    return this;
  }

  Logic v(String name) => c.netValue(_nets[name]!);

  InputElement input(String label) =>
      c.elements.firstWhere((e) => e.label == label) as InputElement;

  /// Run [ns] more nanoseconds.
  void run(int ns) => c.advanceTo(c.timeNs + ns);

  /// Set a toggle and let the circuit settle.
  void set(String label, int value, [int settleNs = 50]) {
    input(label).setValue(value);
    run(settleNs);
  }

  String bits(List<String> names) =>
      names.reversed.map((n) => v(n).symbol).join();
}

List<String> _bus(String p, int n) => [for (var i = 0; i < n; i++) '$p$i'];

void main() {
  group('logic values', () {
    test('AND/OR dominance and unknown propagation', () {
      expect(logicAnd([Logic.zero, Logic.x]), Logic.zero);
      expect(logicAnd([Logic.one, Logic.x]), Logic.x);
      expect(logicAnd([Logic.one, Logic.one]), Logic.one);
      expect(logicOr([Logic.one, Logic.x]), Logic.one);
      expect(logicOr([Logic.zero, Logic.x]), Logic.x);
      expect(logicXor([Logic.one, Logic.x]), Logic.x);
      expect(logicNot(Logic.z), Logic.x);
    });

    test('resolution: Z yields, conflicting drivers give X', () {
      expect(resolveLogic(Logic.z, Logic.one), Logic.one);
      expect(resolveLogic(Logic.zero, Logic.zero), Logic.zero);
      expect(resolveLogic(Logic.zero, Logic.one), Logic.x);
      expect(resolveLogic(Logic.x, Logic.zero), Logic.x);
    });
  });

  group('gates', () {
    const truth = <String, List<int>>{
      // type: outputs for inputs 00, 01, 10, 11 (A is the high bit here)
      'dgAnd': [0, 0, 0, 1],
      'dgOr': [0, 1, 1, 1],
      'dgNand': [1, 1, 1, 0],
      'dgNor': [1, 0, 0, 0],
      'dgXor': [0, 1, 1, 0],
      'dgXnor': [1, 0, 0, 1],
    };
    for (final entry in truth.entries) {
      test('${entry.key} truth table', () {
        final r = Rig()
          ..add('dgToggle', 'SA', ['a'])
          ..add('dgToggle', 'SB', ['b'])
          ..add(entry.key, 'G', ['a', 'b', 'y'])
          ..build();
        for (var i = 0; i < 4; i++) {
          r.set('SA', (i >> 1) & 1);
          r.set('SB', i & 1);
          expect(
            r.v('y').symbol,
            '${entry.value[i]}',
            reason: '${entry.key} inputs ${(i >> 1) & 1}${i & 1}',
          );
        }
      });
    }

    test('3-input AND and 4-input OR', () {
      final r = Rig()
        ..add('dgInput4', 'I', ['i0', 'i1', 'i2', 'i3'])
        ..add('dgAnd', 'A3', ['i0', 'i1', 'i2', 'and3'])
        ..add('dgOr', 'O4', ['i0', 'i1', 'i2', 'i3', 'or4'])
        ..build();
      for (var v = 0; v < 16; v++) {
        r.set('I', v);
        expect(r.v('and3').symbol, (v & 7) == 7 ? '1' : '0', reason: '$v');
        expect(r.v('or4').symbol, v != 0 ? '1' : '0', reason: '$v');
      }
    });

    test('NOT, buffer and tri-state', () {
      final r = Rig()
        ..add('dgToggle', 'S', ['a'])
        ..add('dgToggle', 'E', ['en'])
        ..add('dgNot', 'N', ['a', 'na'])
        ..add('dgBuffer', 'B', ['a', 'ba'])
        ..add('dgTristate', 'T', ['a', 'en', 'ty'])
        ..build();
      r.run(20);
      expect(r.v('na'), Logic.one);
      expect(r.v('ty'), Logic.z, reason: 'disabled tri-state floats');
      r.set('S', 1);
      r.set('E', 1);
      expect(r.v('na'), Logic.zero);
      expect(r.v('ba'), Logic.one);
      expect(r.v('ty'), Logic.one);
    });

    test('a floating input gives X, and a dominating 0 still wins', () {
      final r = Rig()
        ..add('dgToggle', 'S', ['a'])
        ..add('dgAnd', 'G', ['a', null, 'y'])
        ..build();
      r.run(20);
      expect(r.v('y'), Logic.zero, reason: '0 AND floating = 0');
      r.set('S', 1);
      expect(r.v('y'), Logic.x, reason: '1 AND floating = X');
    });
  });

  group('timing', () {
    test('propagation delay is exact', () {
      final r = Rig()
        ..add('dgToggle', 'S', ['a'])
        ..add('dgNot', 'N', ['a', 'y'], {'delayNs': 5})
        ..build();
      r.run(10);
      expect(r.v('y'), Logic.one);
      final t0 = r.c.timeNs;
      r.input('S').setValue(1);
      r.c.advanceTo(t0 + 4);
      expect(r.v('y'), Logic.one, reason: 'not yet at +4 ns');
      r.c.advanceTo(t0 + 5);
      expect(r.v('y'), Logic.zero, reason: 'changed at +5 ns');
    });

    test('delay element', () {
      final r = Rig()
        ..add('dgToggle', 'S', ['a'])
        ..add('dgDelay', 'D', ['a', 'y'], {'delayNs': 25})
        ..build();
      r.run(30);
      r.input('S').setValue(1);
      final t0 = r.c.timeNs;
      r.c.advanceTo(t0 + 24);
      expect(r.v('y'), Logic.zero);
      r.c.advanceTo(t0 + 25);
      expect(r.v('y'), Logic.one);
    });

    test('zero-delay feedback is reported as oscillation', () {
      // NAND(en, y) -> y. With en = 0, y = 1. Raising en makes y = NOT y.
      final r = Rig()
        ..add('dgToggle', 'EN', ['en'])
        ..add('dgNand', 'N', ['en', 'y', 'y'], {'delayNs': 0})
        ..build();
      r.run(10);
      expect(r.v('y'), Logic.one);
      expect(() => r.set('EN', 1), throwsA(isA<OscillationError>()));
    });

    test('a ring oscillator with delay oscillates instead of failing', () {
      final r = Rig()
        ..add('dgToggle', 'EN', ['en'])
        ..add('dgNand', 'N', ['en', 'y', 'y'], {'delayNs': 3})
        ..build();
      r.run(10);
      var changes = 0;
      r.c.onNetChange = (n, v, t) => changes++;
      r.set('EN', 1, 100);
      expect(changes, greaterThan(20));
    });

    test(
      'feedback starting from unknown stays unknown (no false oscillation)',
      () {
        final r = Rig()
          ..add('dgNot', 'N', ['a', 'a'], {'delayNs': 0})
          ..build();
        r.run(50);
        expect(r.v('a'), Logic.x);
      },
    );

    test('nextEventTimeNs reflects pending work', () {
      final r = Rig()
        ..add('dgClock', 'CK', ['clk'], {'frequencyHz': 1000.0})
        ..build();
      r.c.start();
      expect(r.c.nextEventTimeNs, isNotNull);
    });
  });

  group('clock', () {
    test('1 kHz 50% clock toggles every 500 us', () {
      final r = Rig()
        ..add('dgClock', 'CK', ['clk'], {'frequencyHz': 1000.0})
        ..build();
      final edges = <(int, Logic)>[];
      r.c.onNetChange = (n, v, t) {
        if (v.isKnown) edges.add((t, v));
      };
      r.c.advanceTo(2500000);
      final rising = edges
          .where((e) => e.$2 == Logic.one)
          .map((e) => e.$1)
          .toList();
      final falling = edges
          .where((e) => e.$2 == Logic.zero)
          .map((e) => e.$1)
          .toList();
      expect(rising.take(2).toList(), [500000, 1500000]);
      expect(falling.skip(1).take(2).toList(), [1000000, 2000000]);
    });

    test('duty cycle is honoured', () {
      final r = Rig()
        ..add(
          'dgClock',
          'CK',
          ['clk'],
          {'frequencyHz': 1000.0, 'dutyPercent': 25.0},
        )
        ..build();
      var high = 0;
      var lastT = 0;
      var level = Logic.z;
      r.c.onNetChange = (n, v, t) {
        if (level == Logic.one) high += t - lastT;
        lastT = t;
        level = v;
      };
      r.c.advanceTo(10000000);
      // 10 periods of 1 ms at 25% => ~2.5 ms high (first period starts low)
      expect(high / 1e6, closeTo(2.5, 0.3));
    });

    test('frequency can be changed live', () {
      final r = Rig()
        ..add('dgClock', 'CK', ['clk'], {'frequencyHz': 1000.0})
        ..build();
      var edges = 0;
      r.c.onNetChange = (n, v, t) {
        if (v == Logic.one) edges++;
      };
      r.c.advanceTo(10000000); // 10 ms at 1 kHz => ~10 rising edges
      final before = edges;
      (r.c.elements.first as ClockElement).setFrequency(10000.0);
      r.c.advanceTo(30000000);
      expect(edges - before, greaterThan(100));
    });
  });

  group('contention and weak drivers', () {
    test('two strong drivers fighting give X', () {
      final r = Rig()
        ..add('dgConst0', 'Z0', ['bus'])
        ..add('dgConst1', 'Z1', ['bus'])
        ..build();
      r.run(5);
      expect(r.v('bus'), Logic.x);
    });

    test('tri-state bus: only the enabled driver counts', () {
      final r = Rig()
        ..add('dgToggle', 'EA', ['ea'])
        ..add('dgToggle', 'EB', ['eb'])
        ..add('dgConst1', 'K1', ['one'])
        ..add('dgConst0', 'K0', ['zero'])
        ..add('dgTristate', 'TA', ['one', 'ea', 'bus'])
        ..add('dgTristate', 'TB', ['zero', 'eb', 'bus'])
        ..build();
      r.run(20);
      expect(r.v('bus'), Logic.z);
      r.set('EA', 1);
      expect(r.v('bus'), Logic.one);
      r.set('EA', 0);
      r.set('EB', 1);
      expect(r.v('bus'), Logic.zero);
      r.set('EA', 1);
      expect(r.v('bus'), Logic.x, reason: 'both enabled -> conflict');
    });

    test('pull-up gives 1 until a strong driver overrides it', () {
      final r = Rig()
        ..add('dgPullUp', 'PU', ['n'])
        ..add('dgToggle', 'S', ['d'])
        ..add('dgToggle', 'E', ['en'])
        ..add('dgTristate', 'T', ['d', 'en', 'n'])
        ..build();
      r.run(20);
      expect(r.v('n'), Logic.one, reason: 'pulled up');
      r.set('E', 1);
      expect(r.v('n'), Logic.zero, reason: 'strong 0 beats weak 1');
      r.set('E', 0);
      expect(r.v('n'), Logic.one, reason: 'released -> pulled up again');
    });
  });

  group('latches and flip-flops', () {
    test('D flip-flop samples on the rising edge only', () {
      final r = Rig()
        ..add('dgToggle', 'D', ['d'])
        ..add('dgToggle', 'CK', ['ck'])
        ..add('dgDff', 'FF', ['d', 'ck', null, null, 'q', 'qn'])
        ..build();
      r.run(20);
      expect(r.v('q'), Logic.zero);
      r.set('D', 1);
      expect(r.v('q'), Logic.zero, reason: 'no clock edge yet');
      r.set('CK', 1);
      expect(r.v('q'), Logic.one, reason: 'captured on rising edge');
      expect(r.v('qn'), Logic.zero);
      r.set('D', 0);
      expect(r.v('q'), Logic.one, reason: 'holds while clock is high');
      r.set('CK', 0);
      expect(r.v('q'), Logic.one, reason: 'falling edge does nothing');
      r.set('CK', 1);
      expect(r.v('q'), Logic.zero);
    });

    test('D flip-flop asynchronous preset and clear', () {
      final r = Rig()
        ..add('dgToggle', 'D', ['d'])
        ..add('dgToggle', 'PRE', ['pre'])
        ..add('dgToggle', 'CLR', ['clr'])
        ..add('dgDff', 'FF', ['d', null, 'pre', 'clr', 'q', 'qn'])
        ..build();
      r.run(20);
      r.set('PRE', 1);
      expect(r.v('q'), Logic.one);
      r.set('PRE', 0);
      expect(r.v('q'), Logic.one, reason: 'stays set');
      r.set('CLR', 1);
      expect(r.v('q'), Logic.zero);
    });

    test('JK flip-flop: hold, set, reset, toggle', () {
      final r = Rig()
        ..add('dgToggle', 'J', ['j'])
        ..add('dgToggle', 'K', ['k'])
        ..add('dgToggle', 'CK', ['ck'])
        ..add('dgJkff', 'FF', ['j', 'k', 'ck', null, null, 'q', 'qn'])
        ..build();
      void pulse() {
        r.set('CK', 1);
        r.set('CK', 0);
      }

      r.run(20);
      pulse();
      expect(r.v('q'), Logic.zero, reason: 'J=K=0 holds');
      r.set('J', 1);
      pulse();
      expect(r.v('q'), Logic.one, reason: 'J=1 sets');
      r.set('J', 0);
      r.set('K', 1);
      pulse();
      expect(r.v('q'), Logic.zero, reason: 'K=1 resets');
      r.set('J', 1);
      pulse();
      expect(r.v('q'), Logic.one, reason: 'J=K=1 toggles');
      pulse();
      expect(r.v('q'), Logic.zero);
    });

    test('T flip-flop divides the clock by two', () {
      final r = Rig()
        ..add('dgConst1', 'T', ['t'])
        ..add('dgToggle', 'CK', ['ck'])
        ..add('dgTff', 'FF', ['t', 'ck', null, 'q', 'qn'])
        ..build();
      r.run(20);
      final seen = <String>[];
      for (var i = 0; i < 6; i++) {
        r.set('CK', 1);
        seen.add(r.v('q').symbol);
        r.set('CK', 0);
      }
      expect(seen.join(), '101010');
    });

    test('SR latch set, reset and hold', () {
      final r = Rig()
        ..add('dgToggle', 'S', ['s'])
        ..add('dgToggle', 'R', ['r'])
        ..add('dgSrLatch', 'L', ['s', 'r', 'q', 'qn'])
        ..build();
      r.run(20);
      r.set('S', 1);
      expect(r.v('q'), Logic.one);
      r.set('S', 0);
      expect(r.v('q'), Logic.one, reason: 'holds');
      r.set('R', 1);
      expect(r.v('q'), Logic.zero);
      r.set('R', 0);
      expect(r.v('q'), Logic.zero);
      expect(r.v('qn'), Logic.one);
    });

    test('D latch is transparent while enabled', () {
      final r = Rig()
        ..add('dgToggle', 'D', ['d'])
        ..add('dgToggle', 'EN', ['en'])
        ..add('dgDLatch', 'L', ['d', 'en', 'q', 'qn'])
        ..build();
      r.run(20);
      r.set('D', 1);
      expect(r.v('q'), Logic.zero, reason: 'closed');
      r.set('EN', 1);
      expect(r.v('q'), Logic.one, reason: 'transparent');
      r.set('D', 0);
      expect(r.v('q'), Logic.zero, reason: 'follows D');
      r.set('D', 1);
      r.set('EN', 0);
      r.set('D', 0);
      expect(r.v('q'), Logic.one, reason: 'latched');
    });

    test(
      'pipeline of flip-flops shifts one stage per edge, even at zero delay',
      () {
        for (final delay in [0, 1]) {
          final r = Rig()
            ..add('dgToggle', 'D', ['d'])
            ..add('dgToggle', 'CK', ['ck'])
            ..add(
              'dgDff',
              'F1',
              ['d', 'ck', null, null, 'q1', null],
              {'delayNs': delay},
            )
            ..add(
              'dgDff',
              'F2',
              ['q1', 'ck', null, null, 'q2', null],
              {'delayNs': delay},
            )
            ..add(
              'dgDff',
              'F3',
              ['q2', 'ck', null, null, 'q3', null],
              {'delayNs': delay},
            )
            ..build();
          r.run(20);
          r.set('D', 1);
          r.set('CK', 1);
          r.set('CK', 0);
          expect(
            r.bits(['q1', 'q2', 'q3']),
            '001',
            reason: 'delay=$delay edge 1',
          );
          r.set('D', 0);
          r.set('CK', 1);
          r.set('CK', 0);
          expect(
            r.bits(['q1', 'q2', 'q3']),
            '010',
            reason: 'delay=$delay edge 2',
          );
          r.set('CK', 1);
          r.set('CK', 0);
          expect(
            r.bits(['q1', 'q2', 'q3']),
            '100',
            reason: 'delay=$delay edge 3',
          );
        }
      },
    );

    test('ripple counter built from T flip-flops counts in binary', () {
      final r = Rig()
        ..add('dgConst1', 'T', ['t'])
        ..add('dgToggle', 'CK', ['ck'])
        ..add('dgTff', 'F0', ['t', 'ck', null, 'q0', 'n0'])
        ..add('dgTff', 'F1', ['t', 'n0', null, 'q1', 'n1'])
        ..add('dgTff', 'F2', ['t', 'n1', null, 'q2', 'n2'])
        ..build();
      r.run(20);
      for (var i = 1; i <= 9; i++) {
        r.set('CK', 1);
        r.set('CK', 0);
        expect(
          r.bits(['q0', 'q1', 'q2']),
          (i % 8).toRadixString(2).padLeft(3, '0'),
          reason: 'after $i pulses',
        );
      }
    });
  });

  group('registers, counters, memory', () {
    test('4-bit counter counts, wraps, enables and clears', () {
      final r = Rig()
        ..add('dgToggle', 'CK', ['ck'])
        ..add('dgToggle', 'EN', ['en'])
        ..add('dgToggle', 'CLR', ['clr'])
        ..add('dgCounter4', 'C', ['ck', 'en', 'clr', ..._bus('q', 4), 'co'])
        ..build();
      r.set('EN', 1);
      void tick() {
        r.set('CK', 1);
        r.set('CK', 0);
      }

      for (var i = 1; i <= 18; i++) {
        tick();
        expect(
          r.bits(_bus('q', 4)),
          (i % 16).toRadixString(2).padLeft(4, '0'),
          reason: 'count $i',
        );
      }
      r.set('EN', 0);
      final held = r.bits(_bus('q', 4));
      tick();
      expect(r.bits(_bus('q', 4)), held, reason: 'EN=0 holds');
      r.set('CLR', 1);
      expect(r.bits(_bus('q', 4)), '0000');
    });

    test('counter carry-out and modulus 10', () {
      final r = Rig()
        ..add('dgToggle', 'CK', ['ck'])
        ..add(
          'dgCounter4',
          'C',
          ['ck', null, null, ..._bus('q', 4), 'co'],
          {'modulus': 10},
        )
        ..build();
      r.run(20);
      final seen = <int>[];
      for (var i = 0; i < 12; i++) {
        r.set('CK', 1);
        r.set('CK', 0);
        seen.add(int.parse(r.bits(_bus('q', 4)), radix: 2));
        if (seen.last == 9) expect(r.v('co'), Logic.one);
      }
      expect(seen, [1, 2, 3, 4, 5, 6, 7, 8, 9, 0, 1, 2]);
    });

    test('4-bit register loads on the clock edge when enabled', () {
      final r = Rig()
        ..add('dgInput4', 'DIN', _bus('d', 4))
        ..add('dgToggle', 'CK', ['ck'])
        ..add('dgToggle', 'EN', ['en'])
        ..add('dgRegister4', 'R', [
          ..._bus('d', 4),
          'ck',
          'en',
          null,
          ..._bus('q', 4),
        ])
        ..build();
      r.run(20);
      r.set('DIN', 0xA);
      r.set('CK', 1);
      r.set('CK', 0);
      expect(r.bits(_bus('q', 4)), '0000', reason: 'EN low');
      r.set('EN', 1);
      r.set('CK', 1);
      r.set('CK', 0);
      expect(r.bits(_bus('q', 4)), '1010');
      r.set('DIN', 0x5);
      expect(r.bits(_bus('q', 4)), '1010', reason: 'holds until next edge');
    });

    test('shift register moves bits along and serial-in works', () {
      final r = Rig()
        ..add('dgToggle', 'SER', ['ser'])
        ..add('dgToggle', 'CK', ['ck'])
        ..add('dgShift4', 'SH', ['ser', 'ck', null, ..._bus('q', 4)])
        ..build();
      r.run(20);
      r.set('SER', 1);
      r.set('CK', 1);
      r.set('CK', 0);
      r.set('SER', 0);
      expect(r.bits(_bus('q', 4)), '0001');
      for (final expected in ['0010', '0100', '1000', '0000']) {
        r.set('CK', 1);
        r.set('CK', 0);
        expect(r.bits(_bus('q', 4)), expected);
      }
    });

    test('ROM returns the programmed word', () {
      final r = Rig()
        ..add('dgInput4', 'A', _bus('a', 4))
        ..add(
          'dgRom16x4',
          'ROM',
          [..._bus('a', 4), ..._bus('y', 4)],
          {'w0': 3, 'w1': 7, 'w2': 0xA, 'w15': 0xF},
        )
        ..build();
      for (final (addr, word) in [
        (0, 3),
        (1, 7),
        (2, 0xA),
        (3, 0),
        (15, 0xF),
      ]) {
        r.set('A', addr);
        expect(
          int.parse(r.bits(_bus('y', 4)), radix: 2),
          word,
          reason: 'addr $addr',
        );
      }
    });

    test('RAM writes on the clock edge only when WE is high', () {
      final r = Rig()
        ..add('dgInput4', 'A', _bus('a', 4))
        ..add('dgInput4', 'D', _bus('d', 4))
        ..add('dgToggle', 'WE', ['we'])
        ..add('dgToggle', 'CK', ['ck'])
        ..add('dgRam16x4', 'M', [
          ..._bus('a', 4),
          ..._bus('d', 4),
          'we',
          'ck',
          ..._bus('q', 4),
        ])
        ..build();
      int q() => int.parse(r.bits(_bus('q', 4)), radix: 2);
      r.run(20);
      r.set('A', 5);
      r.set('D', 9);
      r.set('CK', 1);
      r.set('CK', 0);
      expect(q(), 0, reason: 'WE low: no write');
      r.set('WE', 1);
      r.set('CK', 1);
      r.set('CK', 0);
      expect(q(), 9, reason: 'written');
      r.set('A', 6);
      expect(q(), 0, reason: 'other address is empty');
      r.set('A', 5);
      expect(q(), 9, reason: 'data persisted');
    });
  });

  group('combinational blocks', () {
    test('4-bit adder is correct for all 512 input combinations', () {
      final r = Rig()
        ..add('dgInput4', 'A', _bus('a', 4))
        ..add('dgInput4', 'B', _bus('b', 4))
        ..add('dgToggle', 'CIN', ['cin'])
        ..add('dgAdder4', 'ADD', [
          ..._bus('a', 4),
          ..._bus('b', 4),
          'cin',
          ..._bus('s', 4),
          'cout',
        ])
        ..build();
      r.run(20);
      for (var a = 0; a < 16; a++) {
        for (var b = 0; b < 16; b++) {
          for (var cin = 0; cin < 2; cin++) {
            r.input('A').setValue(a);
            r.input('B').setValue(b);
            r.input('CIN').setValue(cin);
            r.run(20);
            final sum = a + b + cin;
            final got = int.parse(
              r.v('cout').symbol + r.bits(_bus('s', 4)),
              radix: 2,
            );
            expect(got, sum, reason: '$a + $b + $cin');
          }
        }
      }
    });

    test('half and full adder', () {
      final r = Rig()
        ..add('dgInput4', 'I', ['a', 'b', 'c', 'unused'])
        ..add('dgHalfAdder', 'HA', ['a', 'b', 'hs', 'hc'])
        ..add('dgFullAdder', 'FA', ['a', 'b', 'c', 'fs', 'fco'])
        ..build();
      for (var v = 0; v < 8; v++) {
        r.set('I', v);
        final a = v & 1, b = (v >> 1) & 1, c = (v >> 2) & 1;
        expect(r.v('hs').symbol, '${(a + b) & 1}');
        expect(r.v('hc').symbol, '${(a + b) >> 1}');
        expect(r.v('fs').symbol, '${(a + b + c) & 1}');
        expect(r.v('fco').symbol, '${(a + b + c) >> 1}');
      }
    });

    test('comparator', () {
      final r = Rig()
        ..add('dgInput4', 'A', _bus('a', 4))
        ..add('dgInput4', 'B', _bus('b', 4))
        ..add('dgComparator4', 'CMP', [
          ..._bus('a', 4),
          ..._bus('b', 4),
          'lt',
          'eq',
          'gt',
        ])
        ..build();
      r.run(20);
      for (final (a, b) in [(3, 5), (7, 7), (12, 4), (0, 15), (15, 15)]) {
        r.input('A').setValue(a);
        r.input('B').setValue(b);
        r.run(20);
        expect(r.v('lt').symbol, a < b ? '1' : '0', reason: '$a<$b');
        expect(r.v('eq').symbol, a == b ? '1' : '0', reason: '$a==$b');
        expect(r.v('gt').symbol, a > b ? '1' : '0', reason: '$a>$b');
      }
    });

    test('multiplexers and demultiplexers', () {
      final r = Rig()
        ..add('dgInput4', 'D', ['d0', 'd1', 'd2', 'd3'])
        ..add('dgInput4', 'S', ['s0', 's1', 'u1', 'u2'])
        ..add('dgMux2', 'M2', ['d0', 'd1', 's0', 'y2'])
        ..add('dgMux4', 'M4', ['d0', 'd1', 'd2', 'd3', 's0', 's1', 'y4'])
        ..add('dgDemux4', 'X4', ['d0', 's0', 's1', 'x0', 'x1', 'x2', 'x3'])
        ..build();
      r.run(20);
      for (var d = 0; d < 16; d++) {
        for (var s = 0; s < 4; s++) {
          r.input('D').setValue(d);
          r.input('S').setValue(s);
          r.run(20);
          final bits = [for (var i = 0; i < 4; i++) (d >> i) & 1];
          expect(r.v('y4').symbol, '${bits[s]}', reason: 'mux4 d=$d s=$s');
          expect(r.v('y2').symbol, '${bits[s & 1]}', reason: 'mux2 d=$d s=$s');
          for (var i = 0; i < 4; i++) {
            expect(
              r.v('x$i').symbol,
              i == s ? '${bits[0]}' : '0',
              reason: 'demux4 d=$d s=$s out=$i',
            );
          }
        }
      }
    });

    test('decoder 2-to-4 and 3-to-8 with enable', () {
      final r = Rig()
        ..add('dgInput4', 'A', ['a0', 'a1', 'a2', 'en'])
        ..add('dgDecoder2', 'D2', ['a0', 'a1', 'en', ..._bus('y', 4)])
        ..add('dgDecoder3', 'D3', ['a0', 'a1', 'a2', 'en', ..._bus('z', 8)])
        ..build();
      for (var v = 0; v < 16; v++) {
        r.set('A', v);
        final addr = v & 7;
        final en = (v >> 3) & 1;
        for (var i = 0; i < 8; i++) {
          expect(
            r.v('z$i').symbol,
            (en == 1 && i == addr) ? '1' : '0',
            reason: 'dec3 v=$v out=$i',
          );
        }
        for (var i = 0; i < 4; i++) {
          expect(
            r.v('y$i').symbol,
            (en == 1 && i == (v & 3)) ? '1' : '0',
            reason: 'dec2 v=$v out=$i',
          );
        }
      }
    });

    test('priority encoder', () {
      final r = Rig()
        ..add('dgInput4', 'I', _bus('i', 4))
        ..add('dgEncoder4', 'E', [..._bus('i', 4), 'a0', 'a1', 'v'])
        ..build();
      for (var v = 0; v < 16; v++) {
        r.set('I', v);
        if (v == 0) {
          expect(r.v('v'), Logic.zero);
          continue;
        }
        final top = [
          for (var i = 0; i < 4; i++)
            if ((v >> i) & 1 == 1) i,
        ].last;
        expect(r.v('v'), Logic.one);
        expect(
          int.parse(r.v('a1').symbol + r.v('a0').symbol, radix: 2),
          top,
          reason: '$v',
        );
      }
    });

    test('BCD to 7-segment decodes every hex digit', () {
      final r = Rig()
        ..add('dgInput4', 'D', _bus('d', 4))
        ..add('dgBcd7Seg', 'B', [
          ..._bus('d', 4),
          'a',
          'b',
          'c',
          'd7',
          'e',
          'f',
          'g',
        ])
        ..build();
      const segs = ['a', 'b', 'c', 'd7', 'e', 'f', 'g'];
      for (var v = 0; v < 16; v++) {
        r.set('D', v);
        final got = [for (final s in segs) r.v(s).symbol].join();
        expect(
          got,
          kSevenSegPatterns[v].replaceAll('0', '0'),
          reason: 'digit $v',
        );
      }
      // spot-check against well-known patterns: 8 lights every segment, 1 only b,c
      r.set('D', 8);
      expect([for (final s in segs) r.v(s).symbol].join(), '1111111');
      r.set('D', 1);
      expect([for (final s in segs) r.v(s).symbol].join(), '0110000');
    });
  });

  group('whole-circuit scenarios', () {
    test('a clocked counter drives a 7-segment decoder', () {
      final r = Rig()
        ..add('dgClock', 'CK', ['ck'], {'frequencyHz': 1e6})
        ..add(
          'dgCounter4',
          'C',
          ['ck', null, null, ..._bus('q', 4), 'co'],
          {'modulus': 10},
        )
        ..add('dgBcd7Seg', 'B', [
          ..._bus('q', 4),
          'a',
          'b',
          'c',
          'd7',
          'e',
          'f',
          'g',
        ])
        ..build();
      // 1 MHz clock: rising edges at 500 ns, 1500 ns, ...
      r.c.advanceTo(3200); // 3 rising edges
      expect(int.parse(r.bits(_bus('q', 4)), radix: 2), 3);
      expect(
        [
          for (final s in ['a', 'b', 'c', 'd7', 'e', 'f', 'g']) r.v(s).symbol,
        ].join(),
        kSevenSegPatterns[3],
      );
    });

    test('the engine is deterministic: two runs give identical traces', () {
      List<String> trace() {
        final r = Rig()
          ..add('dgClock', 'CK', ['ck'], {'frequencyHz': 250000.0})
          ..add('dgCounter4', 'C', ['ck', null, null, ..._bus('q', 4), 'co'])
          ..add('dgXor', 'X', ['q0', 'q1', 'x'])
          ..build();
        final out = <String>[];
        r.c.onNetChange = (n, v, t) => out.add('$t:$n:${v.symbol}');
        r.c.advanceTo(100000);
        return out;
      }

      expect(trace(), trace());
    });

    test('advanceTo respects the work cap', () {
      final r = Rig()
        ..add('dgClock', 'CK', ['ck'], {'frequencyHz': 1e6})
        ..build();
      final reached = r.c.advanceTo(1000000, maxInstants: 50);
      expect(reached, lessThan(1000000));
      expect(r.c.advanceTo(1000000), 1000000);
    });
  });

  group('part table', () {
    test('every part builds an element with the right pin count', () {
      for (final info in kDigitalParts) {
        final e = buildDigitalElement(info.engineType, 'U1', [
          for (var i = 0; i < info.pinCount; i++) i,
        ], Map<String, dynamic>.of(info.params));
        expect(e, isNotNull, reason: info.type);
        expect(e!.pins.length, info.pinCount, reason: info.type);
      }
    });

    test('wrong pin count is rejected', () {
      expect(buildDigitalElement('dgAnd', 'U', [0, 1], const {}), isNull);
    });

    test('engine types and display names are unique', () {
      final types = kDigitalParts.map((p) => p.engineType).toList();
      // gates share an engine type across 2/3/4-input variants by design
      final names = kDigitalParts.map((p) => p.type).toList();
      expect(names.toSet().length, names.length);
      expect(types.toSet().length, lessThan(types.length));
      expect(kDigitalParts.length, greaterThanOrEqualTo(50));
    });

    test('no part has duplicate pin names', () {
      for (final p in kDigitalParts) {
        expect(p.pinNames.toSet().length, p.pinNames.length, reason: p.type);
      }
    });

    test('unknown part type is rejected by the builder', () {
      expect(
        () => buildDigitalCircuit(1, [
          const DigitalSpec('dgNope', 'U', [0]),
        ]),
        throwsArgumentError,
      );
    });
  });
}
