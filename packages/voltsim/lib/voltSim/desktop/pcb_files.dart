import 'dart:io';

import '../circuit_model.dart';
import 'pcb_export.dart';
import 'workspace.dart';

/// Writes the PCB hand-off files (KiCad netlist, JLCPCB BOM, SPICE netlist
/// and a short how-to) into a folder the user picks.
class PcbFiles {
  PcbFiles._();

  /// Returns a short summary, or null when the user cancelled.
  static Future<String?> exportAll(CircuitBoard board, String name) async {
    final base = await WorkspaceSettings.instance.pickFolder();
    if (base == null) return null;

    final safe = name.replaceAll(RegExp(r'[^A-Za-z0-9 ._-]+'), '_').trim();
    final stem = safe.isEmpty ? 'circuit' : safe;
    final sep = Platform.pathSeparator;
    final dir = Directory('$base$sep$stem-pcb');
    if (!await dir.exists()) await dir.create(recursive: true);

    final design = PcbExport.build(board);
    if (design.parts.isEmpty) {
      throw StateError('The circuit has no parts to export.');
    }
    final net = PcbExport.kicadNetlist(design, source: '$stem.voltsim');
    final bom = PcbExport.jlcpcbBom(design);
    final cir = PcbExport.spice(board, design, title: stem);

    Future<void> write(String file, String text) =>
        File('${dir.path}$sep$file').writeAsString(text, flush: true);

    await write('$stem.net', net);
    await write('$stem-bom-jlcpcb.csv', bom);
    await write('$stem.cir', cir);
    await write('README.txt', _readme(stem, design));
    return '${dir.path}  (${design.parts.length} parts, ${design.nets.length} nets)';
  }

  static String _readme(String stem, PcbDesign d) => '''
VoltSim -> PCB hand-off for "$stem"

Files
  $stem.net                KiCad netlist (parts, footprints and connections)
  $stem-bom-jlcpcb.csv     Parts list in JLCPCB's column format
  $stem.cir                SPICE netlist (ngspice / LTspice)

Making a PCB with KiCad
  1. Open KiCad, create a project, open the PCB Editor.
  2. File > Import > Netlist..., pick $stem.net, click "Update PCB".
     Every part appears with its footprint and rat's-nest lines.
  3. Place the parts, draw the board outline (Edge.Cuts), route the tracks.
  4. Run Inspect > Design Rules Checker.
  5. File > Fabrication Outputs > Gerbers (and Drill Files). Zip them.
  6. Upload the zip at jlcpcb.com. For assembly also upload the BOM and a
     placement (CPL) file, which KiCad makes under Fabrication Outputs.

Important
  * This hand-off is for laying the board out in KiCad (or EasyEDA, Altium,
    ...). If you lay the board out inside VoltSim instead (File > PCB board),
    VoltSim writes the Gerber and drill files itself.
  * Footprints are common through-hole choices (axial resistor, 5 mm LED, TO-92).
    Change them in KiCad if you want surface-mount parts. The BOM lists
    0805 / SOT-23 sizes for JLCPCB assembly. The LCSC part number column is
    empty: pick parts on jlcpcb.com/parts or lcsc.com and fill it in.
  * Pad numbers: diodes and LEDs use KiCad's pad 1 = cathode, pad 2 = anode.
    A transistor is E-B-C on pads 1-2-3 (TO-92). Check these against the real
    part's datasheet.
  * Sources, microcontroller boards and logic blocks come out as pin headers
    (one pad per pin, in VoltSim's pin order) because they are not real
    components. Replace them with the real chip or connector in KiCad.
  * ${d.parts.length} parts, ${d.nets.length} nets.
''';
}
