import 'package:flutter_test/flutter_test.dart';

import 'package:voltsim/digitalSim/engine/digital_build.dart';
import 'package:voltsim/digitalSim/engine/digital_circuit.dart';
import 'package:voltsim/digitalSim/engine/logic.dart';
import 'package:voltsim/mcu/mcu_examples.dart';
import 'package:voltsim/mcu/mcu_lang.dart';
import 'package:voltsim/mcu/mcu_runtime.dart';

class _FakeIo implements McuIo {
  final List<String> calls = [];
  final StringBuffer serial = StringBuffer();
  int now = 0;

  @override
  int get nowNs => now;
  @override
  void pinMode(int pin, int mode, int delayNs) => calls.add('mode $pin $mode');
  @override
  void digitalWrite(int pin, int value, int delayNs) =>
      calls.add('write $pin $value');
  @override
  int digitalRead(int pin) => 0;
  @override
  int analogRead(int pin) => 0;
  @override
  void analogWrite(int pin, int duty, int delayNs) =>
      calls.add('pwm $pin $duty');
  @override
  void tone(int pin, int hz, int durationMs, int delayNs) {}
  @override
  void noTone(int pin, int delayNs) {}
  @override
  void serialWrite(String text) => serial.write(text);
  @override
  int serialAvailable() => 0;
  @override
  int serialRead() => -1;
  @override
  int serialPeek() => -1;
}

/// Runs [source] until it has waited [steps] times, returning the waits.
({List<int> waits, _FakeIo io}) _run(String source, int steps) {
  final result = compileSketch(source);
  expect(result.errors.map((d) => d.toString()), isEmpty);
  final io = _FakeIo();
  final it = McuInterpreter(result.program!, io).run().iterator;
  final waits = <int>[];
  for (var i = 0; i < steps; i++) {
    expect(it.moveNext(), isTrue);
    waits.add(it.current);
  }
  return (waits: waits, io: io);
}

void main() {
  group('compile', () {
    test('every bundled example compiles without errors', () {
      for (final ex in kMcuExamples) {
        final r = compileSketch(ex.code);
        expect(r.errors.map((d) => '${ex.name}: $d'), isEmpty);
      }
    });

    test('reports an undeclared variable with its line', () {
      final r = compileSketch('void setup() {}\nvoid loop() {\n  x = 5;\n}\n');
      expect(r.ok, isFalse);
      expect(r.errors.first.line, 3);
      expect(r.errors.first.message, contains("'x'"));
    });

    test('reports a missing semicolon', () {
      final r = compileSketch('void setup() {\n  int a = 1\n}\nvoid loop() {}\n');
      expect(r.ok, isFalse);
      expect(r.errors.first.message, contains("';'"));
    });

    test('needs setup and loop', () {
      final r = compileSketch('int a = 1;');
      expect(r.ok, isFalse);
      expect(r.errors.map((d) => d.message).join(' '), contains('setup'));
      expect(r.errors.map((d) => d.message).join(' '), contains('loop'));
    });

    test('wrong argument count is an error', () {
      final r = compileSketch(
        'void setup() { pinMode(13); }\nvoid loop() {}\n',
      );
      expect(r.ok, isFalse);
    });

    test('#define constants work', () {
      final r = compileSketch(
        '#define LED 7\nvoid setup() { pinMode(LED, OUTPUT); }\nvoid loop() {}\n',
      );
      expect(r.ok, isTrue);
    });
  });

  group('interpreter', () {
    test('blink writes the pin and waits 500 ms between writes', () {
      final r = _run(kMcuStarterSketch, 2);
      expect(r.io.calls.take(3).toList(), ['mode 13 1', 'write 13 1', 'write 13 0']);
      // First wait is delay(500) plus a few microseconds of work.
      expect(r.waits[0], greaterThan(500000000));
      expect(r.waits[0], lessThan(500200000));
      expect(r.waits[1], greaterThan(500000000));
      expect(r.waits[1], lessThan(500200000));
    });

    test('int wraps like a 16-bit Arduino int', () {
      final r = _run(
        'int x = 32767;\nvoid setup() { x++; Serial.println(x); }\n'
        'void loop() { delay(1000); }\n',
        1,
      );
      expect(r.io.serial.toString(), '-32768\n');
    });

    test('functions, recursion, arrays and printing', () {
      final r = _run(
        'int fact(int n) { if (n <= 1) return 1; return n * fact(n - 1); }\n'
        'int data[4] = {3, 1, 4, 1};\n'
        'void setup() {\n'
        '  int sum = 0;\n'
        '  for (int i = 0; i < 4; i++) { sum += data[i]; }\n'
        '  Serial.println(fact(5));\n'
        '  Serial.println(sum);\n'
        '  Serial.println(3.14159, 3);\n'
        '  Serial.println(255, HEX);\n'
        '  Serial.println("hi " + String(7));\n'
        '}\n'
        'void loop() { delay(1000); }\n',
        1,
      );
      expect(r.io.serial.toString(), '120\n9\n3.142\nFF\nhi 7\n');
    });

    test('integer division truncates and floats keep fractions', () {
      final r = _run(
        'void setup() {\n'
        '  Serial.println(7 / 2);\n'
        '  Serial.println(7 / 2.0);\n'
        '  Serial.println(-7 % 3);\n'
        '  Serial.println(map(512, 0, 1023, 0, 255));\n'
        '}\n'
        'void loop() { delay(1000); }\n',
        1,
      );
      expect(r.io.serial.toString(), '3\n3.50\n-1\n127\n');
    });

    test('switch, while and break', () {
      final r = _run(
        'void setup() {\n'
        '  int n = 0;\n'
        '  while (true) { n++; if (n == 5) break; }\n'
        '  switch (n) { case 4: Serial.println("four"); break;\n'
        '               case 5: Serial.println("five"); break;\n'
        '               default: Serial.println("other"); }\n'
        '}\n'
        'void loop() { delay(1000); }\n',
        1,
      );
      expect(r.io.serial.toString(), 'five\n');
    });

    test('an empty loop still lets time pass', () {
      final r = _run('void setup() {}\nvoid loop() {}\n', 3);
      for (final w in r.waits) {
        expect(w, greaterThan(0));
      }
    });

    test('division by zero stops the program with a line number', () {
      final result = compileSketch(
        'void setup() {\n  int z = 0;\n  Serial.println(5 / z);\n}\nvoid loop() {}\n',
      );
      final it = McuInterpreter(result.program!, _FakeIo()).run().iterator;
      expect(
        () => it.moveNext(),
        throwsA(
          isA<McuRuntimeError>().having((e) => e.line, 'line', 3),
        ),
      );
    });
  });

  group('MCU part in the logic engine', () {
    DigitalCircuit build(String code) {
      final nets = List<int>.generate(22, (i) => i);
      return buildDigitalCircuit(22, [
        DigitalSpec('dgMcu', 'U1', nets, {'code': code}),
      ]);
    }

    test('blink drives D13 high and low on a 1 s period', () {
      final c = build(kMcuStarterSketch);
      c.advanceTo(100000000); // 100 ms
      expect(c.netValue(13), Logic.one);
      c.advanceTo(700000000); // 700 ms
      expect(c.netValue(13), Logic.zero);
      c.advanceTo(1200000000); // 1.2 s
      expect(c.netValue(13), Logic.one);
    });

    test('5V and GND pins drive their nets', () {
      final c = build(kMcuStarterSketch);
      c.advanceTo(1000);
      expect(c.netValue(20), Logic.one);
      expect(c.netValue(21), Logic.zero);
    });

    test('analogWrite makes a PWM wave with the right duty', () {
      final c = build(
        'void setup() { analogWrite(9, 64); }\nvoid loop() { delay(1000); }\n',
      );
      var high = 0, total = 0;
      for (var t = 0; t < 20000000; t += 10000) {
        c.advanceTo(1000000 + t);
        total++;
        if (c.netValue(9) == Logic.one) high++;
      }
      final duty = high / total;
      expect(duty, closeTo(64 / 255, 0.03));
    });

    test('a compile error halts the chip and is reported once', () {
      final c = build('void setup() { oops(); }\nvoid loop() {}\n');
      c.advanceTo(1000000);
      final mcu = c.elements.first as dynamic;
      expect(mcu.takeError(), contains('Compile error'));
      expect(mcu.takeError(), isNull);
    });
  });
}
