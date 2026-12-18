import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:voltsim/voltSim/circuit_model.dart';
import 'package:voltsim/voltSim/voltSim_Engine/netlist_builder.dart';

ComponentDef _resistorDef() => ComponentDef(
  type: 'Resistor',
  size: const Size(6, 2),
  pins: const [Offset(0, 1), Offset(6, 1)],
  engineType: 'resistor',
  defaultParams: const {'ohms': 1000.0},
);

ComponentDef _groundDef() => ComponentDef(
  type: 'Ground',
  size: const Size(2, 2),
  pins: const [Offset(1, 0)],
  isGround: true,
);

ComponentDef _spdtDef() => ComponentDef(
  type: 'SPDT switch',
  size: const Size(4, 4),
  pins: const [Offset(0, 2), Offset(4, 0), Offset(4, 4)],
  engineType: 'spdtSwitch',
  defaultParams: const {'position': 0},
);

void main() {
  group('Netlist builder validation', () {
    test('SPDT throw pins may be left unwired but the pole may not', () {
      final board = CircuitBoard();
      try {
        final switchId = board.addComponent(_spdtDef(), Offset.zero);
        final groundId = board.addComponent(_groundDef(), const Offset(10, 0));
        // Wire only throw A to ground; throw B and the pole stay open.
        board.addWire(PinRef(switchId, 1), PinRef(groundId, 0));

        final netlist = buildNetlist(board);
        expect(
          netlist.errors.any((e) => e.contains('pin 3 is not connected')),
          isFalse,
        );
        expect(
          netlist.errors.any((e) => e.contains('pin 2 is not connected')),
          isFalse,
        );
        expect(
          netlist.errors.any((e) => e.contains('pin 1 is not connected')),
          isTrue,
        );
      } finally {
        board.dispose();
      }
    });

    test('invalid wire endpoints do not create phantom nodes', () {
      final board = CircuitBoard();
      try {
        final resistorId = board.addComponent(_resistorDef(), Offset.zero);
        final groundId = board.addComponent(_groundDef(), const Offset(10, 0));
        board.addWire(PinRef(resistorId, 0), PinRef(groundId, 0));
        board.wires['bad-wire'] = Wire(
          id: 'bad-wire',
          fromRef: const PinRef('missing-component', 0),
          toRef: PinRef(resistorId, 1),
        );

        final netlist = buildNetlist(board);
        expect(netlist.nodeCount, 2);
        expect(netlist.pinNode.length, 3);
        expect(netlist.components.first.nodes, [1, 2]);
        expect(netlist.components.last.type, 'resistor');
        expect(netlist.components.last.params['ohms'], 0.001);
        expect(netlist.components.last.nodes, [1, 0]);
        expect(netlist.wireLabelById, contains('w2'));
        expect(
          netlist.errors.any((error) => error.contains('unknown pin')),
          isTrue,
        );
        expect(
          netlist.errors.any(
            (error) => error.contains('pin 2 is not connected'),
          ),
          isTrue,
        );
      } finally {
        board.dispose();
      }
    });

    test('rejects self-connected wire records', () {
      final board = CircuitBoard();
      try {
        final resistorId = board.addComponent(_resistorDef(), Offset.zero);
        final groundId = board.addComponent(_groundDef(), const Offset(10, 0));
        board.addWire(PinRef(resistorId, 0), PinRef(groundId, 0));
        board.wires['self-wire'] = Wire(
          id: 'self-wire',
          fromRef: PinRef(resistorId, 1),
          toRef: PinRef(resistorId, 1),
        );

        final netlist = buildNetlist(board);
        expect(
          netlist.errors.any(
            (error) => error.contains('connects a pin to itself'),
          ),
          isTrue,
        );
      } finally {
        board.dispose();
      }
    });

    test('merges multiple ground symbols into node zero', () {
      final board = CircuitBoard();
      try {
        final resistorId = board.addComponent(_resistorDef(), Offset.zero);
        final groundA = board.addComponent(_groundDef(), const Offset(10, 0));
        final groundB = board.addComponent(_groundDef(), const Offset(20, 0));
        board.addWire(PinRef(resistorId, 0), PinRef(groundA, 0));
        board.addWire(PinRef(resistorId, 1), PinRef(groundB, 0));

        final netlist = buildNetlist(board);
        expect(netlist.components.first.nodes, [1, 2]);
        expect(netlist.nodeCount, 2);
        expect(netlist.components, hasLength(3));
        expect(
          netlist.components
              .skip(1)
              .every(
                (spec) =>
                    spec.type == 'resistor' && spec.params['ohms'] == 0.001,
              ),
          isTrue,
        );
        expect(netlist.errors, isEmpty);
      } finally {
        board.dispose();
      }
    });

    test('monitor collapses wire-connected pins into logical nodes', () {
      final board = CircuitBoard();
      try {
        final sourceDef = ComponentDef(
          type: 'Voltage Source',
          size: const Size(6, 2),
          pins: const [Offset(0, 1), Offset(6, 1)],
          engineType: 'voltageSource',
          defaultParams: const {'volts': 5.0},
        );
        final sourceId = board.addComponent(sourceDef, Offset.zero);
        final resistorId = board.addComponent(
          _resistorDef(),
          const Offset(8, 0),
        );
        final groundId = board.addComponent(_groundDef(), const Offset(16, 0));
        board.addWire(PinRef(sourceId, 0), PinRef(resistorId, 0));
        board.addWire(PinRef(sourceId, 1), PinRef(groundId, 0));
        board.addWire(PinRef(resistorId, 1), PinRef(groundId, 0));

        final netlist = buildNetlist(board);
        // Solver nodes remain separate so each 1 mOhm wire branch has a
        // measurable drop/current. The monitor collapses connected pins.
        expect(netlist.nodeCount, 4);
        expect(netlist.monitorNodeIds, hasLength(1));
        expect(netlist.monitorNodeIds.single, greaterThan(0));
        expect(
          netlist.components.where((spec) => spec.label.startsWith('__WIRE_')),
          hasLength(3),
        );
        expect(netlist.errors, isEmpty);
      } finally {
        board.dispose();
      }
    });
  });
}
