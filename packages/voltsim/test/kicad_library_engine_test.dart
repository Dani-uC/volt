import 'package:flutter_test/flutter_test.dart';
import 'package:voltsim/pcb/kicad_library_engine.dart';
import 'package:voltsim/pcb/pcb_footprints.dart';

void main() {
  test('parses .kicad_mod footprint into VoltSim Footprint', () {
    const mod = '''
(footprint "R_0805_2012Metric"
  (layer "F.Cu")
  (fp_line (start -1.0 -0.6) (end 1.0 -0.6) (layer "F.SilkS"))
  (fp_rect (start -1.5 -0.9) (end 1.5 0.9) (layer "F.Fab"))
  (fp_circle (center 0 0) (end 0.3 0) (layer "F.SilkS"))
  (pad "1" smd roundrect (at -0.95 0) (size 1.0 1.3))
  (pad "2" thru_hole circle (at 0.95 0 90) (size 1.6 1.2) (drill 0.8))
)
''';

    final fp = KicadFootprintParser.parse(mod, category: 'Resistor_SMD');
    expect(fp.name, 'R_0805_2012Metric');
    expect(fp.category, 'Resistor_SMD');
    expect(fp.pads.length, 2);
    expect(fp.pads[0].isThrough, isFalse);
    expect(fp.pads[1].isThrough, isTrue);
    expect(fp.pads[1].drill, closeTo(0.8, 0.01));
    expect(fp.pads[1].w, closeTo(1.2, 0.01));
    expect(fp.pads[1].h, closeTo(1.6, 0.01));
    expect(fp.lines.length, 1);
    expect(fp.circles.length, 1);
  });

  test('parses .kicad_sym library with extends inheritance and pins', () {
    const symLib = '''
(kicad_symbol_lib (version 20231120)
  (symbol "R_Base"
    (property "Reference" "R")
    (property "Value" "R_Base")
    (property "Footprint" "Resistor_SMD:R_0805_2012Metric")
    (symbol "R_Base_0_1"
      (rectangle (start -1.016 -2.54) (end 1.016 2.54))
    )
    (symbol "R_Base_1_1"
      (pin passive line (at 0 3.81 270) (length 1.27) (name "~") (number "1"))
      (pin passive line (at 0 -3.81 90) (length 1.27) (name "~") (number "2"))
    )
  )
  (symbol "R_10k"
    (extends "R_Base")
    (property "Value" "10k")
  )
)
''';

    final syms = KicadSymbolParser.parseLibrary('Device', symLib);
    expect(syms.length, 2);
    final derived = syms.firstWhere((s) => s.name == 'R_10k');
    expect(derived.referencePrefix, 'R');
    expect(derived.value, '10k');
    expect(derived.defaultFootprint, 'Resistor_SMD:R_0805_2012Metric');
    expect(derived.pins.length, 2);
    expect(derived.graphics.length, 1);
  });

  test('resolves bundled KiCad libraries if present on disk', () {
    final engine = KicadLibraryEngine.instance;
    engine.ensureIndexed();
    if (engine.root != null && engine.footprints.isNotEmpty) {
      final first = engine.footprints.first;
      final loaded = footprintByName(first.fullName);
      expect(loaded, isNotNull);
    }
  });
}
