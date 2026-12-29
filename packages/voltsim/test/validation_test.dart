import 'package:flutter_test/flutter_test.dart';

import 'validation/cases.dart';

void main() {
  for (final c in allCases()) {
    test('${c.group}: ${c.name}', () {
      final r = c.run();
      expect(r.error, isNull);
      expect(r.relError, lessThanOrEqualTo(c.tolerance), reason: '${c.quantity}: expected ${r.expected}, got ${r.actual}');
    });
  }
}
