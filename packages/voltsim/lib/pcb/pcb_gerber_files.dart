import 'dart:convert';
import 'dart:io';

import '../voltSim/desktop/workspace.dart';
import 'pcb_gerber.dart';
import 'pcb_layout.dart';
import 'zip_writer.dart';

/// Writes the fabrication files for a finished board into a folder the user
/// picks: every Gerber and drill file on its own, plus one zip to upload to
/// a PCB maker such as JLCPCB.
class PcbGerberFiles {
  PcbGerberFiles._();

  static String _stem(String name) {
    final s = name.replaceAll(RegExp(r'[^A-Za-z0-9 ._-]+'), '_').trim();
    return s.isEmpty ? 'circuit' : s;
  }

  /// Returns a short summary, or null when the user cancelled.
  static Future<String?> export(PcbLayout layout, String name) async {
    final base = await WorkspaceSettings.instance.pickFolder();
    if (base == null) return null;

    final stem = _stem(name);
    final sep = Platform.pathSeparator;
    final dir = Directory('$base$sep$stem-gerber');
    if (!await dir.exists()) await dir.create(recursive: true);

    final files = GerberExport.build(layout, stem);
    final bytes = <String, List<int>>{};
    for (final f in files) {
      final data = utf8.encode(f.text);
      bytes[f.name] = data;
      await File('${dir.path}$sep${f.name}').writeAsBytes(data, flush: true);
    }
    await File('${dir.path}$sep$stem-gerber.zip').writeAsBytes(
      ZipWriter.build(bytes),
      flush: true,
    );
    await File('${dir.path}${sep}README.txt').writeAsString(
      _readme(stem, layout, files),
      flush: true,
    );
    return '${dir.path}  (${files.length} files + $stem-gerber.zip)';
  }

  static String _readme(String stem, PcbLayout l, List<FabFile> files) => '''
Fabrication files for "$stem" (${l.copperLayers}-layer board, ${l.width.toStringAsFixed(1)} x ${l.height.toStringAsFixed(1)} mm)

Upload $stem-gerber.zip to your PCB maker (for example jlcpcb.com > Order now >
Add Gerber file). Check the picture the website draws before you pay.

Files
${files.map((f) => '  ${f.name}').join('\n')}

  *-F_Cu.gtl / *-B_Cu.gbl   copper, top and bottom
  *-F_Mask.gts / *-B_Mask.gbs   solder mask openings (vias are covered)
  *-F_Silkscreen.gto        white printing on the top: part outlines and names
  *-Edge_Cuts.gm1           the board outline
  *-PTH.drl                 drill file (plated holes: part pins and vias)
  *-B_Silkscreen / *_Paste / *-NPTH   written only when the board needs them:
                            bottom printing, solder-paste stencil, screw holes

  *-In*_Cu.g*               inner copper layers, counted from the top

Suggested order options: ${l.copperLayers} layers, 1.6 mm thick, HASL, any solder mask colour.
Run "Check rules" in the VoltSim board editor first. These files follow the
standard Gerber (RS-274X) and Excellon formats, but a board maker's own viewer
is the final check. You can also open them in KiCad's Gerber Viewer.
''';
}
