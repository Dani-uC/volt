import '../digitalSim/engine/digital_circuit.dart';
import '../digitalSim/engine/logic.dart';
import 'cpu_asm.dart';
import 'mcu_serial.dart';

/// VS8 pin order: RST (0), D0-D7 (1-8), A0-A7 (9-16), RD (17), WR (18).
const int kCpuPinCount = 19;
const int kCpuPinRst = 0;
const int kCpuPinRd = 17;
const int kCpuPinWr = 18;

const List<int> _dPins = [1, 2, 3, 4, 5, 6, 7, 8];
const List<int> _aPins = [9, 10, 11, 12, 13, 14, 15, 16];

List<String> cpuOutputNames() => [
  for (var i = 0; i < 8; i++) 'D$i',
  for (var i = 0; i < 8; i++) 'A$i',
  'RD',
  'WR',
];

/// The VS8 microprocessor. It runs the assembly in its "code" parameter, one
/// instruction per clock cycle (bus accesses take three), and talks to memory
/// and devices over an 8-bit address bus (A0-A7), an 8-bit data bus (D0-D7)
/// and the RD / WR strobes. RST is active low and may be left open.
class CpuElement extends DigitalElement implements McuSerialDevice {
  CpuElement(super.label, super.pins, super.params) {
    final code = params['code'];
    final r = assembleCpu(code is String ? code : '');
    if (r.ok) {
      _prog = r.program;
    } else {
      _pendingError =
          'Assembler error\n${r.errors.map((d) => d.toString()).join('\n')}';
    }
  }

  CpuProgram? _prog;
  String? _pendingError;

  final List<int> _r = [0, 0, 0]; // A, B, X
  bool _z = false, _c = false, _n = false;
  int _pc = 0;
  final List<int> _stack = [];
  bool _halted = false;
  bool _inReset = false;
  int _gen = 0;

  final StringBuffer _out = StringBuffer();
  final List<int> _rx = [];

  @override
  List<int> get inputPins => const [kCpuPinRst];

  @override
  List<int> get outputPins => [for (var i = 1; i < kCpuPinCount; i++) i];

  int get _cycleNs {
    final hz = params['clockHz'];
    final v = hz is num && hz.isFinite && hz > 0 ? hz.toDouble() : 10000.0;
    final ns = (1e9 / v).round();
    return ns < 100 ? 100 : ns;
  }

  // ---- lifecycle ------------------------------------------------------------

  @override
  void start() {
    _idleBus();
    _inReset = readOr(kCpuPinRst, Logic.one) == Logic.zero;
    if (_prog == null) return;
    _schedule(_cycleNs ~/ 2 < 1 ? 1 : _cycleNs ~/ 2);
  }

  @override
  void evaluate() {
    // Called when RST changes (the only input).
    if (_prog == null) return;
    final low = readOr(kCpuPinRst, Logic.one) == Logic.zero;
    if (low && !_inReset) {
      _inReset = true;
      _reset();
    } else if (!low && _inReset) {
      _inReset = false;
      _schedule(_cycleNs);
    }
  }

  void _reset() {
    _gen++;
    _r.fillRange(0, 3, 0);
    _z = _c = _n = false;
    _pc = 0;
    _stack.clear();
    _halted = false;
    _idleBus();
  }

  void _idleBus() {
    for (final p in _dPins) {
      drive(p, Logic.z, delay: 0);
    }
    driveBus(_aPins, 0, delay: 0);
    drive(kCpuPinRd, Logic.zero, delay: 0);
    drive(kCpuPinWr, Logic.zero, delay: 0);
  }

  void _schedule(int ns) {
    final g = _gen;
    circuit.scheduleCall(ns, () => _tick(g));
  }

  void _tick(int gen) {
    if (gen != _gen || _halted || _inReset) return;
    try {
      final wait = _step();
      if (!_halted) _schedule(wait < 1 ? 1 : wait);
    } catch (e) {
      _halted = true;
      _pendingError = 'The CPU stopped: $e';
    }
  }

  // ---- execution ------------------------------------------------------------

  void _flags(int v, {bool? carry}) {
    _z = (v & 0xFF) == 0;
    _n = (v & 0x80) != 0;
    if (carry != null) _c = carry;
  }

  void _fail(String why, CpuInstr? i) {
    _halted = true;
    _pendingError =
        'Runtime error${i == null ? '' : ', line ${i.line}'}: $why\nThe CPU has stopped.';
  }

  /// Runs one instruction; returns the nanoseconds until the next one.
  int _step() {
    final prog = _prog!;
    final t = _cycleNs;
    if (_pc < 0 || _pc >= prog.code.length) {
      _fail('the program ran past its last instruction (end it with HLT).', null);
      return t;
    }
    final i = prog.code[_pc];
    var next = _pc + 1;
    var cost = t;

    int alu(CpuOp op, int d, int s) {
      final a = _r[d];
      switch (op) {
        case CpuOp.add || CpuOp.addi:
          final v = a + s;
          _flags(v, carry: v > 0xFF);
          return v & 0xFF;
        case CpuOp.sub || CpuOp.subi || CpuOp.cmp || CpuOp.cmpi:
          final v = a - s;
          _flags(v, carry: v < 0);
          return v & 0xFF;
        case CpuOp.and || CpuOp.andi:
          final v = a & s;
          _flags(v, carry: false);
          return v;
        case CpuOp.or || CpuOp.ori:
          final v = a | s;
          _flags(v, carry: false);
          return v;
        default:
          final v = a ^ s;
          _flags(v, carry: false);
          return v;
      }
    }

    switch (i.op) {
      case CpuOp.nop:
        break;
      case CpuOp.hlt:
        _halted = true;
        return t;
      case CpuOp.ldi:
        _r[i.a] = i.b;
        _flags(i.b);
      case CpuOp.mov:
        _r[i.a] = _r[i.b];
        _flags(_r[i.a]);
      case CpuOp.add || CpuOp.sub || CpuOp.and || CpuOp.or || CpuOp.xor:
        _r[i.a] = alu(i.op, i.a, _r[i.b]);
      case CpuOp.addi || CpuOp.subi || CpuOp.andi || CpuOp.ori || CpuOp.xori:
        _r[i.a] = alu(i.op, i.a, i.b);
      case CpuOp.cmp:
        alu(i.op, i.a, _r[i.b]);
      case CpuOp.cmpi:
        alu(i.op, i.a, i.b);
      case CpuOp.inc:
        final v = _r[i.a] + 1;
        _flags(v, carry: v > 0xFF);
        _r[i.a] = v & 0xFF;
      case CpuOp.dec:
        final v = _r[i.a] - 1;
        _flags(v, carry: v < 0);
        _r[i.a] = v & 0xFF;
      case CpuOp.not:
        _r[i.a] = (~_r[i.a]) & 0xFF;
        _flags(_r[i.a]);
      case CpuOp.shl:
        final v = _r[i.a] << 1;
        _flags(v, carry: (v & 0x100) != 0);
        _r[i.a] = v & 0xFF;
      case CpuOp.shr:
        final low = _r[i.a] & 1;
        _r[i.a] = _r[i.a] >> 1;
        _flags(_r[i.a], carry: low == 1);
      case CpuOp.jmp:
        next = i.a;
      case CpuOp.jz:
        if (_z) next = i.a;
      case CpuOp.jnz:
        if (!_z) next = i.a;
      case CpuOp.jc:
        if (_c) next = i.a;
      case CpuOp.jnc:
        if (!_c) next = i.a;
      case CpuOp.jn:
        if (_n) next = i.a;
      case CpuOp.call:
        if (_stack.length >= 16) {
          _fail('the call stack is full (more than 16 nested CALLs).', i);
          return t;
        }
        _stack.add(next);
        next = i.a;
        cost = 2 * t;
      case CpuOp.ret:
        if (_stack.isEmpty) {
          _fail('RET without a CALL.', i);
          return t;
        }
        next = _stack.removeLast();
        cost = 2 * t;
      case CpuOp.ld:
        _busRead(i.b, i.a, t);
        cost = 3 * t;
      case CpuOp.ldx:
        _busRead(_r[2], i.a, t);
        cost = 3 * t;
      case CpuOp.st:
        _busWrite(i.a, _r[i.b], t);
        cost = 3 * t;
      case CpuOp.stx:
        _busWrite(_r[2], _r[i.a], t);
        cost = 3 * t;
      case CpuOp.out || CpuOp.outi:
        _portOut(i.a, i.op == CpuOp.out ? _r[i.b] : i.b);
        cost = 2 * t;
      case CpuOp.inp:
        if (i.b == 2) {
          _r[i.a] = _rx.length > 255 ? 255 : _rx.length;
        } else {
          _r[i.a] = _rx.isEmpty ? 0 : _rx.removeAt(0);
        }
        _flags(_r[i.a]);
        cost = 2 * t;
      case CpuOp.wait || CpuOp.waiti:
        final ms = i.op == CpuOp.wait ? _r[i.a] : i.b;
        cost = t + ms * 1000000;
    }
    _pc = next;
    return cost;
  }

  // ---- bus ------------------------------------------------------------------

  void _busRead(int addr, int reg, int t) {
    final g = _gen;
    driveBus(_aPins, addr & 0xFF, delay: 0);
    circuit.scheduleCall(t ~/ 4 < 1 ? 1 : t ~/ 4, () {
      if (g == _gen) drive(kCpuPinRd, Logic.one, delay: 0);
    });
    circuit.scheduleCall(t * 3 ~/ 2, () {
      if (g != _gen) return;
      final v = readBus(_dPins);
      _r[reg] = v < 0 ? 0 : v;
      _flags(_r[reg]);
      drive(kCpuPinRd, Logic.zero, delay: 0);
    });
  }

  void _busWrite(int addr, int value, int t) {
    final g = _gen;
    driveBus(_aPins, addr & 0xFF, delay: 0);
    driveBus(_dPins, value & 0xFF, delay: 0);
    circuit.scheduleCall(t ~/ 2 < 1 ? 1 : t ~/ 2, () {
      if (g == _gen) drive(kCpuPinWr, Logic.one, delay: 0);
    });
    circuit.scheduleCall(t * 3 ~/ 2, () {
      if (g == _gen) drive(kCpuPinWr, Logic.zero, delay: 0);
    });
    circuit.scheduleCall(t * 2, () {
      if (g != _gen) return;
      for (final p in _dPins) {
        drive(p, Logic.z, delay: 0);
      }
    });
  }

  void _portOut(int port, int v) {
    if (_out.length > 20000) return;
    if (port == 0) {
      _out.writeCharCode(v & 0xFF);
    } else if (port == 1) {
      _out.write('${v & 0xFF}\n');
    } else {
      _out.write('${_rx.length}\n');
    }
  }

  // ---- text in and out ------------------------------------------------------

  @override
  String drainSerial() {
    if (_out.isEmpty) return '';
    final s = _out.toString();
    _out.clear();
    return s;
  }

  @override
  String? takeError() {
    final e = _pendingError;
    _pendingError = null;
    return e;
  }

  @override
  void receive(String text) {
    for (final c in text.codeUnits) {
      if (_rx.length < 256) _rx.add(c & 0xFF);
    }
  }
}

/// RAM on the bus: A0-A7 (0-7), WE (8), RD (9), D0-D7 (10-17).
/// Drives D while RD is high; stores D while WE is high.
class Ram256x8Element extends DigitalElement {
  Ram256x8Element(super.label, super.pins, super.params);

  final List<int> _mem = List<int>.filled(256, 0);
  static const List<int> _a = [0, 1, 2, 3, 4, 5, 6, 7];
  static const List<int> _d = [10, 11, 12, 13, 14, 15, 16, 17];

  @override
  List<int> get inputPins => [for (var i = 0; i < 18; i++) i];

  @override
  List<int> get outputPins => _d;

  @override
  void start() => evaluate();

  @override
  void evaluate() {
    final addr = readBus(_a);
    final we = readOr(8, Logic.zero) == Logic.one;
    final rd = readOr(9, Logic.zero) == Logic.one;
    if (addr < 0) {
      for (final p in _d) {
        drive(p, Logic.z);
      }
      return;
    }
    if (we) {
      final v = readBus(_d);
      if (v >= 0) _mem[addr] = v;
      for (final p in _d) {
        drive(p, Logic.z);
      }
    } else if (rd) {
      driveBus(_d, _mem[addr]);
    } else {
      for (final p in _d) {
        drive(p, Logic.z);
      }
    }
  }
}
