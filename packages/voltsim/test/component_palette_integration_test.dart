import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:voltsim/voltSim/component_palette.dart';
import 'package:voltsim/voltSim/circuit_model.dart';
import 'package:voltsim/voltSim/voltSim_Engine/circuit_isolate.dart'
    show engineTerminalCounts;

void main() {
  group('Palette-to-engine integration', () {
    final byType = {
      for (final definition in kComponentPalette) definition.type: definition,
    };

    test('the original catalogue contains 98 unique entries', () {
      expect(kComponentCatalogue, hasLength(98));
      expect(
        kComponentCatalogue.map((part) => part.type).toSet(),
        hasLength(98),
      );
      expect(
        kComponentCatalogue.where(
          (part) => part.type.toLowerCase().contains('ideal transformer'),
        ),
        isEmpty,
      );
      const categoryCounts = [12, 12, 9, 10, 4, 9, 9, 11, 22];
      var start = 0;
      for (final count in categoryCounts) {
        expect(
          kComponentCatalogue.sublist(start, start + count),
          hasLength(count),
        );
        start += count;
      }
      expect(start, 98);
    });

    test('all palette engine types have a registered terminal count', () {
      expect(engineTerminalCounts.length, 95);
      expect(
        kComponentCatalogue.map((part) => part.engineType).toSet(),
        hasLength(95),
      );
      for (final definition in kComponentPalette) {
        final engineType = definition.engineType;
        if (engineType == null) continue;
        expect(
          engineTerminalCounts[engineType],
          definition.pins.length,
          reason: '${definition.type} -> $engineType terminal mapping',
        );
      }
    });

    test('every palette pin is inside its declared footprint', () {
      for (final definition in kComponentPalette) {
        for (final pin in definition.pins) {
          expect(
            pin.dx,
            inInclusiveRange(0, definition.size.width),
            reason: '${definition.type} pin x',
          );
          expect(
            pin.dy,
            inInclusiveRange(0, definition.size.height),
            reason: '${definition.type} pin y',
          );
        }
      }
    });

    test('potentiometer exposes A, wiper, B in engine terminal order', () {
      final potentiometer = byType['Potentiometer']!;
      expect(potentiometer.engineType, 'potentiometer');
      expect(potentiometer.pins, const [
        Offset(0, 2),
        Offset(3, 0),
        Offset(6, 2),
      ]);
      expect(potentiometer.defaultParams['ohms'], 1000.0);
      expect(potentiometer.defaultParams['position'], 0.5);
    });

    test('Zener palette key matches the engine factory', () {
      expect(byType['Zener diode']!.engineType, 'zener');
    });

    test('BJT palette pins are Collector, Base, Emitter', () {
      const expected = [Offset(3, 0), Offset(0, 2), Offset(3, 4)];
      expect(byType['NPN BJT']!.pins, expected);
      expect(byType['PNP BJT']!.pins, expected);
      expect(byType['NPN BJT']!.size, const Size(3, 4));
      expect(byType['PNP BJT']!.size, const Size(3, 4));
    });

    test('MOSFET palette pins are Drain, Gate, Source', () {
      const expected = [Offset(4, 0), Offset(0, 2), Offset(4, 4)];
      expect(byType['N-channel MOSFET']!.pins, expected);
      expect(byType['P-channel MOSFET']!.pins, expected);
      expect(byType['N-channel MOSFET']!.size, const Size(4, 4));
    });

    test(
      'current source is available with its engine parameter and pin order',
      () {
        final source = byType['DC current source']!;
        expect(source.engineType, 'currentSource');
        expect(source.pins, const [Offset(0, 1), Offset(6, 1)]);
        expect(source.defaultParams['amps'], 0.01);
        expect(engineTerminalCounts['currentSource'], 2);
      },
    );

    test(
      'DC and AC motors map to their supported two-terminal engine models',
      () {
        expect(byType['DC motor equivalent model']!.engineType, 'dcMotor');
        expect(byType['AC motor equivalent model']!.engineType, 'acMotor');
        expect(engineTerminalCounts['dcMotor'], 2);
        expect(engineTerminalCounts['acMotor'], 2);
        expect(byType['DC motor equivalent model']!.pins, const [
          Offset(0, 1),
          Offset(6, 1),
        ]);
        expect(byType['AC motor equivalent model']!.pins, const [
          Offset(0, 1),
          Offset(6, 1),
        ]);
      },
    );

    test(
      'reference designators remain type-based for transistors and motors',
      () {
        final board = CircuitBoard();
        try {
          final transistor = board.addComponent(
            byType['NPN BJT']!,
            Offset.zero,
          );
          final dcMotor = board.addComponent(
            byType['DC motor equivalent model']!,
            const Offset(20, 0),
          );
          final acMotor = board.addComponent(
            byType['AC motor equivalent model']!,
            const Offset(40, 0),
          );
          expect(board.components[transistor]!.label, 'NPN_BJT1');
          expect(board.components[dcMotor]!.label, 'M1');
          expect(board.components[acMotor]!.label, 'M2');
        } finally {
          board.dispose();
        }
      },
    );

    test('ground uses the 2x2 footprint expected by its painter', () {
      final ground = byType['Ground']!;
      expect(ground.size, const Size(2, 2));
      expect(ground.pins, const [Offset(1, 0)]);
      expect(ground.isGround, isTrue);
    });
  });
}
