import 'dart:convert';

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:voltsim/pcb/pcb_footprints.dart';
import 'package:voltsim/pcb/pcb_gerber.dart';
import 'package:voltsim/pcb/pcb_layout.dart';
import 'package:voltsim/pcb/pcb_routing.dart';
import 'package:voltsim/pcb/zip_writer.dart';

PcbLayout _board() {
  final l = PcbLayout(width: 40, height: 30);
  final fp = footprintFor('R_Axial_DIN0207');
  l.parts.add(PlacedPart(ref: 'R1', value: '1k', type: 'Resistor', footprint: fp, x: 10, y: 10));
  l.parts.add(PlacedPart(ref: 'R2', value: '2k', type: 'Resistor', footprint: fp, x: 10, y: 20));
  l.padNet['R1/2'] = 'N1';
  l.padNet['R2/2'] = 'N1';
  l.tracks.add(
    PcbTrack(
      id: l.newId(),
      layer: kTopLayer,
      width: 0.4,
      net: 'N1',
      points: const [Offset(15.08, 10), Offset(15.08, 20)],
    ),
  );
  l.vias.add(PcbVia(id: l.newId(), x: 25, y: 15, net: 'N1'));
  return l;
}

FabFile _file(List<FabFile> files, String ext) =>
    files.firstWhere((f) => f.name.endsWith(ext));

int _count(String text, String needle) => needle.allMatches(text).length;

void main() {
  test('writes the standard set of fabrication files', () {
    final files = GerberExport.build(_board(), 'demo');
    expect(files.map((f) => f.name), [
      'demo-F_Cu.gtl',
      'demo-B_Cu.gbl',
      'demo-F_Mask.gts',
      'demo-B_Mask.gbs',
      'demo-F_Silkscreen.gto',
      'demo-Edge_Cuts.gm1',
      'demo-PTH.drl',
    ]);
  });

  test('top copper has pads, the via and the track, with y flipped', () {
    final top = _file(GerberExport.build(_board(), 'demo'), '.gtl').text;
    expect(top, contains('%FSLAX46Y46*%'));
    expect(top, contains('%MOMM*%'));
    expect(top, contains('%TF.FileFunction,Copper,L1,Top*%'));
    expect(top, contains('M02*'));
    // R1 pad 2 is at (15.08, 10) on a 30 mm tall board -> y = 20.
    expect(top, contains('X15080000Y20000000D03*'));
    expect(top, contains('X15080000Y20000000D02*'));
    expect(top, contains('X15080000Y10000000D01*'));
    // 4 pads + 1 via flashed.
    expect(_count(top, 'D03*'), 5);
    expect(top, contains('%ADD10C,1.800000*%'));
  });

  test('bottom copper has the through-hole pads and via but not the top track', () {
    final bottom = _file(GerberExport.build(_board(), 'demo'), '.gbl').text;
    expect(bottom, contains('%TF.FileFunction,Copper,L2,Bot*%'));
    expect(_count(bottom, 'D03*'), 5);
    expect(bottom, isNot(contains('D01*')));
  });

  test('mask openings are bigger than the pads and leave vias covered', () {
    final mask = _file(GerberExport.build(_board(), 'demo'), '.gts').text;
    expect(_count(mask, 'D03*'), 4);
    expect(mask, contains('C,1.900000'));
    expect(mask, contains('%TF.FilePolarity,Negative*%'));
  });

  test('outline is a closed rectangle of the board size', () {
    final edge = _file(GerberExport.build(_board(), 'demo'), '.gm1').text;
    expect(edge, contains('X0Y30000000D02*'));
    expect(edge, contains('X40000000Y30000000D01*'));
    expect(edge, contains('X40000000Y0D01*'));
    expect(_count(edge, 'D01*'), 4);
  });

  test('drill file groups holes by size and flips y', () {
    final drl = GerberExport.drill(_board());
    expect(drl, startsWith('M48'));
    expect(drl, contains('METRIC'));
    expect(drl, contains('T1C0.400'));
    expect(drl, contains('T2C0.900'));
    expect(drl, contains('X25.0000Y15.0000'));
    expect(drl, contains('X15.0800Y20.0000'));
    expect(drl.trim().endsWith('M30'), isTrue);
  });

  test('designator text becomes strokes near the requested spot', () {
    final lines = GerberExport.textLines('R1', const Offset(10, 5), 1.0);
    expect(lines, isNotEmpty);
    for (final line in lines) {
      for (final p in line) {
        expect((p.dx - 10).abs(), lessThan(1.5));
        expect((p.dy - 5).abs(), lessThan(0.8));
      }
    }
  });

  test('zip files have the right structure and checksum', () {
    expect(ZipWriter.crc32(utf8.encode('123456789')), 0xCBF43926);
    final zip = ZipWriter.build({
      'a.txt': utf8.encode('hello'),
      'b.txt': utf8.encode('world!'),
    });
    expect(zip.sublist(0, 4), [0x50, 0x4B, 0x03, 0x04]);
    final end = zip.length - 22;
    expect(zip.sublist(end, end + 4), [0x50, 0x4B, 0x05, 0x06]);
    expect(zip[end + 8], 2); // entries on this disk
    expect(zip[end + 10], 2); // entries in total
  });
}
