import 'package:flutter_test/flutter_test.dart';

import 'package:voltsim/voltSim/voltSim_Engine/component.dart';
import 'package:voltsim/voltSim/voltSim_Engine/mna_solver.dart';

/// Regression test for the Colpitts oscillator shown in the user's schematic.
///
/// Node map:
///   0 = ground
///   1 = +9 V supply rail
///   2 = Q1 base / R1-R2 divider midpoint
///   3 = Q1 collector / R3-C5 junction
///   4 = Q1 emitter / R4-C4 junction
///   5 = left tank node / C3-C1-L1 junction
///   6 = right tank node / C5-C2-L1 junction
///
/// The midpoint of C1 and C2 is grounded, as in the reference schematic.
/// During DC analysis C1-C5 are open circuits. L1 is a DC short, so nodes 5
/// and 6 form an isolated floating DC subnetwork. The transistor bias network
/// itself remains grounded and should have a valid operating point.
Circuit buildColpittsOscillator() {
  final circuit = Circuit(6);

  // 9 V battery and collector/base bias network.
  circuit
    ..add(VoltageSource(1, 0, 9.0))
    ..add(Resistor(1, 2, 100e3)) // R1 = 100 kOhm
    ..add(Resistor(2, 0, 5e3)) // R2 = 5 kOhm
    ..add(Resistor(1, 3, 1e3)) // R3 = 1 kOhm
    ..add(BJT(3, 2, 4)) // Q1 = NPN BC547 approximation
    ..add(Resistor(4, 0, 10e3)); // R4 = 10 kOhm

  // Emitter bypass capacitor.
  circuit.add(Capacitor(4, 0, 100e-9)); // C4 = 100 nF

  // Capacitive feedback and resonant tank.
  circuit
    ..add(Capacitor(2, 5, 100e-12)) // C3 = 100 pF, base to left tank node
    ..add(Capacitor(3, 6, 100e-12)) // C5 = 100 pF, collector to right tank node
    ..add(Capacitor(5, 0, 10e-9)) // C1 = 0.01 uF
    ..add(Capacitor(0, 6, 10e-9)) // C2 = 0.01 uF
    ..add(Inductor(5, 6, 10e-3)); // L1 = 10 mH

  return circuit;
}

void main() {
  group('Colpitts oscillator — DC operating point', () {
    test('solves the DC bias despite the isolated floating LC tank', () {
      final circuit = buildColpittsOscillator();

      // This should not fail with a singular matrix. The LC tank's common-mode
      // voltage is irrelevant to the DC bias network because C3 and C5 are
      // open at DC. Its floating DC subnetwork must be handled safely.
      final solution = circuit.solveDC();

      expect(solution.voltage(1), closeTo(9.0, 1e-6));
      expect(solution.voltage(2), greaterThan(0.2));
      expect(solution.voltage(2), lessThan(0.7));
      expect(solution.voltage(3), greaterThan(7.0));
      expect(solution.voltage(4), lessThan(0.2));

      for (var node = 0; node <= circuit.nodeCount; node++) {
        expect(
          solution.voltage(node).isFinite,
          isTrue,
          reason: 'Node $node voltage should be finite',
        );
      }
    });

    test('DC solution remains usable as the initial transient solution', () {
      final circuit = buildColpittsOscillator();
      final dc = circuit.solveDC();

      expect(dc.voltage(1), closeTo(9.0, 1e-6));

      // Keep this deliberately short: this test checks that transient startup
      // can begin from the DC operating point, not that a particular frequency
      // or startup amplitude has been achieved.
      var last = dc;
      for (var i = 0; i < 20; i++) {
        last = circuit.step(1e-7);
      }

      for (var node = 0; node <= circuit.nodeCount; node++) {
        expect(
          last.voltage(node).isFinite,
          isTrue,
          reason:
              'Node $node voltage should remain finite after transient steps',
        );
      }
    });
  });
}
