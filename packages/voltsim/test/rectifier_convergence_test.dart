import 'package:flutter_test/flutter_test.dart';
import 'package:voltsim/voltSim/voltSim_Engine/mna_solver.dart';

/// Regression: smoothing capacitors used to stop the solver with "no
/// convergence in 200 iterations". With every bridge diode off, the AC side
/// floats and its voltage to ground jitters from rounding.
void main() {
  Circuit bridge(double seriesR, double cap, double load) => Circuit(4)
    ..addACVoltageSource(4, 2, 12, 50)
    ..addResistor(4, 1, seriesR)
    ..addDiode(1, 3)
    ..addDiode(2, 3)
    ..addDiode(0, 1)
    ..addDiode(0, 2)
    ..addCapacitor(3, 0, cap)
    ..addResistor(3, 0, load);

  for (final dt in [1e-5, 5e-5, 2e-4]) {
    for (final (rs, c, r) in [(1.0, 1000e-6, 100.0), (0.01, 4700e-6, 10.0)]) {
      test('bridge rectifier Rs=$rs C=$c load=$r dt=$dt', () {
        final circuit = bridge(rs, c, r);
        circuit.solveDC();
        var peak = 0.0;
        while (circuit.simulationTime < 0.1) {
          final v = circuit.step(dt).voltage(3);
          if (v > peak) peak = v;
        }
        // Peak of 12 Vrms is 16.97 V, less two diode drops.
        expect(peak, greaterThan(14.0));
        expect(peak, lessThan(16.0));
      });
    }
  }
}
