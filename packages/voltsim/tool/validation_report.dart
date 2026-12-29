// Prints the validation tables:  dart run tool/validation_report.dart
import '../test/validation/cases.dart';
import '../test/validation/sweeps.dart';

String pct(double x) => '${(x * 100).toStringAsPrecision(3)} %';

void main() {
  print('| Circuit | Quantity | Expected | Actual | Rel. error | Limit | Result |');
  print('|---|---|---|---|---|---|---|');
  var pass = 0, total = 0;
  for (final c in allCases()) {
    final r = c.run();
    total++;
    if (r.passed) pass++;
    print('| ${r.name} | ${r.quantity} | ${r.expected.toStringAsPrecision(5)} | '
        '${r.error == null ? r.actual.toStringAsPrecision(5) : r.error!.split(':').first} | '
        '${pct(r.relError)} | ${(r.tolerance * 100).toStringAsPrecision(1)} % | ${r.passed ? 'pass' : 'FAIL'} |');
  }
  print('\n$pass / $total passed\n');

  print('RMS waveform error against the exact solution:\n');
  print('| Step | RC fixed | RC error control | RLC fixed | RLC error control |\n|---|---|---|---|---|');
  for (final dt in [1e-6, 1e-5, 5e-5, 2e-4]) {
    print('| ${(dt * 1e6).round()} us | ${pct(rcStep(dt, adaptive: false).rms)} | ${pct(rcStep(dt).rms)} | '
        '${pct(rlcRing(dt, adaptive: false).rms)} | ${pct(rlcRing(dt).rms)} |');
  }
  print('\n| Step tolerance | RLC RMS error at 200 us | Solves |\n|---|---|---|');
  for (final t in [1e-2, 1e-3, 1e-4, 1e-5]) {
    final f = rlcRing(2e-4, tolerance: t);
    print('| $t | ${pct(f.rms)} | ${f.solves} |');
  }
  print('\n| Newton tolerance | Diode drop error |\n|---|---|');
  for (final t in [1e-3, 1e-6, 1e-9]) {
    print('| $t | ${pct(diodeError(t))} |');
  }
  for (final (name, r) in [('Bridge rectifiers', rectifierRate()), ('Random transistor stages (DC)', biasRate())]) {
    print('\n$name: ${r.solved} / ${r.total} solved');
    for (final f in r.failures.take(5)) {
      print('  $f');
    }
  }
}
