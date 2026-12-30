import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:voltsim/pcb/gerber_parser.dart';
import 'package:voltsim/pcb/zip_writer.dart';

void main() {
  test('parses RS-274X Gerber, Excellon drill, and ZIP round-trip', () {
    const fCu = '''
%FSLAX36Y36*%
%MOMM*%
%ADD10C,0.400000*%
%ADD11R,1.600000X0.900000*%
D10*
X10000000Y10000000D02*
X20000000Y10000000D01*
D11*
X10000000Y10000000D03*
M02*
''';
    const edge = '''
%FSLAX36Y36*%
%MOMM*%
%ADD10C,0.100000*%
D10*
X0Y0D02*
X30000000Y0D01*
X30000000Y20000000D01*
X0Y20000000D01*
X0Y0D01*
M02*
''';
    const drl = '''
M48
METRIC,TZ
T01C0.800
%
T01
X010000Y010000
M30
''';

    final zipBytes = ZipWriter.build({
      'demo-F_Cu.gtl': utf8.encode(fCu),
      'demo-Edge_Cuts.gm1': utf8.encode(edge),
      'demo-PTH.drl': utf8.encode(drl),
    });

    final extracted = ZipReader.extract(Uint8List.fromList(zipBytes));
    expect(extracted.keys, containsAll(['demo-F_Cu.gtl', 'demo-Edge_Cuts.gm1', 'demo-PTH.drl']));

    final board = GerberParser.parseFiles(extracted, title: 'demo');
    expect(board.layers.length, 3);
    expect(board.width, closeTo(30.0, 0.2));
    expect(board.height, closeTo(20.0, 0.2));

    final scene = jsonDecode(board.to3dSceneJson()) as Map<String, dynamic>;
    expect(scene['parts'], isEmpty);
    expect((scene['holes'] as List).length, 1);
    expect(((scene['cu_top'] as Map)['caps'] as List), isNotEmpty);
    expect(((scene['cu_top'] as Map)['rects'] as List), isNotEmpty);
  });
}
