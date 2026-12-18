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
  group('CircuitBoard component collision and canvas boundaries', () {
    late CircuitBoard board;

    setUp(() => board = CircuitBoard());
    tearDown(() => board.dispose());

    test('new component is centred on the requested visible canvas point', () {
      final id = board.addComponentNear(_resistor(), const Offset(80, 60));
      final component = board.components[id]!;
      final actualCenter = Offset(
        component.gridPosition.dx + component.def.size.width / 2,
        component.gridPosition.dy + component.def.size.height / 2,
      );

      expect(actualCenter, const Offset(80, 60));
    });

    test(
      'visible-centre placement searches nearby when centre is occupied',
      () {
        final first = board.addComponentNear(_resistor(), const Offset(80, 60));
        final second = board.addComponentNear(_ground(), const Offset(80, 60));
        final a = board.components[first]!;
        final b = board.components[second]!;
        final aBounds = Rect.fromLTWH(
          a.gridPosition.dx,
          a.gridPosition.dy,
          a.def.size.width,
          a.def.size.height,
        );
        final bBounds = Rect.fromLTWH(
          b.gridPosition.dx,
          b.gridPosition.dy,
          b.def.size.width,
          b.def.size.height,
        );

        expect(aBounds.overlaps(bBounds), isFalse);
      },
    );

    test('new components are relocated instead of overlapping', () {
      final first = board.addComponent(_resistor(), const Offset(20, 20));
      final second = board.addComponent(_ground(), const Offset(22, 20));

      final a = board.components[first]!;
      final b = board.components[second]!;
      expect(b.gridPosition, isNot(const Offset(22, 20)));
      final firstBounds = Rect.fromLTWH(
        a.gridPosition.dx,
        a.gridPosition.dy,
        6,
        2,
      );
      final secondBounds = Rect.fromLTWH(
        b.gridPosition.dx,
        b.gridPosition.dy,
        2,
        2,
      );
      expect(firstBounds.overlaps(secondBounds), isFalse);
    });

    test('newly placed components keep the minimum spacing', () {
      final first = board.addComponent(_resistor(), const Offset(20, 20));
      final second = board.addComponent(_ground(), const Offset(26, 20));
      final a = board.components[first]!;
      final b = board.components[second]!;
      final aBounds = Rect.fromLTWH(
        a.gridPosition.dx,
        a.gridPosition.dy,
        a.def.size.width,
        a.def.size.height,
      );
      final bBounds = Rect.fromLTWH(
        b.gridPosition.dx,
        b.gridPosition.dy,
        b.def.size.width,
        b.def.size.height,
      );

      expect(
        aBounds.inflate(CircuitBoard.componentSpacing).overlaps(bBounds),
        isFalse,
      );
      expect(aBounds.overlaps(bBounds), isFalse);
    });

    test(
      'drag preview highlights the occupied component and snaps outside it',
      () {
        final first = board.addComponent(_resistor(), const Offset(20, 20));
        final second = board.addComponent(_ground(), const Offset(40, 20));

        board.beginComponentDrag();
        board.previewComponentDrag(second, const Offset(22, 20));

        expect(board.components[second]!.gridPosition, const Offset(22, 20));
        expect(board.collidingComponentIds(second), contains(first));

        board.finishComponentDrag(second);

        final a = board.components[first]!;
        final b = board.components[second]!;
        final aBounds = Rect.fromLTWH(
          a.gridPosition.dx,
          a.gridPosition.dy,
          a.def.size.width,
          a.def.size.height,
        );
        final bBounds = Rect.fromLTWH(
          b.gridPosition.dx,
          b.gridPosition.dy,
          b.def.size.width,
          b.def.size.height,
        );
        expect(aBounds.overlaps(bBounds), isFalse);
        expect(
          aBounds.inflate(CircuitBoard.componentSpacing).overlaps(bBounds),
          isFalse,
        );
        expect(board.collidingComponentIds(second), isEmpty);
        expect(board.undo(), isTrue);
        expect(board.components[second]!.gridPosition, const Offset(40, 20));
      },
    );

    test('dragging beyond each canvas edge clamps the full footprint', () {
      final id = board.addComponent(_resistor(), const Offset(20, 20));

      board.moveComponent(id, const Offset(-50, -50));
      expect(board.components[id]!.gridPosition, Offset.zero);

      board.moveComponent(id, const Offset(500, 500));
      expect(board.components[id]!.gridPosition, const Offset(194, 198));
    });

    test(
      'rotation is rejected when its footprint would cross the canvas edge',
      () {
        final id = board.addComponent(_resistor(), const Offset(190, 190));

        board.moveComponent(id, const Offset(199, 199));
        board.rotateComponent(id);

        final component = board.components[id]!;
        expect(component.rotationQuarterTurns, 2);
        final turns = component.rotationQuarterTurns;
        final width = turns.isOdd
            ? component.def.size.height
            : component.def.size.width;
        final height = turns.isOdd
            ? component.def.size.width
            : component.def.size.height;
        final center = Offset(
          component.gridPosition.dx + component.def.size.width / 2,
          component.gridPosition.dy + component.def.size.height / 2,
        );
        final left = center.dx - width / 2;
        final top = center.dy - height / 2;
        expect(left, greaterThanOrEqualTo(0));
        expect(top, greaterThanOrEqualTo(0));
        expect(left + width, lessThanOrEqualTo(CircuitBoard.gridExtent));
        expect(top + height, lessThanOrEqualTo(CircuitBoard.gridExtent));
      },
    );

    test('rotation that would collide with another component is rejected', () {
      final first = board.addComponent(_resistor(), const Offset(30, 30));
      final second = board.addComponent(_ground(), const Offset(40, 30));
      final before = board.components[first]!.rotationQuarterTurns;

      // The 90-degree footprint of the resistor would cover the ground.
      board.moveComponent(second, const Offset(32, 32));
      final groundPosition = board.components[second]!.gridPosition;
      board.rotateComponent(first);

      expect(board.components[first]!.rotationQuarterTurns, before);
      expect(board.components[second]!.gridPosition, groundPosition);
    });

    test('duplicate is placed in a free location', () {
      final source = board.addComponent(_resistor(), const Offset(20, 20));
      final duplicate = board.duplicateComponent(source);

      expect(duplicate, isNotNull);
      final a = board.components[source]!;
      final b = board.components[duplicate]!;
      final sourceBounds = Rect.fromLTWH(
        a.gridPosition.dx,
        a.gridPosition.dy,
        6,
        2,
      );
      final duplicateBounds = Rect.fromLTWH(
        b.gridPosition.dx,
        b.gridPosition.dy,
        6,
        2,
      );
      expect(sourceBounds.overlaps(duplicateBounds), isFalse);
    });
  });
}
