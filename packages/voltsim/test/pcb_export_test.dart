import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:voltsim/voltSim/circuit_model.dart';
import 'package:voltsim/voltSim/component_palette.dart';
import 'package:voltsim/voltSim/desktop/pcb_export.dart';

ComponentDef _def(String type) =>
    kComponentPalette.firstWhere((d) => d.type == type);

void main() {
  test('resistor + LED + battery become a KiCad netlist, BOM and SPICE', () {
    final board = CircuitBoard();
    final v = board.addComponent(_def('DC voltage source'), const Offset(2, 2));
    final r = board.addComponent(_def('Resistor'), const Offset(12, 2));
    final d = board.addComponent(_def('LED'), const Offset(24, 2));
    final g = board.addComponent(kGroundComponent, const Offset(12, 12));
    board.addWire(PinRef(v, 0), PinRef(r, 0));
    board.addWire(PinRef(r, 1), PinRef(d, 0));
    board.addWire(PinRef(d, 1), PinRef(g, 0));
    board.addWire(PinRef(v, 1), PinRef(g, 0));

    final design = PcbExport.build(board);
    expect(design.parts.length, 3);
    expect(design.nets.any((n) => n.isGround), isTrue);

    final net = PcbExport.kicadNetlist(design, source: 't.voltsim');
    expect(net, contains('(export'));
    expect(net, contains('Resistor_THT'));
    expect(net, contains('"GND"'));

    final bom = PcbExport.jlcpcbBom(design);
    expect(bom.split('\n').first, 'Comment,Designator,Footprint,LCSC Part #');

    final spice = PcbExport.spice(board, design, title: 't');
    expect(spice, contains('.end'));
    expect(spice, contains('DLED'));
  });

  test('SI formatting', () {
    expect(PcbExport.formatSi(4700), '4.7k');
    expect(PcbExport.formatSi(1e-7), '100n');
    expect(PcbExport.formatSi(0.01), '10m');
  });
}
