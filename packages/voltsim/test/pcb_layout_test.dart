import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:voltsim/pcb/pcb_footprints.dart';
import 'package:voltsim/pcb/pcb_layout.dart';
import 'package:voltsim/voltSim/circuit_model.dart';
import 'package:voltsim/voltSim/component_palette.dart';
import 'package:voltsim/voltSim/desktop/pcb_export.dart';

ComponentDef _def(String type) =>
    kComponentPalette.firstWhere((d) => d.type == type);

void main() {
  test('layout places parts without overlap and joins nets', () {
    final board = CircuitBoard();
    final v = board.addComponent(_def('DC voltage source'), const Offset(2, 2));
    final r = board.addComponent(_def('Resistor'), const Offset(12, 2));
    final d = board.addComponent(_def('LED'), const Offset(24, 2));
    final g = board.addComponent(kGroundComponent, const Offset(12, 12));
    board.addWire(PinRef(v, 0), PinRef(r, 0));
    board.addWire(PinRef(r, 1), PinRef(d, 0));
    board.addWire(PinRef(d, 1), PinRef(g, 0));
    board.addWire(PinRef(v, 1), PinRef(g, 0));

    final layout = PcbLayout.fromDesign(PcbExport.build(board));
    expect(layout.parts.length, 3);
    expect(layout.problemRefs(), isEmpty);
    expect(layout.ratsnest(), isNotEmpty);

    final copy = PcbLayout.fromDesign(
      PcbExport.build(board),
      saved: layout.toJson(),
    );
    expect(copy.parts.first.x, layout.parts.first.x);
  });

  test('footprints have the right pad counts', () {
    expect(footprintFor('Resistor_THT:R_Axial_DIN0207_L6.3mm_D2.5mm_P10.16mm_Horizontal').pads.length, 2);
    expect(footprintFor('Package_TO_SOT_THT:TO-92_Inline').pads.length, 3);
    expect(footprintFor('Connector_PinHeader_2.54mm:PinHeader_1x08_P2.54mm_Vertical').pads.length, 8);
  });
}
