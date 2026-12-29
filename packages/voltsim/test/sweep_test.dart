import 'package:flutter_test/flutter_test.dart';

import 'validation/sweeps.dart';

void main() {
  test('with error control, a coarse step stays accurate', () {
    for (final dt in [1e-5, 5e-5, 2e-4]) {
      expect(rcStep(dt).rms, lessThan(2e-3), reason: 'RC dt=$dt');
      expect(rlcRing(dt).rms, lessThan(0.03), reason: 'RLC dt=$dt');
    }
  });

  test('any initial capacitor voltage follows the same law', () {
    for (final v0 in [-10.0, -1.0, 0.0, 3.0, 5.0, 12.0]) {
      expect(rcStep(2e-4, v0: v0).rms, lessThan(2e-3), reason: 'v0=$v0');
    }
  });

  test('tightening the step tolerance reduces the error', () {
    var last = double.infinity;
    for (final tolerance in [1e-2, 1e-3, 1e-4]) {
      final error = rlcRing(2e-4, tolerance: tolerance).rms;
      expect(error, lessThan(last));
      last = error;
    }
  });

  test('Newton answers do not depend much on its tolerance', () {
    for (final tolerance in [1e-3, 1e-6, 1e-9]) {
      expect(diodeError(tolerance), lessThan(1e-5), reason: '$tolerance');
    }
  });

  test('every rectifier combination simulates', () {
    final r = rectifierRate();
    expect(r.failures, isEmpty);
    expect(r.solved, r.total);
  });

  test('random transistor stages find an operating point', () {
    final r = biasRate();
    expect(r.failures.take(3).toList(), isEmpty);
    expect(r.solved, r.total);
  });
}
