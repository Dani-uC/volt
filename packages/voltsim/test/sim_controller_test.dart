import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:voltsim/voltSim/circuit_model.dart';
import 'package:voltsim/voltSim/voltSim_Engine/sim_controller.dart';

ComponentDef _twoTerminalDef({
  required String type,
  required String engineType,
  required Map<String, dynamic> params,
}) => ComponentDef(
  type: type,
  size: const Size(2, 2),
  pins: const [Offset(0, 1), Offset(2, 1)],
  engineType: engineType,
  defaultParams: params,
);

ComponentDef _groundDef() => ComponentDef(
  type: 'Ground',
  size: const Size(2, 2),
  pins: const [Offset(1, 0)],
  isGround: true,
);

CircuitBoard _validBoard() {
  final board = CircuitBoard();
  final source = board.addComponent(
    _twoTerminalDef(
      type: 'Voltage Source',
      engineType: 'voltageSource',
      params: const {'volts': 5.0},
    ),
    Offset.zero,
  );
  final resistor = board.addComponent(
    _twoTerminalDef(
      type: 'Resistor',
      engineType: 'resistor',
      params: const {'ohms': 1000.0},
    ),
    const Offset(4, 0),
  );
  final ground = board.addComponent(_groundDef(), const Offset(8, 0));
  board.addWire(PinRef(source, 0), PinRef(resistor, 0));
  board.addWire(PinRef(source, 1), PinRef(ground, 0));
  board.addWire(PinRef(resistor, 1), PinRef(ground, 0));
  return board;
}

void main() {
  test('controller resumes only after a successful replacement load', () async {
    final board = _validBoard();
    final controller = SimController();
    try {
      await controller.init();
      controller.rebuild(board);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(controller.engineError, isNull);

      controller.start();
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(controller.running, isTrue);

      final resistor = board.components.values.firstWhere(
        (component) => component.def.engineType == 'resistor',
      );
      board.setComponentParam(resistor.id, 'ohms', 2000.0);
      controller.rebuild(board);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(controller.running, isTrue);

      // This replacement reaches the worker but fails its parameter checks.
      // The worker keeps its old valid circuit, but the controller must not
      // accidentally restart that old circuit under the new board state.
      board.setComponentParam(resistor.id, 'ohms', 0.0);
      controller.rebuild(board);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(controller.running, isFalse);
      expect(controller.engineError, contains('Failed to load circuit'));
      expect(controller.snapshot, isNull);
      expect(controller.scope, isEmpty);

      controller.start();
      expect(controller.running, isFalse);
    } finally {
      controller.dispose();
      board.dispose();
    }
  });
}
