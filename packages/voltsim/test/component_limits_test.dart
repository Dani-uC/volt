import 'dart:ui' show Offset;

import 'package:flutter_test/flutter_test.dart';
import 'package:voltsim/voltSim/circuit_model.dart';
import 'package:voltsim/voltSim/component_limits.dart';
import 'package:voltsim/voltSim/component_palette.dart';

PlacedComponent _make(String type) => PlacedComponent(
  id: 'x',
  def: kComponentCatalogue.firstWhere((d) => d.type == type),
  gridPosition: const Offset(0, 0),
);

void main() {
  test('new parts carry their limit parameters', () {
    expect(_make('LED').params['maxCurrent'], 0.030);
    expect(_make('LED').params['minCurrent'], 0.0005);
    expect(_make('Resistor').params['powerRating'], 0.25);
    expect(_make('Capacitor').params['maxVoltage'], 50.0);
  });

  test('LED blows above its maximum forward current only', () {
    final led = _make('LED');
    expect(overstress(led, current: 0.02, voltage: 2.0), isNull);
    expect(overstress(led, current: 0.05, voltage: 2.0), isNotNull);
    // Reverse current never blows it.
    expect(overstress(led, current: -0.5, voltage: -5.0), isNull);
  });

  test('resistor blows above its power rating', () {
    final r = _make('Resistor');
    expect(overstress(r, current: 0.01, voltage: 10.0), isNull); // 0.1 W
    expect(overstress(r, current: 0.1, voltage: 10.0), isNotNull); // 1 W
    r.params['powerRating'] = 5.0;
    expect(overstress(r, current: 0.1, voltage: 10.0), isNull);
  });

  test('capacitor blows above its voltage rating', () {
    final c = _make('Capacitor');
    expect(overstress(c, current: 0.0, voltage: 49.0), isNull);
    expect(overstress(c, current: 0.0, voltage: -60.0), isNotNull);
  });

  test('blow and repair toggle the blown flag', () {
    final board = CircuitBoard();
    final id = board.addComponent(
      kComponentCatalogue.firstWhere((d) => d.type == 'Resistor'),
      const Offset(4, 4),
    );
    expect(isBlown(board.components[id]!), isFalse);
    board.blowComponent(id);
    expect(isBlown(board.components[id]!), isTrue);
    board.repairAll();
    expect(isBlown(board.components[id]!), isFalse);
  });
}
