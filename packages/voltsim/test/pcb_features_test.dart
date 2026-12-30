import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:voltsim/pcb/pcb_autoroute.dart';
import 'package:voltsim/pcb/pcb_drc.dart';
import 'package:voltsim/pcb/pcb_footprints.dart';
import 'package:voltsim/pcb/pcb_gerber.dart';
import 'package:voltsim/pcb/pcb_layout.dart';
import 'package:voltsim/pcb/pcb_objects.dart';
import 'package:voltsim/pcb/pcb_outputs.dart';
import 'package:voltsim/pcb/pcb_pour.dart';
import 'package:voltsim/pcb/pcb_routing.dart';
import 'package:voltsim/pcb/pcb_tools.dart';

void _part(PcbLayout l, String ref, String fp, double x, double y, List<String?> nets, {int side = kTopLayer}) {
  l.parts.add(PlacedPart(ref: ref, value: '1k', type: 'Resistor', footprint: footprintByName(fp)!, x: x, y: y, side: side));
  for (var i = 0; i < nets.length; i++) {
    final net = nets[i];
    if (net == null) continue;
    l.padNet['$ref/${i + 1}'] = net;
    l.nets.putIfAbsent(net, () => []).add(MapEntry(ref, '${i + 1}'));
  }
}

/// Nets that have to cross each other, with through-hole and surface-mount parts.
PcbLayout _crossing({int layers = 2}) {
  final l = PcbLayout(width: 50, height: 40)..setCopperLayers(layers);
  _part(l, 'U1', 'SOIC-8', 15, 20, ['A', 'B', 'C', 'D', 'E', 'F', 'G', 'H']);
  _part(l, 'U2', 'DIP-8', 35, 20, ['H', 'G', 'F', 'E', 'D', 'C', 'B', 'A']);
  _part(l, 'R1', 'R_0805', 25, 8, ['A', 'H']);
  _part(l, 'R2', 'R_0603', 25, 33, ['D', 'E'], side: kBottomLayer);
  return l;
}

void main() {
  test('library footprints have unique names and no pads too close together', () {
    final names = <String>{};
    for (final f in kFootprintLibrary) {
      expect(names.add(f.name), isTrue);
      final l = PcbLayout(width: 80, height: 80);
      l.parts.add(PlacedPart(ref: 'X1', value: '', type: '', footprint: f, x: 40, y: 40));
      expect(PcbDrc.run(l).map((i) => '${f.name}: ${i.message}').toList(), isEmpty);
    }
  });

  test('surface-mount pads follow the side their part is on', () {
    final l = PcbLayout(width: 30, height: 30);
    _part(l, 'R1', 'R_0805', 15, 15, ['A', 'B'], side: kBottomLayer);
    expect(PcbDrc.items(l).every((i) => i.mask == layerBit(kBottomLayer)), isTrue);
    // Mirrored: pad 1 is now on the right.
    expect(l.parts.first.padPosition(l.parts.first.footprint.pads.first).dx, greaterThan(15));
  });

  for (final layers in [2, 4]) {
    test('auto-route on $layers layers connects everything and passes the rules', () {
      final l = _crossing(layers: layers);
      final r = AutoRouter(l).run();
      expect(r.failed, 0);
      expect(PcbDrc.airWires(l), isEmpty);
      expect(PcbDrc.run(l).map((i) => i.message).toList(), isEmpty);
    });
  }

  test('auto-route stays out of keep-outs and clear of holes', () {
    final l = _crossing();
    l.items.add(PcbKeepout(l.newId(), const [Offset(23, 16), Offset(27, 16), Offset(27, 24), Offset(23, 24)]));
    l.items.add(PcbHole(l.newId(), const Offset(25, 28), 3.2));
    AutoRouter(l).run();
    expect(PcbDrc.run(l).where((i) => i.kind != 'unrouted').map((i) => i.message).toList(), isEmpty);
  });

  test('an inner track does not touch a top surface-mount pad', () {
    final l = PcbLayout(width: 30, height: 30)..setCopperLayers(4);
    _part(l, 'R1', 'R_0805', 15, 15, ['A', 'B']);
    l.tracks.add(PcbTrack(id: l.newId(), layer: 2, width: 0.4, net: 'C', points: const [Offset(5, 15), Offset(25, 15)]));
    expect(PcbDrc.run(l), isEmpty);
    l.tracks.first.layer = kTopLayer;
    expect(PcbDrc.run(l), isNotEmpty);
  });

  test('removing layers removes what was on them', () {
    final l = PcbLayout()..setCopperLayers(4);
    l.tracks.add(PcbTrack(id: l.newId(), layer: 3, width: 0.4, net: 'A', points: const [Offset(1, 1), Offset(9, 1)]));
    l.setCopperLayers(2);
    expect(l.tracks, isEmpty);
  });

  test('a four-layer board writes its inner layers', () {
    final l = _crossing(layers: 4);
    final files = {for (final f in GerberExport.build(l, 'd')) f.name: f.text};
    expect(files['d-In1_Cu.g2'], contains('Copper,L2,Inr'));
    expect(files['d-In2_Cu.g3'], contains('Copper,L3,Inr'));
    expect(files['d-B_Cu.gbl'], contains('Copper,L4,Bot'));
    expect(files['d-PTH.drl'], contains('Plated,1,4,PTH'));
    expect(files.keys, containsAll(['d-F_Paste.gtp', 'd-B_Paste.gbp', 'd-B_Silkscreen.gbo']));
  });

  test('pours, stitching vias and teardrops', () {
    final l = PcbLayout(width: 40, height: 30);
    _part(l, 'J1', 'PinHeader_1x2', 8, 15, ['GND', 'S']);
    _part(l, 'J2', 'PinHeader_1x2', 32, 15, ['GND', 'S']);
    for (final layer in [kTopLayer, kBottomLayer]) {
      l.pours.add(PcbPour(id: l.newId(), layer: layer, net: 'GND'));
    }
    expect(PcbTools.stitch(l, 'GND'), greaterThan(0));
    AutoRouter(l).run();
    l.teardrops = true;
    expect(PourFiller.fill(l), isNotEmpty);
    expect(PcbTools.teardrops(l), isNotEmpty);
    expect(PcbDrc.run(l).map((i) => i.message).toList(), isEmpty);
  });

  test('the new board data survives save and undo', () {
    final l = _crossing(layers: 6);
    l.items
      ..add(PcbText(l.newId(), const Offset(5, 5), 'VOLT', layer: GraphicLayer.bottomSilk))
      ..add(PcbGraphic(l.newId(), GraphicKind.arc, const [Offset(1, 1), Offset(2, 2), Offset(3, 1)]))
      ..add(PcbDimension(l.newId(), const Offset(0, 0), const Offset(10, 0)));
    l.netWidths['A'] = 0.8;
    l.rules = const DesignRules(clearance: 0.15);
    l.teardrops = true;
    l.parts.first.locked = true;
    final saved = l.toJson();
    l.items.clear();
    l.setCopperLayers(2);
    l.netWidths.clear();
    l.parts.first.locked = false;
    l.restore(saved);
    expect(l.items.length, 3);
    expect(l.copperLayers, 6);
    expect(l.netWidths['A'], 0.8);
    expect(l.rules.clearance, 0.15);
    expect(l.parts.first.locked, isTrue);
    expect(l.parts.last.side, kBottomLayer);
  });

  test('assembly and picture exports', () {
    final l = _crossing();
    expect(PcbOutputs.bom(l), contains('R_0805'));
    final cpl = PcbOutputs.placement(l);
    expect(cpl, contains('R2,25.000mm,7.000mm,Bottom'));
    expect(cpl, isNot(contains('U2,'))); // through-hole parts are not listed
    expect(PcbOutputs.svg(l), startsWith('<svg'));
  });
}
