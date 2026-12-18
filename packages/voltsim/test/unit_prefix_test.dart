import 'package:flutter_test/flutter_test.dart';
import 'dart:ui' show Offset;
import 'package:voltsim/voltSim/component_palette.dart';
import 'package:voltsim/voltSim/component_value_label.dart';
import 'package:voltsim/voltSim/circuit_model.dart';
import 'package:voltsim/voltSim/unit_prefix.dart';

void main() {
  group('unit prefixes', () {
    test('toBase / fromBase round trip', () {
      expect(toBase(4.7, 3), closeTo(4700, 1e-9));
      expect(toBase(100, -9), closeTo(1e-7, 1e-18));
      expect(fromBase(1e-6, -6), closeTo(1.0, 1e-12));
      expect(fromBase(2.2e6, 6), closeTo(2.2, 1e-12));
    });

    test('bestPrefixExp picks a 1..999 mantissa', () {
      expect(bestPrefixExp(4700), 3);
      expect(bestPrefixExp(4.7e-9), -9);
      expect(bestPrefixExp(0.5), -3);
      expect(bestPrefixExp(0), 0);
    });

    test('formatMantissa has no trailing zeros', () {
      expect(formatMantissa(4.7), '4.7');
      expect(formatMantissa(100), '100');
    });
  });

  group('component value label', () {
    PlacedComponent make(String type) {
      final def = kComponentCatalogue.firstWhere((d) => d.type == type);
      return PlacedComponent(
        id: 'x',
        def: def,
        gridPosition: const Offset(0, 0),
        label: 'X1',
      );
    }

    test('resistor and capacitor show prefixed units', () {
      expect(componentValueLabel(make('Resistor')), contains('Ω'));
      expect(componentValueLabel(make('Capacitor')), contains('F'));
    });

    test('motor shows rpm', () {
      final m = make('DC motor equivalent model');
      expect(
        componentValueLabel(m, motorCurrent: 0.0, running: false),
        '0 rpm',
      );
      expect(
        componentValueLabel(m, motorCurrent: 1.0, running: true),
        contains('rpm'),
      );
    });

    test('motor shows its direction of rotation', () {
      final m = make('DC motor equivalent model');
      String? label(double omega) => componentValueLabel(
            m,
            motorOmega: omega,
            running: true,
          );
      expect(label(100), endsWith('↻ CW'));
      expect(label(-100), endsWith('↺ CCW'));
      expect(label(100), startsWith('955 rpm'));
      // a mirrored motor spins the other way on screen
      m.flipped = true;
      expect(label(100), endsWith('↺ CCW'));
      // stopped: no direction
      expect(label(0), '0 rpm');
      expect(
        componentValueLabel(m, motorOmega: 100, running: false),
        '0 rpm',
      );
    });
  });
}
