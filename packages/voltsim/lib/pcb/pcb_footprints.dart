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

/// Extension used by the board editor.
extension FootprintInfo on Footprint {
  bool get hasThroughPads => pads.any((p) => p.isThrough);
  bool get hasSmdPads => pads.any((p) => !p.isThrough);

  /// True when there is a pad for every one of [numbers].
  bool covers(Iterable<String> numbers) {
    final have = {for (final p in pads) p.number};
    return numbers.every(have.contains);
  }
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
    this.category = 'Other',
  });

  final String name;

  /// Library group, for the footprint picker.
  final String category;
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
  String category = 'Other',
}) {
  final shape = firstSquare ? PadShape.rect : PadShape.circle;
  return Footprint(
    name: name,
    category: category,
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
    category: 'Transistor',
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
    category: 'Connector',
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
    return _twoPad('R_Axial', category: 'Resistor', pitch: 10.16, bodyW: 6.3, bodyH: 2.5);
  }
  if (n.startsWith('C_Disc')) {
    return _twoPad('C_Disc', category: 'Capacitor', pitch: 5.0, bodyW: 5.0, bodyH: 2.5);
  }
  if (n.startsWith('L_Axial')) {
    return _twoPad('L_Axial', category: 'Inductor', pitch: 7.62, bodyW: 5.3, bodyH: 2.2);
  }
  if (n.startsWith('D_DO-35')) {
    return _twoPad(
      'D_DO-35',
      category: 'Diode',
      pitch: 7.62,
      bodyW: 4.0,
      bodyH: 2.0,
      firstSquare: true,
    );
  }
  if (n.startsWith('LED_D5.0mm')) {
    return Footprint(
      name: 'LED_D5.0mm',
      category: 'LED',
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

// ----------------------------------------------------------------------
// library
//
// Sizes are common IPC-7351 "nominal" land patterns. Check the datasheet of
// the part you buy before ordering boards.
// ----------------------------------------------------------------------

Footprint _make(
  String name,
  String category,
  List<PcbPad> pads, {
  double bodyW = 0,
  double bodyH = 0,
  List<SilkLine> lines = const [],
  List<SilkCircle> circles = const [],
}) {
  var hw = bodyW / 2, hh = bodyH / 2;
  for (final p in pads) {
    hw = math.max(hw, p.x.abs() + p.w / 2);
    hh = math.max(hh, p.y.abs() + p.h / 2);
  }
  for (final c in circles) {
    hw = math.max(hw, c.cx.abs() + c.r);
    hh = math.max(hh, c.cy.abs() + c.r);
  }
  return Footprint(
    name: name,
    category: category,
    pads: pads,
    lines: lines,
    circles: circles,
    halfW: hw + 0.25,
    halfH: hh + 0.25,
  );
}

PcbPad _smd(int n, double x, double y, double w, double h) =>
    PcbPad('$n', x, y, w, h, 0, PadShape.rect);

PcbPad _tht(int n, double x, double y, {double d = 1.6, double drill = 0.8}) =>
    PcbPad('$n', x, y, d, d, drill, n == 1 ? PadShape.rect : PadShape.circle);

/// Two-terminal chip part. [gap] is the distance between pad centres.
Footprint _chip(String name, String category, double gap, double pw, double ph) {
  final edge = ph / 2 + 0.2;
  final inner = math.max(0.0, gap / 2 - pw / 2 - 0.15);
  return _make(name, category, [_smd(1, -gap / 2, 0, pw, ph), _smd(2, gap / 2, 0, pw, ph)],
      lines: inner <= 0.05
          ? const []
          : [SilkLine(-inner, -edge, inner, -edge), SilkLine(-inner, edge, inner, edge)]);
}

/// Gull-wing or flat-lead package with pads on the left and right. Pin 1 is
/// top-left and numbering runs counter-clockwise.
Footprint _dualSmd(String name, int pins, double pitch, double span, double pw, double ph,
    {String category = 'IC (SMD)'}) {
  final side = pins ~/ 2;
  double y(int i) => (i - (side - 1) / 2) * pitch;
  final bodyW = math.max(1.0, span - pw - 0.5);
  final bodyH = side * pitch + 0.2;
  return _make(
    name,
    category,
    [
      for (var i = 0; i < side; i++) _smd(i + 1, -span / 2, y(i), pw, ph),
      for (var i = 0; i < side; i++) _smd(side + i + 1, span / 2, y(side - 1 - i), pw, ph),
    ],
    bodyW: bodyW,
    bodyH: bodyH,
    lines: _rect(bodyW, bodyH),
    circles: [SilkCircle(-span / 2, y(0) - ph / 2 - 0.45, 0.18)],
  );
}

Footprint _quad(String name, int pins, double pitch, double span, double pw, double ph,
    double body, {double thermal = 0}) {
  final n = pins ~/ 4;
  double at(int i) => (i - (n - 1) / 2) * pitch;
  final half = span / 2;
  return _make(
    name,
    'IC (SMD)',
    [
      for (var i = 0; i < n; i++) _smd(i + 1, -half, at(i), pw, ph),
      for (var i = 0; i < n; i++) _smd(n + i + 1, at(i), half, ph, pw),
      for (var i = 0; i < n; i++) _smd(2 * n + i + 1, half, at(n - 1 - i), pw, ph),
      for (var i = 0; i < n; i++) _smd(3 * n + i + 1, at(n - 1 - i), -half, ph, pw),
      if (thermal > 0) _smd(pins + 1, 0, 0, thermal, thermal),
    ],
    bodyW: body,
    bodyH: body,
    circles: [SilkCircle(-half - 0.2, -half - 0.2, 0.2)],
    lines: [
      for (final sx in const [-1.0, 1.0])
        for (final sy in const [-1.0, 1.0]) ...[
          SilkLine(sx * body / 2, sy * body / 2, sx * (n * pitch / 2 + 0.25), sy * body / 2),
          SilkLine(sx * body / 2, sy * body / 2, sx * body / 2, sy * (n * pitch / 2 + 0.25)),
        ],
    ],
  );
}

Footprint _dip(int pins, {double row = 7.62}) {
  final side = pins ~/ 2;
  double y(int i) => (i - (side - 1) / 2) * 2.54;
  final bodyW = row - 2.0, bodyH = side * 2.54;
  return _make(
    'DIP-$pins${row > 10 ? '_W15.24mm' : ''}',
    'IC (through-hole)',
    [
      for (var i = 0; i < side; i++) _tht(i + 1, -row / 2, y(i)),
      for (var i = 0; i < side; i++) _tht(side + i + 1, row / 2, y(side - 1 - i)),
    ],
    bodyW: bodyW,
    bodyH: bodyH,
    lines: _rect(bodyW, bodyH),
    circles: [SilkCircle(0, -bodyH / 2 + 0.9, 0.5)],
  );
}

Footprint _header2(int perRow) {
  double y(int i) => (i - (perRow - 1) / 2) * 2.54;
  return _make(
    'PinHeader_2x$perRow',
    'Connector',
    [
      for (var i = 0; i < perRow; i++) ...[
        _tht(2 * i + 1, -1.27, y(i), d: 1.7, drill: 1.0),
        _tht(2 * i + 2, 1.27, y(i), d: 1.7, drill: 1.0),
      ],
    ],
    bodyW: 5.08,
    bodyH: perRow * 2.54,
    lines: _rect(5.08, perRow * 2.54),
  );
}

Footprint _row(String name, String category, int pins, double pitch, double d, double drill,
    double bodyW, double bodyH) {
  return _make(
    name,
    category,
    [for (var i = 0; i < pins; i++) _tht(i + 1, (i - (pins - 1) / 2) * pitch, 0, d: d, drill: drill)],
    bodyW: bodyW,
    bodyH: bodyH,
    lines: _rect(bodyW, bodyH),
  );
}

Footprint _radial(String name, double pitch, double dia, {double pad = 1.6, double drill = 0.8}) {
  return _make(
    name,
    'Capacitor',
    [_tht(1, -pitch / 2, 0, d: pad, drill: drill), _tht(2, pitch / 2, 0, d: pad, drill: drill)],
    circles: [SilkCircle(0, 0, dia / 2)],
    lines: [
      SilkLine(-dia / 2 - 1.0, -dia / 4, -dia / 2 - 0.2, -dia / 4),
      SilkLine(-dia / 2 - 0.6, -dia / 4 - 0.4, -dia / 2 - 0.6, -dia / 4 + 0.4),
    ],
  );
}

Footprint _sot(String name, List<PcbPad> pads, double bodyW, double bodyH, {String category = 'Transistor'}) =>
    _make(name, category, pads,
        bodyW: bodyW,
        bodyH: bodyH,
        lines: [
          SilkLine(-bodyW / 2, -bodyH / 2 - 0.15, bodyW / 2, -bodyH / 2 - 0.15),
          SilkLine(-bodyW / 2, bodyH / 2 + 0.15, bodyW / 2, bodyH / 2 + 0.15),
        ]);

/// Every footprint the picker offers.
final List<Footprint> kFootprintLibrary = List.unmodifiable(<Footprint>[
  // resistors
  footprintFor('R_Axial_DIN0207'),
  _chip('R_0402', 'Resistor', 0.96, 0.56, 0.62),
  _chip('R_0603', 'Resistor', 1.55, 0.80, 0.95),
  _chip('R_0805', 'Resistor', 1.82, 1.03, 1.40),
  _chip('R_1206', 'Resistor', 2.92, 1.12, 1.75),
  _chip('R_2512', 'Resistor', 6.10, 1.30, 3.35),
  // capacitors
  footprintFor('C_Disc'),
  _chip('C_0402', 'Capacitor', 0.96, 0.56, 0.62),
  _chip('C_0603', 'Capacitor', 1.55, 0.90, 0.95),
  _chip('C_0805', 'Capacitor', 1.90, 1.00, 1.45),
  _chip('C_1206', 'Capacitor', 2.95, 1.15, 1.80),
  _radial('CP_Radial_D5mm_P2.0mm', 2.0, 5.0, pad: 1.4, drill: 0.7),
  _radial('CP_Radial_D6.3mm_P2.5mm', 2.5, 6.3),
  _radial('CP_Radial_D8mm_P3.5mm', 3.5, 8.0),
  // inductors
  footprintFor('L_Axial'),
  _chip('L_0603', 'Inductor', 1.55, 0.90, 0.95),
  _chip('L_0805', 'Inductor', 1.90, 1.00, 1.45),
  _chip('L_1210', 'Inductor', 3.00, 1.20, 2.70),
  // diodes and LEDs
  footprintFor('D_DO-35'),
  _make('D_DO-41', 'Diode', [
    _tht(1, -5.08, 0, d: 2.2, drill: 1.1),
    _tht(2, 5.08, 0, d: 2.2, drill: 1.1),
  ], bodyW: 5.2, bodyH: 2.7, lines: [..._rect(5.2, 2.7), const SilkLine(-1.8, -1.35, -1.8, 1.35)]),
  _chip('D_SOD-123', 'Diode', 3.30, 0.90, 1.20),
  _chip('D_SOD-323', 'Diode', 2.10, 0.60, 0.45),
  _chip('D_SMA', 'Diode', 4.00, 2.50, 1.80),
  footprintFor('LED_D5.0mm'),
  _make('LED_D3.0mm', 'LED', [_tht(1, -1.27, 0, d: 1.8, drill: 0.9), _tht(2, 1.27, 0, d: 1.8, drill: 0.9)],
      circles: const [SilkCircle(0, 0, 1.9)]),
  _chip('LED_0603', 'LED', 1.60, 0.90, 0.95),
  _chip('LED_0805', 'LED', 1.90, 1.00, 1.40),
  _chip('LED_1206', 'LED', 2.90, 1.10, 1.75),
  // transistors and regulators
  footprintFor('TO-92'),
  footprintFor('TO-220'),
  _sot('SOT-23', [_smd(1, -0.95, 1.0, 0.6, 0.9), _smd(2, 0.95, 1.0, 0.6, 0.9), _smd(3, 0, -1.0, 0.6, 0.9)], 3.0, 0.7),
  _dualSmd('SOT-23-6', 6, 0.95, 2.6, 1.1, 0.6, category: 'Transistor'),
  _sot('SOT-223', [
    _smd(1, -2.3, 3.15, 1.2, 2.0),
    _smd(2, 0, 3.15, 1.2, 2.0),
    _smd(3, 2.3, 3.15, 1.2, 2.0),
    _smd(4, 0, -3.15, 3.5, 2.0),
  ], 6.5, 3.4),
  _sot('TO-252 (DPAK)', [_smd(1, -2.28, 4.2, 1.2, 2.2), _smd(2, 0, -2.1, 5.8, 6.4), _smd(3, 2.28, 4.2, 1.2, 2.2)], 6.6, 2.0),
  // ICs
  for (final n in const [6, 8, 14, 16, 18, 20]) _dip(n),
  _dip(28),
  _dip(28, row: 15.24),
  _dip(40, row: 15.24),
  _dualSmd('SOIC-8', 8, 1.27, 4.95, 1.95, 0.6),
  _dualSmd('SOIC-14', 14, 1.27, 4.95, 1.95, 0.6),
  _dualSmd('SOIC-16', 16, 1.27, 4.95, 1.95, 0.6),
  _dualSmd('SOIC-20W', 20, 1.27, 9.30, 2.0, 0.6),
  _dualSmd('TSSOP-14', 14, 0.65, 5.72, 1.48, 0.40),
  _dualSmd('TSSOP-16', 16, 0.65, 5.72, 1.48, 0.40),
  _dualSmd('TSSOP-20', 20, 0.65, 5.72, 1.48, 0.40),
  _dualSmd('MSOP-8', 8, 0.65, 4.30, 1.30, 0.40),
  _quad('TQFP-32_7x7mm_P0.8mm', 32, 0.8, 8.40, 1.50, 0.55, 7.0),
  _quad('LQFP-44_10x10mm_P0.8mm', 44, 0.8, 11.35, 1.50, 0.55, 10.0),
  _quad('LQFP-48_7x7mm_P0.5mm', 48, 0.5, 8.35, 1.45, 0.30, 7.0),
  _quad('LQFP-64_10x10mm_P0.5mm', 64, 0.5, 11.35, 1.45, 0.30, 10.0),
  _quad('QFN-16_3x3mm_P0.5mm', 16, 0.5, 2.90, 0.80, 0.28, 3.0, thermal: 1.6),
  _quad('QFN-32_5x5mm_P0.5mm', 32, 0.5, 4.90, 0.80, 0.28, 5.0, thermal: 3.3),
  // connectors
  for (var n = 2; n <= 20; n++) footprintFor('PinHeader_1x$n', padCount: n),
  for (final n in const [2, 3, 4, 5, 7, 10, 20]) _header2(n),
  for (var n = 2; n <= 6; n++) _row('JST_XH_1x$n', 'Connector', n, 2.5, 1.7, 0.95, (n - 1) * 2.5 + 4.9, 5.75),
  for (var n = 2; n <= 4; n++) _row('ScrewTerminal_1x${n}_P5.08mm', 'Connector', n, 5.08, 2.6, 1.3, n * 5.08, 8.0),
  // switches and crystals
  _make('SW_Tactile_6x6mm', 'Switch', [
    _tht(1, -3.25, -2.25, d: 2.0, drill: 1.1),
    _tht(2, 3.25, -2.25, d: 2.0, drill: 1.1),
    _tht(3, -3.25, 2.25, d: 2.0, drill: 1.1),
    _tht(4, 3.25, 2.25, d: 2.0, drill: 1.1),
  ], bodyW: 6.0, bodyH: 6.0, lines: _rect(6.0, 6.0), circles: const [SilkCircle(0, 0, 1.75)]),
  _row('Crystal_HC-49S', 'Crystal', 2, 4.88, 1.5, 0.8, 11.0, 4.7),
]);

/// Optional resolver registered by [KicadLibraryEngine] for official KiCad footprints.
Footprint? Function(String name)? externalFootprintLookup;

/// The library footprint called [name], or null.
Footprint? footprintByName(String name) {
  for (final f in kFootprintLibrary) {
    if (f.name == name) return f;
  }
  return externalFootprintLookup?.call(name);
}
