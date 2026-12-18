import 'dart:ui' show Offset;

import 'package:flutter_test/flutter_test.dart';

import 'package:voltsim/voltSim/wire_hops.dart';

HopWire _wire(String id, Object net, List<Offset> pts) =>
    HopWire(id: id, net: net, points: pts);

void main() {
  const r = 5.0;

  test('perpendicular crossing gives one hop on the horizontal wire', () {
    final h = _wire('b', 'n1', [const Offset(0, 50), const Offset(100, 50)]);
    final v = _wire('a', 'n2', [const Offset(50, 0), const Offset(50, 100)]);
    final hops = computeWireHops([v, h], radius: r);

    expect(hops.keys, ['b']);
    expect(hops['b']!.length, 1);
    expect(hops['b']!.first.point.dx, closeTo(50, 1e-9));
    expect(hops['b']!.first.point.dy, closeTo(50, 1e-9));
    expect(hops['b']!.first.distance, closeTo(50, 1e-9));
  });

  test('same net never hops', () {
    final h = _wire('h', 'n', [const Offset(0, 50), const Offset(100, 50)]);
    final v = _wire('v', 'n', [const Offset(50, 0), const Offset(50, 100)]);
    expect(computeWireHops([h, v], radius: r), isEmpty);
  });

  test('T-junction and shared endpoint give no hop', () {
    final h = _wire('h', 'n1', [const Offset(0, 50), const Offset(100, 50)]);
    final tee = _wire('t', 'n2', [const Offset(50, 50), const Offset(50, 100)]);
    expect(computeWireHops([h, tee], radius: r), isEmpty);

    final corner = _wire('c', 'n3', [
      const Offset(100, 50),
      const Offset(100, 0),
    ]);
    expect(computeWireHops([h, corner], radius: r), isEmpty);
  });

  test('parallel wires give no hop', () {
    final a = _wire('a', 'n1', [const Offset(0, 0), const Offset(100, 0)]);
    final b = _wire('b', 'n2', [const Offset(0, 20), const Offset(100, 20)]);
    final c = _wire('c', 'n3', [const Offset(30, 0), const Offset(120, 0)]);
    expect(computeWireHops([a, b, c], radius: r), isEmpty);
  });

  test('two crossings on one segment give two hops sorted along it', () {
    final h = _wire('h', 'n1', [const Offset(0, 50), const Offset(200, 50)]);
    final v1 = _wire('v1', 'n2', [const Offset(150, 0), const Offset(150, 100)]);
    final v2 = _wire('v2', 'n3', [const Offset(60, 0), const Offset(60, 100)]);
    final hops = computeWireHops([h, v1, v2], radius: r);

    expect(hops.keys, ['h']);
    final list = hops['h']!;
    expect(list.length, 2);
    expect(list[0].distance, closeTo(60, 1e-9));
    expect(list[1].distance, closeTo(150, 1e-9));
  });

  test('hop choice is independent of input order', () {
    final h = _wire('h', 'n1', [const Offset(0, 50), const Offset(100, 50)]);
    final v = _wire('v', 'n2', [const Offset(50, 0), const Offset(50, 100)]);
    expect(computeWireHops([h, v], radius: r).keys, ['h']);
    expect(computeWireHops([v, h], radius: r).keys, ['h']);
  });

  test('buildHopPath produces a path spanning the polyline', () {
    final pts = [const Offset(0, 50), const Offset(100, 50)];
    final hops = computeWireHops([
      _wire('h', 'n1', pts),
      _wire('v', 'n2', [const Offset(50, 0), const Offset(50, 100)]),
    ], radius: r);
    final path = buildHopPath(pts, hops['h']!, r);
    final bounds = path.getBounds();
    expect(bounds.left, closeTo(0, 1e-6));
    expect(bounds.right, closeTo(100, 1e-6));
    expect(bounds.top, lessThan(50)); // bump goes up
    expect(bounds.bottom, closeTo(50, 1e-6));
  });
}
