import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:voltsim/pcb/pcb_drc.dart';
import 'package:voltsim/pcb/pcb_footprints.dart';
import 'package:voltsim/pcb/pcb_layout.dart';
import 'package:voltsim/pcb/pcb_routing.dart';

/// Two resistors, one above the other. Their right-hand pads (R1/2 and R2/2)
/// are net N1, at (15.08, 10) and (15.08, 20). The left pads are on nets of
/// their own that have nothing else on them.
PcbLayout _board() {
  final l = PcbLayout(width: 40, height: 30);
  final fp = footprintFor('R_Axial_DIN0207');
  l.parts.add(
    PlacedPart(ref: 'R1', value: '1k', type: 'Resistor', footprint: fp, x: 10, y: 10),
  );
  l.parts.add(
    PlacedPart(ref: 'R2', value: '2k', type: 'Resistor', footprint: fp, x: 10, y: 20),
  );
  l.padNet['R1/1'] = 'A';
  l.padNet['R1/2'] = 'N1';
  l.padNet['R2/1'] = 'B';
  l.padNet['R2/2'] = 'N1';
  l.nets['N1'] = [const MapEntry('R1', '2'), const MapEntry('R2', '2')];
  return l;
}

PcbTrack _track(PcbLayout l, List<Offset> pts, {int layer = kTopLayer, String net = 'N1', double w = 0.4}) {
  final t = PcbTrack(id: l.newId(), layer: layer, width: w, net: net, points: pts);
  l.tracks.add(t);
  return t;
}

void main() {
  test('geometry distances', () {
    expect(distSegSeg(const Offset(0, 0), const Offset(4, 4), const Offset(0, 4), const Offset(4, 0)), 0);
    expect(distSegSeg(const Offset(0, 0), const Offset(4, 0), const Offset(0, 3), const Offset(4, 3)), closeTo(3, 1e-9));
    expect(distPointSeg(const Offset(2, 2), const Offset(0, 0), const Offset(4, 0)), closeTo(2, 1e-9));
    expect(distSegRect(const Offset(-1, 1), const Offset(5, 1), const Rect.fromLTWH(1, 0, 2, 2)), 0);
    expect(distRectRect(const Rect.fromLTWH(0, 0, 1, 1), const Rect.fromLTWH(3, 0, 1, 1)), closeTo(2, 1e-9));
  });

  test('simplify drops repeats and straight-through points', () {
    final out = PcbTrack.simplify(const [
      Offset(0, 0),
      Offset(0, 0),
      Offset(1, 0),
      Offset(2, 0),
      Offset(2, 2),
    ]);
    expect(out, const [Offset(0, 0), Offset(2, 0), Offset(2, 2)]);
  });

  test('an unrouted net shows one air wire until a track joins it', () {
    final l = _board();
    expect(PcbDrc.airWires(l).length, 1);
    expect(PcbDrc.airWires(l).first.net, 'N1');

    final t = _track(l, const [Offset(15.08, 10), Offset(15.08, 15)]);
    expect(PcbDrc.airWires(l).length, 1, reason: 'track stops halfway');

    t.points
      ..clear()
      ..addAll(const [Offset(15.08, 10), Offset(15.08, 20)]);
    expect(PcbDrc.airWires(l), isEmpty);
    final issues = PcbDrc.run(l);
    expect(issues, isEmpty);
  });

  test('a via joins copper on the two layers', () {
    final l = _board();
    _track(l, const [Offset(15.08, 10), Offset(20, 10)]);
    _track(l, const [Offset(20, 10), Offset(20, 20)], layer: kBottomLayer);
    _track(l, const [Offset(20, 20), Offset(15.08, 20)]);
    expect(PcbDrc.airWires(l).length, 1, reason: 'no via yet');

    l.vias.add(PcbVia(id: l.newId(), x: 20, y: 10, net: 'N1'));
    l.vias.add(PcbVia(id: l.newId(), x: 20, y: 20, net: 'N1'));
    expect(PcbDrc.airWires(l), isEmpty);
    expect(PcbDrc.run(l), isEmpty);
  });

  test('a track over a pad of another net is a short circuit', () {
    final l = _board();
    _track(l, const [Offset(15.08, 10), Offset(4.92, 10)]);
    final issues = PcbDrc.run(l);
    expect(issues.where((i) => i.kind == 'short'), isNotEmpty);
  });

  test('copper too close to another net breaks the clearance rule', () {
    final l = _board();
    _track(l, const [Offset(6.2, 18), Offset(6.2, 22)]);
    final issues = PcbDrc.run(l);
    expect(issues.where((i) => i.kind == 'clearance'), isNotEmpty);
    expect(issues.where((i) => i.kind == 'short'), isEmpty);
  });

  test('thin tracks, small vias and edge copper are reported', () {
    final l = _board();
    _track(l, const [Offset(15.08, 10), Offset(15.08, 20)], w: 0.1);
    l.vias.add(PcbVia(id: l.newId(), x: 25, y: 15, net: 'N1', diameter: 0.5, drill: 0.4));
    _track(l, const [Offset(0.1, 25), Offset(5, 25)]);
    final kinds = PcbDrc.run(l).map((i) => i.kind).toSet();
    expect(kinds, containsAll(['width', 'via', 'edge']));
  });

  test('tracks and vias survive a save and load', () {
    final l = _board();
    final t = _track(l, const [Offset(15.08, 10), Offset(20, 10), Offset(20, 20)], layer: kBottomLayer);
    l.vias.add(PcbVia(id: l.newId(), x: 20, y: 20, net: 'N1'));

    final back = PcbTrack.fromJson(t.toJson());
    expect(back, isNotNull);
    expect(back!.layer, kBottomLayer);
    expect(back.points.length, 3);
    expect(back.net, 'N1');

    final json = l.toJson();
    expect((json['tracks'] as List).length, 1);
    expect((json['vias'] as List).length, 1);
    expect(PcbVia.fromJson((json['vias'] as List).first)!.net, 'N1');
    expect(PcbTrack.fromJson({'id': 1}), isNull);
  });

  test('the signature changes when a track is added', () {
    final l = _board();
    final before = l.signature;
    _track(l, const [Offset(15.08, 10), Offset(15.08, 20)]);
    expect(l.signature, isNot(before));
  });
}
