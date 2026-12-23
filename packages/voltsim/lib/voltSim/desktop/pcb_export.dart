import 'dart:math' as math;

import '../circuit_model.dart';

/// Turns a VoltSim circuit into files other tools understand, so it can be
/// laid out as a PCB:
///
///   * KiCad netlist (.net)  - File > Import > Netlist in KiCad's PCB editor.
///   * JLCPCB-style BOM (.csv) - Comment, Designator, Footprint, LCSC Part #.
///   * SPICE netlist (.cir)  - ngspice / LTspice / KiCad's simulator.
///
/// A VoltSim circuit has no board layout, so Gerber files cannot come from
/// here: KiCad (or another PCB tool) makes them after you place the parts and
/// route the tracks.
///
/// Pure Dart, no Flutter or file access, so it can be unit-tested.
class PcbPart {
  PcbPart({
    required this.ref,
    required this.component,
    required this.value,
    required this.kicadFootprint,
    required this.jlcFootprint,
    required this.symbol,
    required this.pads,
  });

  /// Designator, e.g. "R1".
  final String ref;
  final PlacedComponent component;

  /// Printed value, e.g. "4.7k" (or the part name when it has none).
  final String value;

  /// KiCad "Library:Footprint" name.
  final String kicadFootprint;

  /// Package name for the JLCPCB BOM, e.g. "0805".
  final String jlcFootprint;

  /// Name used for the netlist's library part.
  final String symbol;

  /// Pad number (as text) of each VoltSim pin, by pin index.
  final List<String> pads;
}

class PcbNet {
  PcbNet(this.name, this.nodes);
  final String name;

  /// (designator, pad) pairs on this net.
  final List<MapEntry<String, String>> nodes;
  bool get isGround => name == 'GND';
}

class PcbDesign {
  PcbDesign(this.parts, this.nets, this.skipped);
  final List<PcbPart> parts;
  final List<PcbNet> nets;

  /// Names of parts that have no usable electrical meaning for a PCB.
  final List<String> skipped;
}

class PcbExport {
  PcbExport._();

  // ------------------------------------------------------------------
  // building the design
  // ------------------------------------------------------------------

  static const _prefix = <String, String>{
    'resistor': 'R',
    'variableResistor': 'RV',
    'potentiometer': 'RV',
    'ntc': 'RT',
    'ptc': 'RT',
    'ldr': 'R',
    'varistor': 'RV',
    'capacitor': 'C',
    'inductor': 'L',
    'coupledInductors': 'L',
    'transformer': 'T',
    'diode': 'D',
    'led': 'D',
    'zener': 'D',
    'schottky': 'D',
    'photodiode': 'D',
    'tvs': 'D',
    'bjt': 'Q',
    'mosfet': 'Q',
    'jfet': 'Q',
    'igbt': 'Q',
    'voltageSource': 'J',
    'currentSource': 'J',
    'sinusoidalVoltageSource': 'J',
    'pwmVoltageSource': 'J',
    'battery': 'BT',
    'spstSwitch': 'SW',
    'spdtSwitch': 'SW',
    'dpdtSwitch': 'SW',
    'fuse': 'F',
    'relay': 'K',
    'crystal': 'Y',
  };

  static const _diodeLike = <String>{
    'diode',
    'led',
    'zener',
    'schottky',
    'photodiode',
    'tvs',
  };

  /// Collects parts and nets from a board. Ground symbols, junctions and
  /// text labels are not parts; every ground symbol is the net "GND".
  static PcbDesign build(CircuitBoard board) {
    final comps = board.components.values.toList()
      ..sort((a, b) {
        final c = a.gridPosition.dx.compareTo(b.gridPosition.dx);
        return c != 0 ? c : a.gridPosition.dy.compareTo(b.gridPosition.dy);
      });

    // ---- nets (union-find over wires) --------------------------------
    final parent = <PinRef, PinRef>{};
    PinRef find(PinRef x) {
      var r = x;
      while (parent[r] != r) {
        r = parent[r]!;
      }
      var c = x;
      while (parent[c] != r) {
        final n = parent[c]!;
        parent[c] = r;
        c = n;
      }
      return r;
    }

    for (final c in comps) {
      for (var i = 0; i < c.def.pins.length; i++) {
        final ref = PinRef(c.id, i);
        parent[ref] = ref;
      }
    }
    for (final w in board.wires.values) {
      if (!parent.containsKey(w.fromRef) || !parent.containsKey(w.toRef)) {
        continue;
      }
      final a = find(w.fromRef), b = find(w.toRef);
      if (a != b) parent[a] = b;
    }
    final groundRoots = <PinRef>{
      for (final c in comps)
        if (c.def.isGround) find(PinRef(c.id, 0)),
    };

    // ---- parts --------------------------------------------------------
    final used = <String>{};
    final counters = <String, int>{};
    final parts = <PcbPart>[];
    final skipped = <String>[];
    final byId = <String, PcbPart>{};

    String uniqueRef(PlacedComponent c, String prefix) {
      final label = c.label.trim();
      if (RegExp(r'^[A-Za-z]{1,3}[0-9]{1,4}$').hasMatch(label) &&
          !used.contains(label.toUpperCase())) {
        used.add(label.toUpperCase());
        return label.toUpperCase();
      }
      var n = (counters[prefix] ?? 0) + 1;
      while (used.contains('$prefix$n')) {
        n++;
      }
      counters[prefix] = n;
      used.add('$prefix$n');
      return '$prefix$n';
    }

    for (final c in comps) {
      final d = c.def;
      if (d.isGround || d.isJunction || d.isLabel) continue;
      final type = d.engineType ?? '';
      final prefix = _prefix[type] ?? 'U';
      final pinCount = d.pins.length;
      final ref = uniqueRef(c, prefix);
      final fp = _footprints(type, pinCount);
      byId[c.id] = PcbPart(
        ref: ref,
        component: c,
        value: _valueText(c),
        kicadFootprint: fp.kicad,
        jlcFootprint: fp.jlc,
        symbol: _symbolName(type, d.type),
        pads: _pads(type, pinCount),
      );
      parts.add(byId[c.id]!);
    }

    // ---- group pins into nets ------------------------------------------
    final groups = <PinRef, List<MapEntry<String, String>>>{};
    for (final p in parts) {
      final c = p.component;
      for (var i = 0; i < c.def.pins.length; i++) {
        final root = find(PinRef(c.id, i));
        groups.putIfAbsent(root, () => []).add(MapEntry(p.ref, p.pads[i]));
      }
    }
    final nets = <PcbNet>[];
    for (final e in groups.entries) {
      final isGnd = groundRoots.contains(e.key);
      // A net with a single pin goes nowhere (unless it is ground).
      if (e.value.length < 2 && !isGnd) continue;
      final nodes = e.value;
      final name = isGnd ? 'GND' : 'Net-(${nodes.first.key}-Pad${nodes.first.value})';
      nets.add(PcbNet(name, nodes));
    }
    nets.sort((a, b) {
      if (a.isGround != b.isGround) return a.isGround ? -1 : 1;
      return a.name.compareTo(b.name);
    });

    return PcbDesign(parts, nets, skipped);
  }

  // ------------------------------------------------------------------
  // part knowledge
  // ------------------------------------------------------------------

  static ({String kicad, String jlc}) _footprints(String type, int pins) {
    switch (type) {
      case 'resistor':
      case 'ldr':
        return (
          kicad: 'Resistor_THT:R_Axial_DIN0207_L6.3mm_D2.5mm_P10.16mm_Horizontal',
          jlc: '0805',
        );
      case 'capacitor':
        return (kicad: 'Capacitor_THT:C_Disc_D5.0mm_W2.5mm_P5.00mm', jlc: '0805');
      case 'inductor':
        return (
          kicad: 'Inductor_THT:L_Axial_L5.3mm_D2.2mm_P7.62mm_Horizontal',
          jlc: '0805',
        );
      case 'led':
        return (kicad: 'LED_THT:LED_D5.0mm', jlc: 'LED0805');
      case 'diode':
      case 'zener':
      case 'schottky':
      case 'tvs':
      case 'photodiode':
        return (
          kicad: 'Diode_THT:D_DO-35_SOD27_P7.62mm_Horizontal',
          jlc: 'SOD-123',
        );
      case 'bjt':
        return (kicad: 'Package_TO_SOT_THT:TO-92_Inline', jlc: 'SOT-23');
      case 'mosfet':
      case 'igbt':
        return (kicad: 'Package_TO_SOT_THT:TO-220-3_Vertical', jlc: 'SOT-23');
      case 'jfet':
        return (kicad: 'Package_TO_SOT_THT:TO-92_Inline', jlc: 'SOT-23');
    }
    final n = pins.clamp(1, 40);
    final nn = n.toString().padLeft(2, '0');
    return (
      kicad: 'Connector_PinHeader_2.54mm:PinHeader_1x${nn}_P2.54mm_Vertical',
      jlc: 'PinHeader-1x$n',
    );
  }

  /// KiCad pad numbers by VoltSim pin index. Diodes and LEDs have the
  /// cathode on pad 1 in KiCad (VoltSim pin 0 is the anode), and a TO-92
  /// transistor is E-B-C on pads 1-2-3 (VoltSim pins are C, B, E).
  static List<String> _pads(String type, int pins) {
    if (_diodeLike.contains(type) && pins == 2) return const ['2', '1'];
    if ((type == 'bjt' || type == 'jfet') && pins == 3) {
      return const ['3', '2', '1'];
    }
    return [for (var i = 0; i < pins; i++) '${i + 1}'];
  }

  static String _symbolName(String type, String typeName) {
    final s = typeName.replaceAll(RegExp(r'[^A-Za-z0-9_+-]+'), '_');
    return s.isEmpty ? 'Part' : s;
  }

  static const _valueKey = <String, String>{
    'resistor': 'ohms',
    'capacitor': 'farads',
    'inductor': 'henries',
    'potentiometer': 'ohms',
    'voltageSource': 'volts',
    'currentSource': 'amps',
    'zener': 'breakdownVoltage',
  };

  static const _valueUnit = <String, String>{
    'resistor': '',
    'capacitor': 'F',
    'inductor': 'H',
    'potentiometer': '',
    'voltageSource': 'V',
    'currentSource': 'A',
    'zener': 'V',
  };

  static String _valueText(PlacedComponent c) {
    final type = c.def.engineType ?? '';
    final key = _valueKey[type];
    if (key != null) {
      final v = c.params[key];
      if (v is num && v.isFinite) {
        return '${formatSi(v.toDouble())}${_valueUnit[type] ?? ''}';
      }
    }
    if (type == 'bjt') {
      return (c.params['isPnp'] == true) ? 'PNP' : 'NPN';
    }
    return c.def.type;
  }

  /// 4700 -> "4.7k", 1e-7 -> "100n", 0.01 -> "10m".
  static String formatSi(double v) {
    if (v == 0) return '0';
    const names = ['p', 'n', 'u', 'm', '', 'k', 'M', 'G'];
    final a = v.abs();
    var idx = ((math.log(a) / math.ln10) / 3).floor() + 4;
    idx = idx.clamp(0, names.length - 1);
    final scaled = v / math.pow(1000, idx - 4);
    var text = scaled.toStringAsFixed(3);
    if (text.contains('.')) {
      text = text.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
    }
    return '$text${names[idx]}';
  }

  // ------------------------------------------------------------------
  // KiCad netlist
  // ------------------------------------------------------------------

  static String _q(String s) =>
      '"${s.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"';

  static String _tstamp(String s) {
    var h = 0x811c9dc5;
    for (final u in s.codeUnits) {
      h = ((h ^ u) * 0x01000193) & 0xffffffff;
    }
    return h.toRadixString(16).padLeft(8, '0');
  }

  static String kicadNetlist(PcbDesign d, {required String source}) {
    final b = StringBuffer();
    b.writeln('(export (version "E")');
    b.writeln('  (design');
    b.writeln('    (source ${_q(source)})');
    b.writeln('    (date ${_q(DateTime.now().toIso8601String())})');
    b.writeln('    (tool "VoltSim Desktop"))');
    b.writeln('  (components');
    for (final p in d.parts) {
      b.writeln('    (comp (ref ${_q(p.ref)})');
      b.writeln('      (value ${_q(p.value)})');
      b.writeln('      (footprint ${_q(p.kicadFootprint)})');
      b.writeln(
        '      (libsource (lib "VoltSim") (part ${_q(p.symbol)}) (description ${_q(p.component.def.type)}))',
      );
      b.writeln('      (sheetpath (names "/") (tstamps "/"))');
      b.writeln('      (tstamps ${_q(_tstamp(p.ref + p.component.id))}))');
    }
    b.writeln('  )');
    b.writeln('  (nets');
    var code = 1;
    for (final n in d.nets) {
      b.writeln('    (net (code "$code") (name ${_q(n.name)})');
      for (var i = 0; i < n.nodes.length; i++) {
        final e = n.nodes[i];
        final end = i == n.nodes.length - 1 ? '))' : ')';
        b.writeln('      (node (ref ${_q(e.key)}) (pin ${_q(e.value)})$end');
      }
      code++;
    }
    b.writeln('  ))');
    return b.toString();
  }

  // ------------------------------------------------------------------
  // BOM (JLCPCB column names)
  // ------------------------------------------------------------------

  static String _csv(String s) =>
      (s.contains(',') || s.contains('"') || s.contains('\n'))
      ? '"${s.replaceAll('"', '""')}"'
      : s;

  static String jlcpcbBom(PcbDesign d) {
    final groups = <String, List<PcbPart>>{};
    for (final p in d.parts) {
      groups.putIfAbsent('${p.value}|${p.jlcFootprint}|${p.component.def.type}', () => []).add(p);
    }
    final b = StringBuffer('Comment,Designator,Footprint,LCSC Part #\n');
    for (final g in groups.values) {
      final first = g.first;
      final comment = first.value == first.component.def.type
          ? first.value
          : '${first.value} ${first.component.def.type}';
      b.writeln(
        [
          _csv(comment),
          _csv(g.map((p) => p.ref).join(',')),
          _csv(first.jlcFootprint),
          '',
        ].join(','),
      );
    }
    return b.toString();
  }

  // ------------------------------------------------------------------
  // SPICE
  // ------------------------------------------------------------------

  static String spice(CircuitBoard board, PcbDesign d, {required String title}) {
    // Node numbers: ground = 0, the rest N1, N2, ...
    final nodeOf = <String, String>{};
    var next = 1;
    for (final n in d.nets) {
      final id = n.isGround ? '0' : 'N${next++}';
      for (final e in n.nodes) {
        nodeOf['${e.key}/${e.value}'] = id;
      }
    }
    final b = StringBuffer();
    b.writeln('* $title');
    b.writeln('* Made by VoltSim Desktop. Parts without a SPICE model are listed as comments.');
    var needDiode = false, needLed = false, needNpn = false, needPnp = false;
    final zeners = <String, double>{};
    double numOf(PlacedComponent c, String k, double fallback) {
      final v = c.params[k];
      return v is num && v.isFinite ? v.toDouble() : fallback;
    }

    String si(double v) => formatSi(v).replaceAll('M', 'Meg');

    for (final p in d.parts) {
      final c = p.component;
      final type = c.def.engineType ?? '';
      final pins = c.def.pins.length;
      String n(int pin) {
        final key = '${p.ref}/${p.pads[pin]}';
        return nodeOf[key] ?? 'NC_${p.ref}_$pin';
      }

      switch (type) {
        case 'resistor':
          b.writeln('${_spiceRef(p, 'R')} ${n(0)} ${n(1)} ${si(numOf(c, 'ohms', 1000))}');
        case 'capacitor':
          b.writeln('${_spiceRef(p, 'C')} ${n(0)} ${n(1)} ${si(numOf(c, 'farads', 1e-6))}');
        case 'inductor':
          b.writeln('${_spiceRef(p, 'L')} ${n(0)} ${n(1)} ${si(numOf(c, 'henries', 1e-3))}');
        case 'voltageSource':
          b.writeln('${_spiceRef(p, 'V')} ${n(0)} ${n(1)} DC ${numOf(c, 'volts', 5)}');
        case 'currentSource':
          b.writeln('${_spiceRef(p, 'I')} ${n(0)} ${n(1)} DC ${numOf(c, 'amps', 0.01)}');
        case 'sinusoidalVoltageSource':
          b.writeln(
            '${_spiceRef(p, 'V')} ${n(0)} ${n(1)} '
            'SIN(${numOf(c, 'offset', 0)} ${numOf(c, 'amplitude', 1)} ${numOf(c, 'frequencyHz', 1000)})',
          );
        case 'pwmVoltageSource':
          {
            final f = numOf(c, 'frequencyHz', 1000);
            final t = f > 0 ? 1 / f : 1e-3;
            final duty = (numOf(c, 'dutyPercent', 50) / 100).clamp(0.0, 1.0);
            final edge = t / 1000;
            b.writeln(
              '${_spiceRef(p, 'V')} ${n(0)} ${n(1)} '
              'PULSE(0 ${numOf(c, 'amplitude', 5)} 0 $edge $edge ${t * duty} $t)',
            );
          }
        case 'diode':
        case 'schottky':
          needDiode = true;
          b.writeln('${_spiceRef(p, 'D')} ${n(0)} ${n(1)} DGEN');
        case 'led':
          needLed = true;
          b.writeln('${_spiceRef(p, 'D')} ${n(0)} ${n(1)} DLED');
        case 'zener':
          {
            final bv = numOf(c, 'breakdownVoltage', 5.1);
            final name = 'DZ${formatSi(bv).replaceAll('.', 'p')}';
            zeners[name] = bv;
            b.writeln('${_spiceRef(p, 'D')} ${n(0)} ${n(1)} $name');
          }
        case 'bjt':
          if (pins == 3) {
            final pnp = c.params['isPnp'] == true;
            if (pnp) {
              needPnp = true;
            } else {
              needNpn = true;
            }
            b.writeln(
              '${_spiceRef(p, 'Q')} ${n(0)} ${n(1)} ${n(2)} ${pnp ? 'QPNP' : 'QNPN'}',
            );
          }
        default:
          b.writeln('* no SPICE model: ${p.ref} (${c.def.type})');
      }
    }
    b.writeln();
    if (needDiode) b.writeln('.model DGEN D(IS=1e-14 N=1.0 RS=0.5)');
    if (needLed) b.writeln('.model DLED D(IS=1e-18 N=1.8 RS=5)');
    for (final e in zeners.entries) {
      b.writeln('.model ${e.key} D(IS=1e-14 BV=${e.value} IBV=1m)');
    }
    if (needNpn) b.writeln('.model QNPN NPN(BF=100 IS=1e-14)');
    if (needPnp) b.writeln('.model QPNP PNP(BF=100 IS=1e-14)');
    b.writeln();
    b.writeln('* Pick an analysis, for example:');
    b.writeln('* .tran 1u 10m');
    b.writeln('.end');
    return b.toString();
  }

  /// SPICE needs the first letter to match the element type.
  static String _spiceRef(PcbPart p, String letter) {
    final r = p.ref;
    return r.toUpperCase().startsWith(letter) ? r : '$letter$r';
  }
}
