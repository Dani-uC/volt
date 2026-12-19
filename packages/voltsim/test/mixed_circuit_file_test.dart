import 'package:flutter_test/flutter_test.dart';
import 'package:voltsim/digitalSim/digital_palette.dart';
import 'package:voltsim/voltSim/circuit_model.dart';
import 'package:voltsim/voltSim/circuit_serializer.dart';
import 'package:voltsim/voltSim/component_palette.dart';

ComponentDef _analog(String type) =>
    kComponentPalette.firstWhere((d) => d.type == type);
ComponentDef _logic(String type) =>
    kDigitalPalette.firstWhere((d) => d.type == type);

void main() {
  test('a merged circuit keeps analog and logic LEDs apart', () {
    final board = CircuitBoard();
    board.addComponent(_analog('LED'), const Offset(10, 10));
    board.addComponent(_logic('LED'), const Offset(30, 10));

    final text = encodeCircuit(board, simulator: kSimulatorMixed);
    expect(text, contains('"LED (logic)"'));

    final doc = decodeCircuit(text, simulator: kSimulatorMixed);
    expect(doc.simulator, kSimulatorMixed);
    final engineTypes = doc.components.map((c) => c.def.engineType).toSet();
    expect(engineTypes, containsAll(['led', 'dgLed']));
  });

  test('the merged simulator opens old analog and digital files', () {
    final analog = CircuitBoard()
      ..addComponent(_analog('LED'), const Offset(10, 10));
    final a = decodeCircuit(
      encodeCircuit(analog),
      simulator: kSimulatorMixed,
    );
    expect(a.components.single.def.engineType, 'led');

    final digital = CircuitBoard()
      ..addComponent(_logic('LED'), const Offset(10, 10));
    final d = decodeCircuit(
      encodeCircuit(digital, simulator: kSimulatorDigital),
      simulator: kSimulatorMixed,
    );
    expect(d.components.single.def.engineType, 'dgLed');
  });

  test('analog mode still refuses a merged circuit', () {
    final board = CircuitBoard()
      ..addComponent(_logic('LED'), const Offset(10, 10));
    final text = encodeCircuit(board, simulator: kSimulatorMixed);
    expect(
      () => decodeCircuit(text),
      throwsA(isA<CircuitFormatException>()),
    );
  });
}
