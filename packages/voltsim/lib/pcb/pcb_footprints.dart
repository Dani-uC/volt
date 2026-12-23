import 'dart:math' as math;

/// Land-pattern geometry for the board editor, in millimetres. Every
/// footprint is centred on its own origin, x to the right, y down.
enum PadShape { circle, rect, oval }

class PcbPad {
  const PcbPad(
    this.number,
    this.x,
    this.y,
    this.w,
    this.h,
    this.drill,
    this.shape,
  );

  final String number;
  final double x, y;

  /// Copper size (mm).
  final double w, h;

  /// Drill diameter (mm); 0 for a surface-mount pad.
  final double drill;
  final PadShape shape;

  bool get isThrough => drill > 0;
}

class SilkLine {
  const SilkLine(this.x1, this.y1, this.x2, this.y2);
  final double x1, y1, x2, y2;
}

class SilkCircle {
  const SilkCircle(this.cx, this.cy, this.r);
  final double cx, cy, r;
}

class Footprint {
  const Footprint({
    required this.name,
    required this.pads,
    required this.lines,
    required this.circles,
    required this.halfW,
    required this.halfH,
  });

  final String name;
  final List<PcbPad> pads;
  final List<SilkLine> lines;
  final List<SilkCircle> circles;

  /// Half the courtyard (keep-out) size, mm.
  final double halfW, halfH;
}

List<SilkLine> _rect(double w, double h) => [
  SilkLine(-w / 2, -h / 2, w / 2, -h / 2),
  SilkLine(w / 2, -h / 2, w / 2, h / 2),
  SilkLine(w / 2, h / 2, -w / 2, h / 2),
  SilkLine(-w / 2, h / 2, -w / 2, -h / 2),
];

Footprint _twoPad(
  String name, {
  required double pitch,
  required double bodyW,
  required double bodyH,
  double pad = 1.8,
  double drill = 0.9,
  bool firstSquare = false,
}) {
  final shape = firstSquare ? PadShape.rect : PadShape.circle;
  return Footprint(
    name: name,
    pads: [
      PcbPad('1', -pitch / 2, 0, pad, pad, drill, shape),
      PcbPad('2', pitch / 2, 0, pad, pad, drill, PadShape.circle),
    ],
    lines: _rect(bodyW, bodyH),
    circles: const [],
    halfW: math.max(pitch / 2 + pad / 2, bodyW / 2) + 0.5,
    halfH: math.max(pad / 2, bodyH / 2) + 0.5,
  );
}

Footprint _inline3(String name, {required double bodyW, required double bodyH}) {
  return Footprint(
    name: name,
    pads: const [
      PcbPad('1', -2.54, 0, 1.6, 1.9, 1.0, PadShape.rect),
      PcbPad('2', 0, 0, 1.6, 1.9, 1.0, PadShape.oval),
      PcbPad('3', 2.54, 0, 1.6, 1.9, 1.0, PadShape.oval),
    ],
    lines: _rect(bodyW, bodyH),
    circles: const [],
    halfW: math.max(2.54 + 0.8, bodyW / 2) + 0.5,
    halfH: math.max(0.95, bodyH / 2) + 0.5,
  );
}

Footprint _header(int n) {
  final pads = <PcbPad>[
    for (var i = 0; i < n; i++)
      PcbPad(
        '${i + 1}',
        0,
        (i - (n - 1) / 2) * 2.54,
        1.7,
        1.7,
        1.0,
        i == 0 ? PadShape.rect : PadShape.circle,
      ),
  ];
  return Footprint(
    name: 'PinHeader_1x$n',
    pads: pads,
    lines: _rect(2.54, n * 2.54),
    circles: const [],
    halfW: 1.77 + 0.5,
    halfH: n * 2.54 / 2 + 0.5,
  );
}

/// Finds the geometry for a KiCad footprint name (as written by the
/// netlist export). Unknown names fall back to a pin header with
/// [padCount] pads, so the part is always there to place.
Footprint footprintFor(String kicadName, {int padCount = 2}) {
  final n = kicadName.contains(':')
      ? kicadName.substring(kicadName.indexOf(':') + 1)
      : kicadName;
  if (n.startsWith('R_Axial_DIN0207')) {
    return _twoPad('R_Axial', pitch: 10.16, bodyW: 6.3, bodyH: 2.5);
  }
  if (n.startsWith('C_Disc')) {
    return _twoPad('C_Disc', pitch: 5.0, bodyW: 5.0, bodyH: 2.5);
  }
  if (n.startsWith('L_Axial')) {
    return _twoPad('L_Axial', pitch: 7.62, bodyW: 5.3, bodyH: 2.2);
  }
  if (n.startsWith('D_DO-35')) {
    return _twoPad(
      'D_DO-35',
      pitch: 7.62,
      bodyW: 4.0,
      bodyH: 2.0,
      firstSquare: true,
    );
  }
  if (n.startsWith('LED_D5.0mm')) {
    return Footprint(
      name: 'LED_D5.0mm',
      pads: const [
        PcbPad('1', -1.27, 0, 1.8, 1.8, 0.9, PadShape.rect),
        PcbPad('2', 1.27, 0, 1.8, 1.8, 0.9, PadShape.circle),
      ],
      lines: const [],
      circles: const [SilkCircle(0, 0, 2.5)],
      halfW: 3.0,
      halfH: 3.0,
    );
  }
  if (n.startsWith('TO-92')) {
    return _inline3('TO-92', bodyW: 5.0, bodyH: 4.0);
  }
  if (n.startsWith('TO-220')) {
    return _inline3('TO-220', bodyW: 10.0, bodyH: 4.5);
  }
  final m = RegExp(r'PinHeader_1x(\d+)').firstMatch(n);
  final count = m != null ? int.parse(m.group(1)!) : padCount;
  return _header(count.clamp(1, 40));
}
