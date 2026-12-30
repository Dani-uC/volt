import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:voltsim/pcb/external_board_loader.dart';
import 'package:voltsim/pcb/gerber_parser.dart';
import 'package:voltsim/pcb/pcb_routing.dart';

void main() {
  test('imports .kicad_pcb board with footprints, tracks, vias, and outline', () {
    const sample = '''
(kicad_pcb (version 20240108) (generator "pcbnew")
  (layers
    (0 "F.Cu" signal)
    (31 "B.Cu" signal)
    (44 "Edge.Cuts" user)
  )
  (net 0 "")
  (net 1 "VCC")
  (gr_rect (start 100 100) (end 150 130) (layer "Edge.Cuts"))
  (footprint "Resistor_SMD:R_0805"
    (layer "F.Cu")
    (at 115 115)
    (property "Reference" "R1")
    (property "Value" "10k")
    (fp_line (start -1.5 -0.8) (end 1.5 -0.8) (layer "F.SilkS"))
    (pad "1" smd roundrect (at -1.0 0) (size 1.0 1.2) (net 1 "VCC"))
    (pad "2" smd roundrect (at 1.0 0) (size 1.0 1.2) (net 0 ""))
  )
  (footprint "Connector_PinHeader:PinHeader_1x02"
    (layer "B.Cu")
    (at 135 115)
    (property "Reference" "J1")
    (pad "1" thru_hole rect (at 0 0) (size 1.7 1.7) (drill 1.0) (net 1 "VCC"))
  )
  (segment (start 114 115) (end 135 115) (width 0.3) (layer "F.Cu") (net 1))
  (via (at 135 115) (size 0.8) (drill 0.4) (net 1))
)
''';

    final layout = ExternalBoardLoader.fromKicadPcb(sample);
    expect(layout.width, closeTo(50.0, 0.1));
    expect(layout.height, closeTo(30.0, 0.1));
    expect(layout.parts.length, 2);
    expect(layout.tracks.length, 1);
    expect(layout.vias.length, 1);
    expect(layout.padNet['R1/1'], 'VCC');
    expect(layout.padNet['J1/1'], 'VCC');
    expect(layout.nets['VCC']?.length, 2);
    expect(layout.tracks.first.layer, kTopLayer);

    final reloaded = ExternalBoardLoader.fromVoltPcb(layout.toJson());
    expect(reloaded.parts.length, 2);
    expect(reloaded.tracks.length, 1);
    expect(reloaded.vias.length, 1);
  });

  test('converts parsed GerberBoard into PcbLayout for router screen', () {
    final board = GerberParser.parseFiles({
      'b-F_Cu.gtl': utf8.encode('%FSLAX36Y36*%\n%MOMM*%\n%ADD10C,0.4*%\nD10*\nX5000000Y5000000D02*\nX15000000Y5000000D01*\nX5000000Y5000000D03*\nM02*\n'),
      'b-Edge_Cuts.gm1': utf8.encode('%FSLAX36Y36*%\n%MOMM*%\n%ADD10C,0.1*%\nD10*\nX0Y0D02*\nX20000000Y0D01*\nX20000000Y10000000D01*\nX0Y10000000D01*\nX0Y0D01*\nM02*\n'),
      'b-PTH.drl': utf8.encode('M48\nMETRIC,TZ\nT01C0.800\n%\nT01\nX005000Y005000\nM30\n'),
    }, title: 'gerber-test');
    final layout = ExternalBoardLoader.fromGerberBoard(board);
    expect(layout.width, closeTo(20.0, 0.2));
    expect(layout.height, closeTo(10.0, 0.2));
    expect(layout.tracks.length, 1);
    expect(layout.parts.length, 1);
    expect(layout.parts.first.footprint.pads.first.drill, closeTo(0.8, 0.05));
  });
}
