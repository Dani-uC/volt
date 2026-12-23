import 'dart:convert';

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:voltsim/pcb/pcb_footprints.dart';
import 'package:voltsim/pcb/pcb_layout.dart';
import 'package:voltsim/pcb/pcb_routing.dart';
import 'package:voltsim/pcb/viewer3d/pcb_3d_scene.dart';
import 'package:voltsim/pcb/viewer3d/render_bridge.dart';

PcbLayout _board() {
  final l = PcbLayout(width: 40, height: 30);
  final fp = footprintFor('R_Axial_DIN0207');
  l.parts.add(PlacedPart(ref: 'R1', value: '1k', type: 'Resistor', footprint: fp, x: 10, y: 10));
  l.parts.add(PlacedPart(ref: 'R2', value: '2k', type: 'Resistor', footprint: fp, x: 10, y: 20, rotation: 90));
  l.padNet['R1/2'] = 'N1';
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

void main() {
  test('scene description has copper, holes and parts', () {
    final json = jsonDecode(Pcb3dScene.build(_board())) as Map<String, dynamic>;
    expect(json['w'], 40);
    expect(json['h'], 30);
    final parts = json['parts'] as List;
    expect(parts.length, 2);
    expect((parts.first as Map)['fp'], 'R_Axial');
    expect((parts.first as Map)['pads'], hasLength(2));
    // 4 pad holes + 1 via hole.
    expect(json['holes'], hasLength(5));
    final top = json['cu_top'] as Map;
    // 4 round pads + 1 via + 1 track segment.
    expect((top['caps'] as List).length, 6);
    // The bottom has the pads and the via, not the track.
    expect(((json['cu_bot'] as Map)['caps'] as List).length, 5);
    expect(((json['silk'] as Map)['caps'] as List), isNotEmpty);
  });

  test('3D engine renders a board when the library has been built', () {
    VoltRenderer? r;
    try {
      r = VoltRenderer.create(Pcb3dScene.build(_board()));
    } on RenderEngineException catch (e) {
      markTestSkipped('3D engine not built: $e');
      return;
    }
    try {
      final info = r.sceneInfo();
      expect(info.radius, greaterThan(10));
      r.setStyle(mask: 0, gold: true);
      r.setView(
        64,
        40,
        eye: [info.centre[0], info.centre[1] - 60, 50],
        target: info.centre,
      );
      expect(r.pixels().length, 64 * 40 * 4);
    } finally {
      r.dispose();
    }
  });
}
