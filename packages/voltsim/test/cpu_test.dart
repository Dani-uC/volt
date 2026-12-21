import 'package:flutter_test/flutter_test.dart';

import 'package:voltsim/digitalSim/engine/digital_build.dart';
import 'package:voltsim/digitalSim/engine/digital_circuit.dart';
import 'package:voltsim/mcu/cpu_asm.dart';
import 'package:voltsim/mcu/cpu_element.dart';
import 'package:voltsim/mcu/cpu_examples.dart';

DigitalCircuit _cpuOnly(String code, {bool ram = false}) {
  // Nets: D0-7 = 0-7, A0-7 = 8-15, RD = 16, WR = 17.
  final cpuNets = [-1, for (var i = 0; i < 18; i++) i];
  final specs = [
    DigitalSpec('dgCpu', 'CPU1', cpuNets, {'code': code, 'clockHz': 1000000.0}),
    if (ram)
      DigitalSpec('dgRam256x8', 'MEM1', [
        for (var i = 0; i < 8; i++) 8 + i, // A0-7
        17, // WE <- WR
        16, // RD
        for (var i = 0; i < 8; i++) i, // D0-7
      ]),
  ];
  return buildDigitalCircuit(18, specs);
}

String _output(DigitalCircuit c, int ns) {
  c.advanceTo(ns);
  final cpu = c.elements.first as CpuElement;
  final err = cpu.takeError();
  expect(err, isNull);
  return cpu.drainSerial();
}

void main() {
  group('assembler', () {
    test('every bundled example assembles without errors', () {
      for (final ex in kCpuExamples) {
        final r = assembleCpu(ex.code);
        expect(r.errors.map((d) => d.toString()), isEmpty, reason: ex.name);
      }
    });

    test('reports unknown instructions, labels and bad operands', () {
      final r = assembleCpu('FOO A\nJMP nowhere\nLDI Q, 1\n');
      expect(r.ok, isFalse);
      expect(r.errors.length, 3);
    });

    test('labels, .equ and expressions work', () {
      final r = assembleCpu('.equ BASE, 0x10\nstart: LDI A, BASE+2\nJMP start\n');
      expect(r.ok, isTrue);
      expect(r.program!.code.first.b, 0x12);
      expect(r.program!.labels['start'], 0);
    });
  });

  group('VS8 CPU in the logic engine', () {
    test('prints text on port 0', () {
      final c = _cpuOnly("OUT 0, 'O'\nOUT 0, 'K'\nHLT\n");
      expect(_output(c, 1000000), 'OK');
    });

    test('a counting loop with flags', () {
      final c = _cpuOnly('''
        LDI A, 1
loop:   OUT 1, A
        INC A
        CMP A, 4
        JNZ loop
        HLT
''');
      expect(_output(c, 1000000), '1\n2\n3\n');
    });

    test('arithmetic wraps at 8 bits and sets carry', () {
      final c = _cpuOnly('''
        LDI A, 250
        ADD A, 10
        OUT 1, A
        JC carried
        HLT
carried: OUT 0, 'C'
        HLT
''');
      expect(_output(c, 1000000), '4\nC');
    });

    test('call and return', () {
      final c = _cpuOnly('''
        CALL hi
        CALL hi
        HLT
hi:     OUT 0, 'x'
        RET
''');
      expect(_output(c, 1000000), 'xx');
    });

    test('writes and reads the RAM chip over the bus', () {
      final c = _cpuOnly('''
        LDI X, 0
write:  ST [X], X
        INC X
        CMP X, 5
        JNZ write
        LDI X, 0
read:   LD A, [X]
        OUT 1, A
        INC X
        CMP X, 5
        JNZ read
        HLT
''', ram: true);
      expect(_output(c, 5000000), '0\n1\n2\n3\n4\n');
    });

    test('running past the end is reported as an error', () {
      final c = _cpuOnly('NOP\n');
      c.advanceTo(100000);
      final cpu = c.elements.first as CpuElement;
      expect(cpu.takeError(), contains('Runtime error'));
    });

    test('an assembler error stops the CPU and is reported once', () {
      final c = _cpuOnly('BAD\n');
      c.advanceTo(10000);
      final cpu = c.elements.first as CpuElement;
      expect(cpu.takeError(), contains('Assembler error'));
      expect(cpu.takeError(), isNull);
    });
  });
}
