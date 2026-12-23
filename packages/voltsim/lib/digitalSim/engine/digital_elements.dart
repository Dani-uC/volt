import 'digital_circuit.dart';
import 'digital_parts_info.dart';
import '../../mcu/cpu_element.dart';
import '../../mcu/mcu_element.dart';
import '../../mcu/mcu_serial.dart';
import 'logic.dart';

int _asInt(Object? v, [int fallback = 0]) =>
    v is num && v.isFinite ? v.round() : fallback;

/// A part whose first [nIn] pins are inputs and the rest are outputs.
abstract class PinnedElement extends DigitalElement {
  PinnedElement(super.label, super.pins, super.params, this.nIn);

  final int nIn;

  @override
  List<int> get inputPins => [for (var i = 0; i < nIn; i++) i];

  @override
  List<int> get outputPins => [for (var i = nIn; i < pins.length; i++) i];
}

/// Parts the user can set by hand while the simulation runs.
abstract interface class InputElement {
  int get value;
  void setValue(int v);
}

// ======================================================================
// SOURCES AND SINKS
// ======================================================================

class ToggleElement extends PinnedElement implements InputElement {
  ToggleElement(String label, List<int> pins, Map<String, dynamic> params)
    : _value = _asInt(params['value']) & 1,
      super(label, pins, params, 0);

  int _value;

  @override
  int get value => _value;

  @override
  void start() => drive(0, logicOf(_value == 1), delay: 0);

  @override
  void evaluate() {}

  @override
  void setValue(int v) {
    _value = v & 1;
    drive(0, logicOf(_value == 1), delay: 0);
  }
}

/// Four output bits set from one number 0-15 (bit 0 = D0).
class Input4Element extends PinnedElement implements InputElement {
  Input4Element(String label, List<int> pins, Map<String, dynamic> params)
    : _value = _asInt(params['value']) & 0xF,
      super(label, pins, params, 0);

  int _value;

  @override
  int get value => _value;

  @override
  void start() => driveBus([0, 1, 2, 3], _value, delay: 0);

  @override
  void evaluate() {}

  @override
  void setValue(int v) {
    _value = v & 0xF;
    driveBus([0, 1, 2, 3], _value, delay: 0);
  }
}

class ConstantElement extends PinnedElement {
  ConstantElement(
    String label,
    List<int> pins,
    Map<String, dynamic> params,
    this.level, {
    this.weak = false,
  }) : super(label, pins, params, 0);

  final Logic level;
  final bool weak;

  @override
  DriveStrength get strength =>
      weak ? DriveStrength.weak : DriveStrength.strong;

  @override
  void start() => drive(0, level, delay: 0);

  @override
  void evaluate() {}
}

/// Square-wave source. Starts low and first rises after the low phase.
class ClockElement extends PinnedElement {
  ClockElement(String label, List<int> pins, Map<String, dynamic> params)
    : super(label, pins, params, 0) {
    _configure(
      (params['frequencyHz'] as num?)?.toDouble() ?? 1.0,
      (params['dutyPercent'] as num?)?.toDouble() ?? 50.0,
    );
  }

  int _highNs = 1, _lowNs = 1;
  bool _level = false;
  int _generation = 0;

  void _configure(double frequencyHz, double dutyPercent) {
    final f = frequencyHz.isFinite && frequencyHz > 0 ? frequencyHz : 1.0;
    final d = dutyPercent.isFinite
        ? dutyPercent.clamp(1.0, 99.0).toDouble()
        : 50.0;
    final period = (1e9 / f).round().clamp(2, 1 << 52);
    _highNs = (period * d / 100).round().clamp(1, period - 1);
    _lowNs = period - _highNs;
  }

  /// Change frequency while running; takes effect from the next edge.
  void setFrequency(double hz) {
    _configure(hz, (params['dutyPercent'] as num?)?.toDouble() ?? 50.0);
  }

  @override
  void start() {
    _level = false;
    final gen = ++_generation;
    drive(0, Logic.zero, delay: 0);
    _scheduleToggle(gen);
  }

  void _scheduleToggle(int gen) {
    circuit.scheduleCall(_level ? _highNs : _lowNs, () {
      if (gen != _generation) return;
      _level = !_level;
      drive(0, logicOf(_level), delay: 0);
      _scheduleToggle(gen);
    });
  }

  @override
  void evaluate() {}
}

/// LEDs and displays: they only read their nets, the UI draws them.
class SinkElement extends PinnedElement {
  SinkElement(String label, List<int> pins, Map<String, dynamic> params)
    : super(label, pins, params, pins.length);

  @override
  void evaluate() {}
}

// ======================================================================
// GATES
// ======================================================================

enum GateKind { and, or, nand, nor, xor, xnor }

class GateElement extends PinnedElement {
  GateElement(
    String label,
    List<int> pins,
    Map<String, dynamic> params,
    this.kind,
  ) : super(label, pins, params, pins.length - 1);

  final GateKind kind;

  @override
  void evaluate() {
    final ins = [for (var i = 0; i < nIn; i++) read(i)];
    final Logic r = switch (kind) {
      GateKind.and => logicAnd(ins),
      GateKind.or => logicOr(ins),
      GateKind.nand => logicNot(logicAnd(ins)),
      GateKind.nor => logicNot(logicOr(ins)),
      GateKind.xor => logicXor(ins),
      GateKind.xnor => logicNot(logicXor(ins)),
    };
    drive(nIn, r);
  }
}

class NotElement extends PinnedElement {
  NotElement(String label, List<int> pins, Map<String, dynamic> params)
    : super(label, pins, params, 1);

  @override
  void evaluate() => drive(1, logicNot(read(0)));
}

class BufferElement extends PinnedElement {
  BufferElement(String label, List<int> pins, Map<String, dynamic> params)
    : super(label, pins, params, 1);

  @override
  void evaluate() => drive(1, readIn(0));
}

class TristateElement extends PinnedElement {
  TristateElement(String label, List<int> pins, Map<String, dynamic> params)
    : super(label, pins, params, 2);

  @override
  void evaluate() {
    switch (readIn(1)) {
      case Logic.one:
        drive(2, readIn(0));
      case Logic.zero:
        drive(2, Logic.z);
      default:
        drive(2, Logic.x);
    }
  }
}

// ======================================================================
// COMBINATIONAL BLOCKS
// ======================================================================

class Mux2Element extends PinnedElement {
  Mux2Element(String label, List<int> pins, Map<String, dynamic> params)
    : super(label, pins, params, 3);

  @override
  void evaluate() {
    final d0 = readIn(0), d1 = readIn(1), s = readIn(2);
    Logic y;
    if (s == Logic.zero) {
      y = d0;
    } else if (s == Logic.one) {
      y = d1;
    } else {
      y = (d0 == d1 && d0.isKnown) ? d0 : Logic.x;
    }
    drive(3, y);
  }
}

class Mux4Element extends PinnedElement {
  Mux4Element(String label, List<int> pins, Map<String, dynamic> params)
    : super(label, pins, params, 6);

  @override
  void evaluate() {
    final sel = readBus([4, 5]);
    drive(6, sel < 0 ? Logic.x : readIn(sel));
  }
}

class Demux2Element extends PinnedElement {
  Demux2Element(String label, List<int> pins, Map<String, dynamic> params)
    : super(label, pins, params, 2);

  @override
  void evaluate() {
    final d = readIn(0);
    final s = readIn(1);
    if (!s.isKnown) {
      drive(2, Logic.x);
      drive(3, Logic.x);
      return;
    }
    drive(2, s == Logic.zero ? d : Logic.zero);
    drive(3, s == Logic.one ? d : Logic.zero);
  }
}

class Demux4Element extends PinnedElement {
  Demux4Element(String label, List<int> pins, Map<String, dynamic> params)
    : super(label, pins, params, 3);

  @override
  void evaluate() {
    final d = readIn(0);
    final sel = readBus([1, 2]);
    for (var i = 0; i < 4; i++) {
      drive(3 + i, sel < 0 ? Logic.x : (sel == i ? d : Logic.zero));
    }
  }
}

/// 2-to-4 or 3-to-8 decoder with active-high outputs and an enable that
/// defaults to on when left unconnected.
class DecoderElement extends PinnedElement {
  DecoderElement(
    String label,
    List<int> pins,
    Map<String, dynamic> params,
    this.addressBits,
  ) : super(label, pins, params, addressBits + 1);

  final int addressBits;

  @override
  void evaluate() {
    final outputs = 1 << addressBits;
    final en = readOr(addressBits, Logic.one);
    final sel = readBus([for (var i = 0; i < addressBits; i++) i]);
    for (var i = 0; i < outputs; i++) {
      final pin = nIn + i;
      if (en == Logic.zero) {
        drive(pin, Logic.zero);
      } else if (en != Logic.one || sel < 0) {
        drive(pin, Logic.x);
      } else {
        drive(pin, logicOf(sel == i));
      }
    }
  }
}

/// Highest-numbered active input wins. Outputs A0, A1 and V (valid).
class PriorityEncoderElement extends PinnedElement {
  PriorityEncoderElement(
    String label,
    List<int> pins,
    Map<String, dynamic> params,
  ) : super(label, pins, params, 4);

  @override
  void evaluate() {
    var found = -1;
    var unknown = false;
    for (var i = 3; i >= 0; i--) {
      final v = readIn(i);
      if (v == Logic.one) {
        found = i;
        break;
      }
      if (v != Logic.zero) {
        unknown = true;
        break;
      }
    }
    if (unknown) {
      drive(4, Logic.x);
      drive(5, Logic.x);
      drive(6, Logic.x);
    } else if (found < 0) {
      drive(4, Logic.zero);
      drive(5, Logic.zero);
      drive(6, Logic.zero);
    } else {
      drive(4, logicOf((found & 1) == 1));
      drive(5, logicOf((found & 2) == 2));
      drive(6, Logic.one);
    }
  }
}

class HalfAdderElement extends PinnedElement {
  HalfAdderElement(String label, List<int> pins, Map<String, dynamic> params)
    : super(label, pins, params, 2);

  @override
  void evaluate() {
    final a = read(0), b = read(1);
    drive(2, logicXor([a, b]));
    drive(3, logicAnd([a, b]));
  }
}

class FullAdderElement extends PinnedElement {
  FullAdderElement(String label, List<int> pins, Map<String, dynamic> params)
    : super(label, pins, params, 3);

  @override
  void evaluate() {
    final a = read(0), b = read(1), c = read(2);
    drive(3, logicXor([a, b, c]));
    drive(
      4,
      logicOr([
        logicAnd([a, b]),
        logicAnd([
          c,
          logicXor([a, b]),
        ]),
      ]),
    );
  }
}

class Adder4Element extends PinnedElement {
  Adder4Element(String label, List<int> pins, Map<String, dynamic> params)
    : super(label, pins, params, 9);

  @override
  void evaluate() {
    final a = readBus([0, 1, 2, 3]);
    final b = readBus([4, 5, 6, 7]);
    final cin = readIn(8);
    if (a < 0 || b < 0 || !cin.isKnown) {
      driveBusUnknown([9, 10, 11, 12, 13]);
      return;
    }
    final sum = a + b + (cin == Logic.one ? 1 : 0);
    driveBus([9, 10, 11, 12], sum & 0xF);
    drive(13, logicOf(sum > 15));
  }
}

class Comparator4Element extends PinnedElement {
  Comparator4Element(String label, List<int> pins, Map<String, dynamic> params)
    : super(label, pins, params, 8);

  @override
  void evaluate() {
    final a = readBus([0, 1, 2, 3]);
    final b = readBus([4, 5, 6, 7]);
    if (a < 0 || b < 0) {
      driveBusUnknown([8, 9, 10]);
      return;
    }
    drive(8, logicOf(a < b));
    drive(9, logicOf(a == b));
    drive(10, logicOf(a > b));
  }
}

/// Segment patterns a..g for 0-F.
const List<String> kSevenSegPatterns = [
  '1111110', '0110000', '1101101', '1111001', '0110011', '1011011',
  '1011111', '1110000', '1111111', '1111011', '1110111', '0011111',
  '1001110', '0111101', '1001111', '1000111', //
];

class Bcd7SegElement extends PinnedElement {
  Bcd7SegElement(String label, List<int> pins, Map<String, dynamic> params)
    : super(label, pins, params, 4);

  @override
  void evaluate() {
    final v = readBus([0, 1, 2, 3]);
    if (v < 0) {
      driveBusUnknown([4, 5, 6, 7, 8, 9, 10]);
      return;
    }
    final pattern = kSevenSegPatterns[v];
    for (var i = 0; i < 7; i++) {
      drive(4 + i, logicOf(pattern[i] == '1'));
    }
  }
}

// ======================================================================
// SEQUENTIAL PARTS
// ======================================================================

/// Rising-edge detection. The previous clock starts unknown so power-up
/// never counts as an edge.
mixin ClockEdge on DigitalElement {
  Logic _previousClock = Logic.x;

  bool risingEdge(int clockPin) {
    final now = readIn(clockPin);
    final edge = _previousClock == Logic.zero && now == Logic.one;
    _previousClock = now;
    return edge;
  }
}

class SrLatchElement extends PinnedElement {
  SrLatchElement(String label, List<int> pins, Map<String, dynamic> params)
    : super(label, pins, params, 2);

  Logic _q = Logic.zero;

  // Drive the initial state without reading inputs: at t = 0 the input nets
  // have not resolved yet, and reading them would poison the stored state.
  @override
  void start() {
    drive(2, _q);
    drive(3, logicNot(_q));
  }

  @override
  void evaluate() {
    final s = readOr(0, Logic.zero);
    final r = readOr(1, Logic.zero);
    if (s == Logic.one && r == Logic.one) {
      // Forbidden input: both outputs pulled low, state becomes unknown.
      _q = Logic.x;
      drive(2, Logic.zero);
      drive(3, Logic.zero);
      return;
    }
    if (s == Logic.one && r == Logic.zero) {
      _q = Logic.one;
    } else if (s == Logic.zero && r == Logic.one) {
      _q = Logic.zero;
    } else if (!s.isKnown || !r.isKnown) {
      _q = Logic.x;
    }
    drive(2, _q);
    drive(3, logicNot(_q));
  }
}

class DLatchElement extends PinnedElement {
  DLatchElement(String label, List<int> pins, Map<String, dynamic> params)
    : super(label, pins, params, 2);

  Logic _q = Logic.zero;

  @override
  void start() {
    drive(2, _q);
    drive(3, logicNot(_q));
  }

  @override
  void evaluate() {
    final en = readIn(1);
    final d = readIn(0);
    if (en == Logic.one) {
      _q = d;
    } else if (en != Logic.zero && d != _q) {
      _q = Logic.x;
    }
    drive(2, _q);
    drive(3, logicNot(_q));
  }
}

class DffElement extends PinnedElement with ClockEdge {
  DffElement(String label, List<int> pins, Map<String, dynamic> params)
    : super(label, pins, params, 4);

  Logic _q = Logic.zero;

  @override
  void evaluate() {
    final pre = readOr(2, Logic.zero);
    final clr = readOr(3, Logic.zero);
    final edge = risingEdge(1);
    if (clr == Logic.one) {
      _q = Logic.zero;
    } else if (pre == Logic.one) {
      _q = Logic.one;
    } else if (!clr.isKnown || !pre.isKnown) {
      _q = Logic.x;
    } else if (edge) {
      _q = readIn(0);
    }
    drive(4, _q);
    drive(5, logicNot(_q));
  }
}

class JkffElement extends PinnedElement with ClockEdge {
  JkffElement(String label, List<int> pins, Map<String, dynamic> params)
    : super(label, pins, params, 5);

  Logic _q = Logic.zero;

  @override
  void evaluate() {
    final pre = readOr(3, Logic.zero);
    final clr = readOr(4, Logic.zero);
    final edge = risingEdge(2);
    if (clr == Logic.one) {
      _q = Logic.zero;
    } else if (pre == Logic.one) {
      _q = Logic.one;
    } else if (!clr.isKnown || !pre.isKnown) {
      _q = Logic.x;
    } else if (edge) {
      final j = readIn(0), k = readIn(1);
      if (!j.isKnown || !k.isKnown) {
        _q = Logic.x;
      } else if (j == Logic.one && k == Logic.one) {
        _q = logicNot(_q);
      } else if (j == Logic.one) {
        _q = Logic.one;
      } else if (k == Logic.one) {
        _q = Logic.zero;
      }
    }
    drive(5, _q);
    drive(6, logicNot(_q));
  }
}

class TffElement extends PinnedElement with ClockEdge {
  TffElement(String label, List<int> pins, Map<String, dynamic> params)
    : super(label, pins, params, 3);

  Logic _q = Logic.zero;

  @override
  void evaluate() {
    final clr = readOr(2, Logic.zero);
    final edge = risingEdge(1);
    if (clr == Logic.one) {
      _q = Logic.zero;
    } else if (!clr.isKnown) {
      _q = Logic.x;
    } else if (edge) {
      final t = readIn(0);
      if (!t.isKnown) {
        _q = Logic.x;
      } else if (t == Logic.one) {
        _q = logicNot(_q);
      }
    }
    drive(3, _q);
    drive(4, logicNot(_q));
  }
}

// ======================================================================
// REGISTERS, COUNTERS, MEMORY
// ======================================================================

class Register4Element extends PinnedElement with ClockEdge {
  Register4Element(String label, List<int> pins, Map<String, dynamic> params)
    : super(label, pins, params, 7);

  int _state = 0; // -1 = unknown

  @override
  void evaluate() {
    final clr = readOr(6, Logic.zero);
    final en = readOr(5, Logic.one);
    final edge = risingEdge(4);
    if (clr == Logic.one) {
      _state = 0;
    } else if (!clr.isKnown) {
      _state = -1;
    } else if (edge && en != Logic.zero) {
      _state = en == Logic.one ? readBus([0, 1, 2, 3]) : -1;
    }
    if (_state < 0) {
      driveBusUnknown([7, 8, 9, 10]);
    } else {
      driveBus([7, 8, 9, 10], _state);
    }
  }
}

/// Serial-in, parallel-out. Q0 takes SER; each edge shifts Q0->Q1->Q2->Q3.
class Shift4Element extends PinnedElement with ClockEdge {
  Shift4Element(String label, List<int> pins, Map<String, dynamic> params)
    : super(label, pins, params, 3);

  final List<Logic> _bits = List.filled(4, Logic.zero);

  @override
  void evaluate() {
    final clr = readOr(2, Logic.zero);
    final edge = risingEdge(1);
    if (clr == Logic.one) {
      _bits.fillRange(0, 4, Logic.zero);
    } else if (!clr.isKnown) {
      _bits.fillRange(0, 4, Logic.x);
    } else if (edge) {
      _bits[3] = _bits[2];
      _bits[2] = _bits[1];
      _bits[1] = _bits[0];
      _bits[0] = readIn(0);
    }
    for (var i = 0; i < 4; i++) {
      drive(3 + i, _bits[i]);
    }
  }
}

class Counter4Element extends PinnedElement with ClockEdge {
  Counter4Element(String label, List<int> pins, Map<String, dynamic> params)
    : super(label, pins, params, 3) {
    final m = _asInt(params['modulus'], 16);
    _modulus = m.clamp(2, 16);
  }

  late final int _modulus;
  int _count = 0; // -1 = unknown

  @override
  void evaluate() {
    final clr = readOr(2, Logic.zero);
    final en = readOr(1, Logic.one);
    final edge = risingEdge(0);
    if (clr == Logic.one) {
      _count = 0;
    } else if (!clr.isKnown) {
      _count = -1;
    } else if (edge && en != Logic.zero) {
      if (en != Logic.one || _count < 0) {
        _count = -1;
      } else {
        _count = (_count + 1) % _modulus;
      }
    }
    if (_count < 0) {
      driveBusUnknown([3, 4, 5, 6, 7]);
    } else {
      driveBus([3, 4, 5, 6], _count);
      drive(7, logicOf(_count == _modulus - 1));
    }
  }
}

class Rom16x4Element extends PinnedElement {
  Rom16x4Element(String label, List<int> pins, Map<String, dynamic> params)
    : super(label, pins, params, 4);

  @override
  void evaluate() {
    final a = readBus([0, 1, 2, 3]);
    if (a < 0) {
      driveBusUnknown([4, 5, 6, 7]);
      return;
    }
    driveBus([4, 5, 6, 7], _asInt(params['w$a']) & 0xF);
  }
}

/// 16x4 RAM: synchronous write on the rising clock edge when WE = 1,
/// asynchronous read.
class Ram16x4Element extends PinnedElement with ClockEdge {
  Ram16x4Element(String label, List<int> pins, Map<String, dynamic> params)
    : super(label, pins, params, 10);

  final List<int> _mem = List.filled(16, 0);

  @override
  void evaluate() {
    final edge = risingEdge(9);
    final a = readBus([0, 1, 2, 3]);
    if (edge && readIn(8) == Logic.one && a >= 0) {
      final d = readBus([4, 5, 6, 7]);
      _mem[a] = d < 0 ? 0 : d;
    }
    if (a < 0) {
      driveBusUnknown([10, 11, 12, 13]);
    } else {
      driveBus([10, 11, 12, 13], _mem[a]);
    }
  }
}

// ======================================================================
// FACTORY
// ======================================================================

/// Builds the engine element for [engineType], or null if unknown. [pins]
/// must have one net id per pin of the part (see [kDigitalParts]).
DigitalElement? buildDigitalElement(
  String engineType,
  String label,
  List<int> pins,
  Map<String, dynamic> params,
) {
  final allowed = kPinCountsByEngineType[engineType];
  if (allowed == null || !allowed.contains(pins.length)) return null;

  switch (engineType) {
    case 'dgMcu':
      return McuElement(label, pins, params);
    case 'dgCpu':
      return CpuElement(label, pins, params);
    case 'dgRam256x8':
      return Ram256x8Element(label, pins, params);
    case 'dgToggle':
      return ToggleElement(label, pins, params);
    case 'dgInput4':
      return Input4Element(label, pins, params);
    case 'dgClock':
      return ClockElement(label, pins, params);
    case 'dgConst0':
      return ConstantElement(label, pins, params, Logic.zero);
    case 'dgConst1':
      return ConstantElement(label, pins, params, Logic.one);
    case 'dgPullUp':
      return ConstantElement(label, pins, params, Logic.one, weak: true);
    case 'dgPullDown':
      return ConstantElement(label, pins, params, Logic.zero, weak: true);
    case 'dgLed':
    case 'dgSevenSeg':
    case 'dgHexDisplay':
      return SinkElement(label, pins, params);
    case 'dgAnd':
      return GateElement(label, pins, params, GateKind.and);
    case 'dgOr':
      return GateElement(label, pins, params, GateKind.or);
    case 'dgNand':
      return GateElement(label, pins, params, GateKind.nand);
    case 'dgNor':
      return GateElement(label, pins, params, GateKind.nor);
    case 'dgXor':
      return GateElement(label, pins, params, GateKind.xor);
    case 'dgXnor':
      return GateElement(label, pins, params, GateKind.xnor);
    case 'dgNot':
      return NotElement(label, pins, params);
    case 'dgBuffer':
    case 'dgDelay':
      return BufferElement(label, pins, params);
    case 'dgTristate':
      return TristateElement(label, pins, params);
    case 'dgMux2':
      return Mux2Element(label, pins, params);
    case 'dgMux4':
      return Mux4Element(label, pins, params);
    case 'dgDemux2':
      return Demux2Element(label, pins, params);
    case 'dgDemux4':
      return Demux4Element(label, pins, params);
    case 'dgDecoder2':
      return DecoderElement(label, pins, params, 2);
    case 'dgDecoder3':
      return DecoderElement(label, pins, params, 3);
    case 'dgEncoder4':
      return PriorityEncoderElement(label, pins, params);
    case 'dgHalfAdder':
      return HalfAdderElement(label, pins, params);
    case 'dgFullAdder':
      return FullAdderElement(label, pins, params);
    case 'dgAdder4':
      return Adder4Element(label, pins, params);
    case 'dgComparator4':
      return Comparator4Element(label, pins, params);
    case 'dgBcd7Seg':
      return Bcd7SegElement(label, pins, params);
    case 'dgSrLatch':
      return SrLatchElement(label, pins, params);
    case 'dgDLatch':
      return DLatchElement(label, pins, params);
    case 'dgDff':
      return DffElement(label, pins, params);
    case 'dgJkff':
      return JkffElement(label, pins, params);
    case 'dgTff':
      return TffElement(label, pins, params);
    case 'dgRegister4':
      return Register4Element(label, pins, params);
    case 'dgShift4':
      return Shift4Element(label, pins, params);
    case 'dgKeypad':
      return KeypadElement(label, pins, params);
    case 'dgLcd16x4':
      return Lcd16x4Element(label, pins, params);
    case 'dgLatch8':
      return Latch8Element(label, pins, params);
    case 'dgRegister8':
      return Register8Element(label, pins, params);
    case 'dgShift595':
      return Shift595Element(label, pins, params);
    case 'dgCounter8':
      return Counter8Element(label, pins, params);
    case 'dgCounter4':
      return Counter4Element(label, pins, params);
    case 'dgRom16x4':
      return Rom16x4Element(label, pins, params);
    case 'dgRam16x4':
      return Ram16x4Element(label, pins, params);
  }
  return null;
}


const List<int> _in8 = [0, 1, 2, 3, 4, 5, 6, 7];
const List<int> _out8 = [10, 11, 12, 13, 14, 15, 16, 17];

/// 74HC573-style transparent latch: Q follows D while LE is high and holds
/// when LE falls. OE is active low (unconnected = enabled).
class Latch8Element extends PinnedElement {
  Latch8Element(String label, List<int> pins, Map<String, dynamic> params)
    : super(label, pins, params, 10);

  int _state = 0; // -1 = unknown

  @override
  void evaluate() {
    final le = readOr(8, Logic.zero);
    if (le == Logic.one) {
      _state = readBus(_in8);
    } else if (!le.isKnown) {
      _state = -1;
    }
    _output(readOr(9, Logic.zero), _state);
  }

  void _output(Logic oe, int state) {
    final outs = [for (var i = 10; i < 18; i++) i];
    if (oe == Logic.one) {
      for (final p in outs) {
        drive(p, Logic.z);
      }
    } else if (!oe.isKnown || state < 0) {
      driveBusUnknown(outs);
    } else {
      driveBus(outs, state);
    }
  }
}

/// 74HC574-style octal register: captures D on the rising CLK edge. OE is
/// active low (unconnected = enabled).
class Register8Element extends PinnedElement with ClockEdge {
  Register8Element(String label, List<int> pins, Map<String, dynamic> params)
    : super(label, pins, params, 10);

  int _state = 0;

  @override
  void evaluate() {
    if (risingEdge(8)) _state = readBus(_in8);
    final oe = readOr(9, Logic.zero);
    final outs = [for (var i = 10; i < 18; i++) i];
    if (oe == Logic.one) {
      for (final p in outs) {
        drive(p, Logic.z);
      }
    } else if (!oe.isKnown || _state < 0) {
      driveBusUnknown(outs);
    } else {
      driveBus(outs, _state);
    }
  }
}

/// 74HC595: serial in, shift register on SRCLK, storage register on RCLK.
/// Pins: SER(0) SRCLK(1) RCLK(2) SRCLR(3, active low) OE(4, active low),
/// Q0-Q7 (5-12), Q7S (13, the serial output of the shift stage).
class Shift595Element extends PinnedElement {
  Shift595Element(String label, List<int> pins, Map<String, dynamic> params)
    : super(label, pins, params, 5);

  Logic _prevSr = Logic.x;
  Logic _prevR = Logic.x;
  final List<Logic> _shift = List.filled(8, Logic.zero);
  final List<Logic> _store = List.filled(8, Logic.zero);

  @override
  void evaluate() {
    final sr = readIn(1);
    final r = readIn(2);
    final clr = readOr(3, Logic.one);
    final srEdge = _prevSr == Logic.zero && sr == Logic.one;
    final rEdge = _prevR == Logic.zero && r == Logic.one;
    _prevSr = sr;
    _prevR = r;

    if (clr == Logic.zero) {
      _shift.fillRange(0, 8, Logic.zero);
    } else if (srEdge) {
      for (var i = 7; i > 0; i--) {
        _shift[i] = _shift[i - 1];
      }
      _shift[0] = readIn(0);
    }
    if (rEdge) {
      for (var i = 0; i < 8; i++) {
        _store[i] = _shift[i];
      }
    }

    final oe = readOr(4, Logic.zero);
    for (var i = 0; i < 8; i++) {
      if (oe == Logic.one) {
        drive(5 + i, Logic.z);
      } else if (!oe.isKnown) {
        drive(5 + i, Logic.x);
      } else {
        drive(5 + i, _store[i]);
      }
    }
    drive(13, _shift[7]);
  }
}

/// 8-bit binary counter: CLK(0) EN(1) CLR(2), Q0-Q7 (3-10), CO (11).
class Counter8Element extends PinnedElement with ClockEdge {
  Counter8Element(String label, List<int> pins, Map<String, dynamic> params)
    : super(label, pins, params, 3);

  int _count = 0;

  @override
  void evaluate() {
    final clr = readOr(2, Logic.zero);
    final en = readOr(1, Logic.one);
    final edge = risingEdge(0);
    if (clr == Logic.one) {
      _count = 0;
    } else if (!clr.isKnown) {
      _count = -1;
    } else if (edge && en != Logic.zero) {
      _count = (en != Logic.one || _count < 0) ? -1 : (_count + 1) & 0xFF;
    }
    final bits = [for (var i = 3; i < 11; i++) i];
    if (_count < 0) {
      driveBusUnknown([...bits, 11]);
    } else {
      driveBus(bits, _count);
      drive(11, logicOf(_count == 255));
    }
  }
}


/// 4x4 matrix keypad. The microcontroller drives the columns C1-C4 (inputs
/// of this part); the rows R1-R4 are outputs that rest high (as if pulled
/// up) and follow a column's level while a key joining them is held.
/// [value] is the set of held keys: bit (row * 4 + column).
class KeypadElement extends DigitalElement implements InputElement {
  KeypadElement(super.label, super.pins, super.params);

  int _mask = 0;

  @override
  int get value => _mask;

  @override
  List<int> get inputPins => const [0, 1, 2, 3];

  @override
  List<int> get outputPins => const [4, 5, 6, 7];

  @override
  void setValue(int v) {
    _mask = v & 0xFFFF;
    evaluate();
  }

  @override
  void start() => evaluate();

  @override
  void evaluate() {
    for (var r = 0; r < 4; r++) {
      var out = Logic.one;
      for (var c = 0; c < 4; c++) {
        if ((_mask >> (r * 4 + c)) & 1 == 0) continue;
        if (readOr(c, Logic.one) == Logic.zero) out = Logic.zero;
      }
      drive(4 + r, out, delay: 0);
    }
  }
}

/// HD44780-style 16x4 character LCD. Pins: RS (0), E (1), D0-D7 (2-9).
/// Write-only (leave RW out; it is tied to ground). Works in 4-bit mode
/// (D4-D7 only) and 8-bit mode, and latches on the falling edge of E like
/// the real controller.
class Lcd16x4Element extends DigitalElement implements McuDisplayDevice {
  Lcd16x4Element(super.label, super.pins, super.params);

  static const int cols = 16;
  static const int rows = 4;

  final List<int> _ddram = List<int>.filled(128, 0x20);
  int _addr = 0;
  bool _increment = true;
  bool _displayOn = true;
  bool _eightBit = true;
  bool _inCgram = false;
  int _hiNibble = -1;
  Logic _prevE = Logic.x;
  bool _dirty = true;

  @override
  List<int> get inputPins => [for (var i = 0; i < 10; i++) i];

  @override
  List<int> get outputPins => const [];

  @override
  void start() => _dirty = true;

  @override
  void evaluate() {
    final e = readIn(1);
    final falling = _prevE == Logic.one && e == Logic.zero;
    _prevE = e;
    if (!falling) return;
    final rs = readIn(0) == Logic.one;
    var data = 0;
    for (var i = 0; i < 8; i++) {
      if (readIn(2 + i) == Logic.one) data |= 1 << i;
    }
    if (_eightBit) {
      _process(data, rs);
    } else {
      final nibble = (data >> 4) & 0xF;
      if (_hiNibble < 0) {
        _hiNibble = nibble;
      } else {
        final byte = (_hiNibble << 4) | nibble;
        _hiNibble = -1;
        _process(byte, rs);
      }
    }
  }

  void _process(int b, bool rs) {
    _dirty = true;
    if (rs) {
      if (!_inCgram) _ddram[_addr] = b;
      _addr = (_addr + (_increment ? 1 : -1)) & 0x7F;
      return;
    }
    if (b & 0x80 != 0) {
      _addr = b & 0x7F;
      _inCgram = false;
    } else if (b & 0x40 != 0) {
      _inCgram = true;
    } else if (b & 0x20 != 0) {
      final eight = b & 0x10 != 0;
      if (eight != _eightBit) _hiNibble = -1;
      _eightBit = eight;
    } else if (b & 0x10 != 0) {
      if (b & 0x08 == 0) _addr = (_addr + (b & 0x04 != 0 ? 1 : -1)) & 0x7F;
    } else if (b & 0x08 != 0) {
      _displayOn = b & 0x04 != 0;
    } else if (b & 0x04 != 0) {
      _increment = b & 0x02 != 0;
    } else if (b & 0x02 != 0) {
      _addr = 0;
    } else if (b & 0x01 != 0) {
      _ddram.fillRange(0, 128, 0x20);
      _addr = 0;
      _increment = true;
    }
  }

  // Row starts in display memory, as on a 16x4 module.
  static const List<int> _rowStart = [0x00, 0x40, 0x10, 0x50];

  @override
  String? takeFrame() {
    if (!_dirty) return null;
    _dirty = false;
    final sb = StringBuffer();
    for (var r = 0; r < rows; r++) {
      for (var c = 0; c < cols; c++) {
        final code = _displayOn ? _ddram[(_rowStart[r] + c) & 0x7F] : 0x20;
        sb.writeCharCode(code < 32 || code > 126 ? 0x20 : code);
      }
    }
    return sb.toString();
  }
}
