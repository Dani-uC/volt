import 'package:flutter_test/flutter_test.dart';

import 'package:voltsim/voltSim/voltSim_Engine/component.dart';
import 'package:voltsim/voltSim/voltSim_Engine/mna_solver.dart';

void report(String label, Circuit circuit, {bool dc = false}) {
  try {
    final solution = dc ? circuit.solveDC() : circuit.solve();
    // ignore: avoid_print
    print('DIAG PASS [$label]: V1=${solution.voltage(1)}');
  } catch (error, stack) {
    // ignore: avoid_print
    print('DIAG FAIL [$label]: $error');
    // ignore: avoid_print
    print(stack);
  }
}

Circuit makeBias({
  bool bjt = true,
  bool tank = false,
  bool tankReferences = false,
}) {
  // Allocate only nodes actually used by this variant. The bias-only
  // variants use nodes 1..4; the tank variants additionally use nodes 5..6.
  final circuit = Circuit(tank ? 6 : 4);
  circuit
    ..add(VoltageSource(1, 0, 9.0))
    ..add(Resistor(1, 2, 100e3))
    ..add(Resistor(2, 0, 5e3))
    ..add(Resistor(1, 3, 1e3));
  if (bjt) {
    circuit
      ..add(BJT(3, 2, 4))
      ..add(Resistor(4, 0, 10e3));
  } else {
    circuit.add(Resistor(3, 0, 10e3));
    circuit.add(Resistor(4, 0, 10e3));
  }
  if (tank) {
    circuit
      ..add(Capacitor(2, 5, 100e-12))
      ..add(Capacitor(3, 6, 100e-12))
      ..add(Capacitor(5, 0, 10e-9))
      ..add(Capacitor(0, 6, 10e-9))
      ..add(Inductor(5, 6, 10e-3));
  }
  if (tankReferences) {
    // Diagnostic-only DC references. These are intentionally very large
    // resistances and are NOT proposed as a production circuit modification.
    circuit
      ..add(Resistor(5, 0, 1e12))
      ..add(Resistor(6, 0, 1e12));
  }
  return circuit;
}

void main() {
  test(
    'Colpitts matrix diagnostic (prints failures without modifying solver)',
    () {
      report('bias only, linearized transistor omitted', makeBias(bjt: false));
      report('bias with BJT, one-shot matrix', makeBias());
      report('bias with BJT, DC Newton', makeBias(), dc: true);
      report('bias + floating tank, one-shot matrix', makeBias(tank: true));
      report('bias + floating tank, DC Newton', makeBias(tank: true), dc: true);
      report(
        'bias + tank + diagnostic DC references, one-shot',
        makeBias(tank: true, tankReferences: true),
      );
      report(
        'bias + tank + diagnostic DC references, DC Newton',
        makeBias(tank: true, tankReferences: true),
        dc: true,
      );
      expect(true, isTrue);
    },
  );
}
