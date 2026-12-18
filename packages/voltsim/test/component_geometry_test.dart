import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:voltsim/voltSim/circuit_model.dart';

void main() {
  group('Component reference designators', () {
    test('new and duplicated components get unique type-based labels', () {
      final board = CircuitBoard();
      try {
        final resistor = ComponentDef(
          type: 'Resistor',
          size: const Size(6, 2),
          pins: const [Offset(0, 1), Offset(6, 1)],
          engineType: 'resistor',
        );
        final capacitor = ComponentDef(
          type: 'Capacitor',
          size: const Size(6, 2),
          pins: const [Offset(0, 1), Offset(6, 1)],
          engineType: 'capacitor',
        );
        final r1 = board.addComponent(resistor, Offset.zero);
        final r2 = board.duplicateComponent(r1)!;
        final r3 = board.addComponent(resistor, const Offset(20, 0));
        final c1 = board.addComponent(capacitor, const Offset(30, 0));
        expect(board.components[r1]!.label, 'R1');
        expect(board.components[r2]!.label, 'R2');
        expect(board.components[r3]!.label, 'R3');
        expect(board.components[c1]!.label, 'C1');
        expect(
          board.components.values.map((c) => c.label).toSet(),
          hasLength(4),
        );
        expect(
          board.components.values.any((c) => c.label.contains('copy')),
          isFalse,
        );
      } finally {
        board.dispose();
      }
    });
  });

  group('Component pin geometry', () {
    final definition = ComponentDef(
      type: 'MOSFET',
      size: const Size(6, 4),
      pins: const [Offset(6, 0), Offset(0, 2), Offset(6, 4)],
      engineType: 'mosfet',
    );

    test('quarter turns rotate clockwise around the footprint centre', () {
      const expectedPin0 = <Offset>[
        Offset(16, 20),
        Offset(15, 25),
        Offset(10, 24),
        Offset(11, 19),
      ];

      for (var turns = 0; turns < 4; turns++) {
        final component = PlacedComponent(
          id: 'M1',
          def: definition,
          gridPosition: const Offset(10, 20),
          rotationQuarterTurns: turns,
        );
        expect(component.pinWorldPosition(0), expectedPin0[turns]);
      }
    });

    test('all pins stay centred on their rotated footprint positions', () {
      final component = PlacedComponent(
        id: 'M1',
        def: definition,
        gridPosition: const Offset(10, 20),
        rotationQuarterTurns: 1,
      );
      expect(component.pinWorldPosition(0), const Offset(15, 25));
      expect(component.pinWorldPosition(1), const Offset(13, 19));
      expect(component.pinWorldPosition(2), const Offset(11, 25));
    });
  });
}
