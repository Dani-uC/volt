import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:voltsim/voltSim/circuit_model.dart';

ComponentDef _resistor() => ComponentDef(
  type: 'Resistor',
  size: const Size(6, 2),
  pins: const [Offset(0, 1), Offset(6, 1)],
  engineType: 'resistor',
  defaultParams: const {'ohms': 1000.0},
);

ComponentDef _ground() => ComponentDef(
  type: 'Ground',
  size: const Size(2, 2),
  pins: const [Offset(1, 0)],
  isGround: true,
);

void main() {
  group('CircuitBoard undo/redo', () {
    late CircuitBoard board;

    setUp(() => board = CircuitBoard());
    tearDown(() => board.dispose());

    test(
      'component creation can be undone and redone with stable identity',
      () {
        final id = board.addComponent(_resistor(), Offset.zero);
        expect(board.components, contains(id));
        expect(board.canUndo, isTrue);

        expect(board.undo(), isTrue);
        expect(board.components, isEmpty);
        expect(board.canRedo, isTrue);

        expect(board.redo(), isTrue);
        expect(board.components[id]!.label, 'R1');
        expect(board.components[id]!.gridPosition, Offset.zero);
      },
    );

    test('component movement transaction is one undo step', () {
      final id = board.addComponent(_resistor(), Offset.zero);
      final historyBeforeMove = board.undoCount;

      board.beginHistoryTransaction();
      board.moveComponent(id, const Offset(1, 0));
      board.moveComponent(id, const Offset(2, 0));
      board.moveComponent(id, const Offset(3, 0));
      board.endHistoryTransaction();

      expect(board.undoCount, historyBeforeMove + 1);
      expect(board.components[id]!.gridPosition, const Offset(3, 0));
      board.undo();
      expect(board.components[id]!.gridPosition, Offset.zero);
    });

    test('rotation, label and parameter edits are undoable', () {
      final id = board.addComponent(_resistor(), const Offset(10, 10));
      board.rotateComponent(id);
      board.renameComponent(id, 'R_CUSTOM');
      board.setComponentParam(id, 'ohms', 2200);

      expect(board.components[id]!.rotationQuarterTurns, 3);
      expect(board.components[id]!.label, 'R_CUSTOM');
      expect(board.components[id]!.params['ohms'], 2200);

      board.undo();
      expect(board.components[id]!.params['ohms'], 1000.0);
      board.undo();
      expect(board.components[id]!.label, 'R1');
      board.undo();
      expect(board.components[id]!.rotationQuarterTurns, 2);
    });

    test('deleting a component restores its connected wires', () {
      final resistor = board.addComponent(_resistor(), Offset.zero);
      final ground = board.addComponent(_ground(), const Offset(10, 0));
      final wire = board.addWire(PinRef(resistor, 0), PinRef(ground, 0))!;

      board.removeComponent(ground);
      expect(board.components.containsKey(ground), isFalse);
      expect(board.wires, isEmpty);

      board.undo();
      expect(board.components, contains(ground));
      expect(board.wires, contains(wire));
      expect(board.wires[wire]!.fromRef, PinRef(resistor, 0));
      expect(board.wires[wire]!.toRef, PinRef(ground, 0));
    });

    test('wire creation and deletion are independently undoable', () {
      final resistor = board.addComponent(_resistor(), Offset.zero);
      final ground = board.addComponent(_ground(), const Offset(10, 0));
      final wire = board.addWire(PinRef(resistor, 0), PinRef(ground, 0))!;

      board.undo();
      expect(board.wires, isEmpty);
      board.redo();
      expect(board.wires, contains(wire));

      board.removeWire(wire);
      expect(board.wires, isEmpty);
      board.undo();
      expect(board.wires, contains(wire));
    });

    test('clear-all restores the complete circuit', () {
      final resistor = board.addComponent(_resistor(), Offset.zero);
      final ground = board.addComponent(_ground(), const Offset(10, 0));
      final wire = board.addWire(PinRef(resistor, 0), PinRef(ground, 0))!;

      board.clearAll();
      expect(board.components, isEmpty);
      expect(board.wires, isEmpty);

      board.undo();
      expect(board.components.keys, containsAll([resistor, ground]));
      expect(board.wires, contains(wire));
    });

    test('new edit after undo discards redo history', () {
      final first = board.addComponent(_resistor(), Offset.zero);
      board.undo();
      expect(board.canRedo, isTrue);

      board.addComponent(_ground(), const Offset(5, 0));
      expect(board.canRedo, isFalse);
      expect(board.components, isNot(contains(first)));
    });

    test('no-op edits do not create history entries', () {
      final id = board.addComponent(_resistor(), Offset.zero);
      final count = board.undoCount;
      board.moveComponent(id, Offset.zero);
      board.renameComponent(id, 'R1');
      board.setComponentParam(id, 'ohms', 1000);
      board.removeWire('missing');
      expect(board.undoCount, count);
    });
  });
}
