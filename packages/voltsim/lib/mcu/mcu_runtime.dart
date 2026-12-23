/// Interpreter for the Arduino-style sketches defined in `mcu_lang.dart`.
///
/// The program runs as a generator: it yields how many nanoseconds of
/// simulated time passed whenever it must wait (delay, reading a pin, or
/// after a stretch of work), so the logic engine can interleave it with the
/// rest of the circuit.
library;

import 'dart:math' as math;

import 'mcu_lang.dart';

class McuRuntimeError implements Exception {
  McuRuntimeError(this.line, this.message);
  final int line;
  final String message;
  @override
  String toString() => 'line $line: $message';
}

/// What the interpreter needs from the chip around it.
abstract interface class McuIo {
  /// Current simulation time in ns (the start of the running slice).
  int get nowNs;

  /// [mode]: 0 input, 1 output, 2 input with pull-up. [delayNs] is how far
  /// ahead of [nowNs] the program has already run.
  void pinMode(int pin, int mode, int delayNs);
  void digitalWrite(int pin, int value, int delayNs);
  int digitalRead(int pin);
  int analogRead(int pin);
  void analogWrite(int pin, int duty, int delayNs);
  void tone(int pin, int hz, int durationMs, int delayNs);
  void noTone(int pin, int delayNs);

  void serialWrite(String text);
  int serialAvailable();
  int serialRead(); // -1 when empty
  int serialPeek();
}

class _Var {
  _Var(this.type, this.value);
  final McuType type;
  dynamic value;
}

class _Arr {
  _Arr(this.type, this.items);
  final McuType type;
  final List<dynamic> items;
}

enum _Flow { none, breakLoop, continueLoop, returned }

dynamic _zeroOf(McuType t) => switch (t) {
  McuType.float => 0.0,
  McuType.string => '',
  _ => 0,
};

class McuInterpreter {
  McuInterpreter(this.program, this.io);

  final McuProgram program;
  final McuIo io;

  /// Simulated time (ns) per executed statement / loop test, and how much
  /// work is done before the program lets the rest of the circuit run.
  static const int costStmt = 400;
  static const int costLoop = 200;
  static const int costDigital = 4000;
  static const int costPinMode = 2000;
  static const int costAnalogRead = 112000;
  static const int costAnalogWrite = 5000;
  static const int costSerial = 15000;
  static const int budgetNs = 20000;

  final Map<String, _Var> _globals = {};
  List<Map<String, _Var>> _scopes = [];
  int _depth = 0;
  int _acc = 0;
  _Flow _flow = _Flow.none;
  dynamic _retVal;
  math.Random _rng = math.Random(42);

  int _take() {
    final v = _acc;
    _acc = 0;
    return v;
  }

  // ---- entry ----------------------------------------------------------------

  Iterable<int> run() sync* {
    _scopes = [];
    for (final g in program.globals) {
      yield* _exec(g);
    }
    final setup = program.functions['setup']!;
    final loopFn = program.functions['loop']!;
    yield* _callUser(setup, const [], setup.line);
    while (true) {
      yield* _callUser(loopFn, const [], loopFn.line);
      _acc += 2000;
      if (_acc >= budgetNs) yield _take();
    }
  }

  // ---- variables --------------------------------------------------------------

  _Var? _find(String name) {
    for (var i = _scopes.length - 1; i >= 0; i--) {
      final v = _scopes[i][name];
      if (v != null) return v;
    }
    return _globals[name];
  }

  _Var _need(String name, int line) {
    final v = _find(name);
    if (v == null) throw McuRuntimeError(line, "'$name' is not defined");
    return v;
  }

  void _declare(String name, _Var v) {
    (_scopes.isEmpty ? _globals : _scopes.last)[name] = v;
  }

  // ---- helpers ------------------------------------------------------------------

  bool _truthy(dynamic v) {
    if (v is num) return v != 0;
    if (v is String) return v.isNotEmpty;
    return false;
  }

  num _num(dynamic v, int line) {
    if (v is num) return v;
    if (v is _Arr) throw McuRuntimeError(line, 'an array cannot be used as a number; index it like a[i]');
    throw McuRuntimeError(line, 'expected a number here');
  }

  int _int(dynamic v, int line) {
    final n = _num(v, line);
    if (n is int) return n;
    final d = n as double;
    return d.isFinite ? d.truncate() : 0;
  }

  String _str(dynamic v) {
    if (v is String) return v;
    if (v is int) return v.toString();
    if (v is double) return v.isFinite ? v.toStringAsFixed(2) : (v.isNaN ? 'nan' : 'inf');
    return '';
  }

  int _pin(dynamic v, int line) {
    final p = _int(v, line);
    if (p < 0 || p > 19) {
      throw McuRuntimeError(line, 'pin $p does not exist (use 0-13 or A0-A5)');
    }
    return p;
  }

  // ---- statements ------------------------------------------------------------------

  Iterable<int> _exec(Stmt s) sync* {
    _acc += costStmt;
    if (_acc >= budgetNs) yield _take();
    switch (s) {
      case ExprS():
        final e = s.e;
        if (e.reads && _acc > 0) yield _take();
        if (e is CallE) {
          if (e.name == 'delay' || e.name == 'delayMicroseconds') {
            final v = _num(_eval(e.args[0]), e.line);
            final ns = e.name == 'delay' ? v * 1000000 : v * 1000;
            _acc += ns.isFinite && ns > 0 ? ns.round() : 0;
            yield _take();
            break;
          }
          final fn = program.functions[e.name];
          if (fn != null) {
            final args = [for (final a in e.args) _eval(a)];
            yield* _callUser(fn, args, e.line);
            break;
          }
        }
        _eval(e);
      case DeclS():
        for (final d in s.items) {
          if ((d.init != null && d.init!.reads) && _acc > 0) yield _take();
          _declareItem(s.type, d);
        }
      case BlockS():
        _scopes.add({});
        for (final x in s.body) {
          yield* _exec(x);
          if (_flow != _Flow.none) break;
        }
        _scopes.removeLast();
      case EmptyS():
        break;
      case IfS():
        if (s.cond.reads && _acc > 0) yield _take();
        if (_truthy(_eval(s.cond))) {
          yield* _exec(s.then);
        } else if (s.otherwise != null) {
          yield* _exec(s.otherwise!);
        }
      case WhileS():
        var first = s.isDo;
        while (true) {
          if (!first) {
            _acc += costLoop;
            if (s.cond.reads && _acc > 0) {
              yield _take();
            } else if (_acc >= budgetNs) {
              yield _take();
            }
            if (!_truthy(_eval(s.cond))) break;
          }
          first = false;
          yield* _exec(s.body);
          if (_flow == _Flow.breakLoop) {
            _flow = _Flow.none;
            break;
          }
          if (_flow == _Flow.continueLoop) _flow = _Flow.none;
          if (_flow == _Flow.returned) break;
        }
      case ForS():
        _scopes.add({});
        if (s.init != null) yield* _exec(s.init!);
        while (true) {
          _acc += costLoop;
          if (s.cond != null) {
            if (s.cond!.reads && _acc > 0) {
              yield _take();
            } else if (_acc >= budgetNs) {
              yield _take();
            }
            if (!_truthy(_eval(s.cond!))) break;
          } else if (_acc >= budgetNs) {
            yield _take();
          }
          yield* _exec(s.body);
          if (_flow == _Flow.breakLoop) {
            _flow = _Flow.none;
            break;
          }
          if (_flow == _Flow.continueLoop) _flow = _Flow.none;
          if (_flow == _Flow.returned) break;
          if (s.step != null) {
            if (s.step!.reads && _acc > 0) yield _take();
            _eval(s.step!);
          }
        }
        _scopes.removeLast();
      case SwitchS():
        if (s.subject.reads && _acc > 0) yield _take();
        final v = _eval(s.subject);
        var start = -1;
        for (var i = 0; i < s.cases.length; i++) {
          final c = s.cases[i];
          if (c.value == null) continue;
          if (_looseEquals(v, _eval(c.value!))) {
            start = i;
            break;
          }
        }
        if (start < 0) {
          for (var i = 0; i < s.cases.length; i++) {
            if (s.cases[i].value == null) {
              start = i;
              break;
            }
          }
        }
        if (start >= 0) {
          _scopes.add({});
          outer:
          for (var i = start; i < s.cases.length; i++) {
            for (final x in s.cases[i].body) {
              yield* _exec(x);
              if (_flow != _Flow.none) break outer;
            }
          }
          _scopes.removeLast();
          if (_flow == _Flow.breakLoop) _flow = _Flow.none;
        }
      case BreakS():
        _flow = _Flow.breakLoop;
      case ContinueS():
        _flow = _Flow.continueLoop;
      case ReturnS():
        if (s.value != null) {
          if (s.value!.reads && _acc > 0) yield _take();
          _retVal = _eval(s.value!);
        } else {
          _retVal = null;
        }
        _flow = _Flow.returned;
    }
  }

  bool _looseEquals(dynamic a, dynamic b) {
    if (a is num && b is num) return a == b;
    return a == b;
  }

  void _declareItem(McuType type, Declarator d) {
    if (d.isArray) {
      var n = d.initList?.length ?? 0;
      if (d.size != null) n = _int(_eval(d.size!), d.line);
      if (n < 0 || n > 4096) {
        throw McuRuntimeError(d.line, 'array ${d.name} has an unreasonable size ($n)');
      }
      final items = List<dynamic>.filled(n, _zeroOf(type));
      final init = d.initList;
      if (init != null) {
        if (init.length > n) {
          throw McuRuntimeError(d.line, 'too many initializers for ${d.name}[$n]');
        }
        for (var i = 0; i < init.length; i++) {
          items[i] = mcuCoerce(type, _eval(init[i]));
        }
      }
      _declare(d.name, _Var(type, _Arr(type, items)));
    } else {
      final v = d.init == null ? _zeroOf(type) : mcuCoerce(type, _eval(d.init!));
      _declare(d.name, _Var(type, v));
    }
  }

  Iterable<int> _callUser(FuncDef f, List<dynamic> args, int line) sync* {
    if (_depth >= 100) {
      throw McuRuntimeError(
        line,
        'stack overflow: ${f.name}() calls itself too many times '
        '(recursion that never ends?)',
      );
    }
    if (args.length != f.params.length) {
      throw McuRuntimeError(line, '${f.name}() takes ${f.params.length} argument(s)');
    }
    _depth++;
    final saved = _scopes;
    final frame = <String, _Var>{};
    for (var i = 0; i < f.params.length; i++) {
      final p = f.params[i];
      final a = args[i];
      if (p.isArray) {
        if (a is! _Arr) throw McuRuntimeError(line, '${p.name} needs an array');
        frame[p.name] = _Var(p.type, a);
      } else {
        frame[p.name] = _Var(p.type, mcuCoerce(p.type, a is _Arr ? 0 : a));
      }
    }
    _scopes = [frame];
    _flow = _Flow.none;
    _retVal = null;
    for (final x in f.body.body) {
      yield* _exec(x);
      if (_flow != _Flow.none) break;
    }
    final r = _flow == _Flow.returned ? _retVal : null;
    _flow = _Flow.none;
    _scopes = saved;
    _depth--;
    _retVal = f.returns == McuType.voidType ? 0 : mcuCoerce(f.returns, r ?? 0);
  }

  /// Runs a generator to completion inside an expression. Waits can't pause
  /// an expression, so they are added to the program's running clock.
  void _pump(Iterable<int> g) {
    for (final w in g) {
      _acc += w;
    }
  }

  // ---- expressions --------------------------------------------------------------------

  dynamic _eval(Expr e) {
    switch (e) {
      case NumLit():
        return e.value;
      case StrLit():
        return e.value;
      case VarRef():
        final v = _find(e.name);
        if (v != null) return v.value;
        final c = kMcuConstants[e.name];
        if (c != null) return c;
        throw McuRuntimeError(e.line, "'${e.name}' is not defined");
      case UnaryE():
        final v = _eval(e.e);
        switch (e.op) {
          case '!':
            return _truthy(v) ? 0 : 1;
          case '-':
            final n = _num(v, e.line);
            return -n;
          case '+':
            return _num(v, e.line);
          case '~':
            return ~_int(v, e.line);
        }
        return 0;
      case BinaryE():
        if (e.op == '&&') {
          return _truthy(_eval(e.l)) && _truthy(_eval(e.r)) ? 1 : 0;
        }
        if (e.op == '||') {
          return _truthy(_eval(e.l)) || _truthy(_eval(e.r)) ? 1 : 0;
        }
        return _bin(e.op, _eval(e.l), _eval(e.r), e.line);
      case CondE():
        return _truthy(_eval(e.c)) ? _eval(e.a) : _eval(e.b);
      case CastE():
        final v = _eval(e.e);
        if (e.type == McuType.string) return _str(v);
        if (v is String) {
          return mcuCoerce(e.type, e.type == McuType.float ? 0.0 : 0);
        }
        return mcuCoerce(e.type, _num(v, e.line));
      case SizeofE():
        if (e.type != null) return e.type!.bytes;
        final x = e.e!;
        if (x is VarRef) {
          final v = _find(x.name);
          if (v != null) {
            final val = v.value;
            if (val is _Arr) return val.items.length * val.type.bytes;
            if (val is String) return val.length + 1;
            return v.type.bytes;
          }
        }
        return 2;
      case IndexE():
        final base = _eval(e.base);
        final idx = _int(_eval(e.index), e.line);
        if (base is _Arr) {
          if (idx < 0 || idx >= base.items.length) {
            throw McuRuntimeError(
              e.line,
              'index $idx is outside the array (size ${base.items.length})',
            );
          }
          return base.items[idx];
        }
        if (base is String) {
          if (idx < 0 || idx >= base.length) return 0;
          return base.codeUnitAt(idx);
        }
        throw McuRuntimeError(e.line, 'this is not an array');
      case AssignE():
        return _assign(e);
      case IncDecE():
        final old = _eval(e.target);
        final nv = _bin('+', old, e.delta, e.line);
        final stored = _store(e.target, nv, e.line);
        return e.prefix ? stored : old;
      case CallE():
        return _call(e);
      case MethodE():
        return _method(e);
    }
  }

  dynamic _assign(AssignE e) {
    final rhs = _eval(e.value);
    if (e.op == '=') return _store(e.target, rhs, e.line);
    final cur = _eval(e.target);
    final op = e.op.substring(0, e.op.length - 1);
    return _store(e.target, _bin(op, cur, rhs, e.line), e.line);
  }

  /// Stores [v] into a variable or array element (coerced to its type).
  dynamic _store(Expr target, dynamic v, int line) {
    if (target is VarRef) {
      final slot = _need(target.name, line);
      if (slot.value is _Arr) {
        throw McuRuntimeError(line, "'${target.name}' is an array; assign to an element like ${target.name}[0]");
      }
      if (v is _Arr) throw McuRuntimeError(line, 'cannot assign an array to a variable');
      final c = mcuCoerce(slot.type, v);
      slot.value = c;
      return c;
    }
    if (target is IndexE) {
      final base = _eval(target.base);
      final idx = _int(_eval(target.index), line);
      if (base is! _Arr) throw McuRuntimeError(line, 'this is not an array');
      if (idx < 0 || idx >= base.items.length) {
        throw McuRuntimeError(
          line,
          'index $idx is outside the array (size ${base.items.length})',
        );
      }
      final c = mcuCoerce(base.type, v);
      base.items[idx] = c;
      return c;
    }
    throw McuRuntimeError(line, 'cannot assign to this');
  }

  dynamic _bin(String op, dynamic a, dynamic b, int line) {
    switch (op) {
      case '+':
        if (a is String || b is String) return _str(a) + _str(b);
        return _num(a, line) + _num(b, line);
      case '-':
        return _num(a, line) - _num(b, line);
      case '*':
        return _num(a, line) * _num(b, line);
      case '/':
        final x = _num(a, line), y = _num(b, line);
        if (x is int && y is int) {
          if (y == 0) throw McuRuntimeError(line, 'division by zero');
          return x ~/ y;
        }
        return x / y;
      case '%':
        final x = _num(a, line), y = _num(b, line);
        if (x is int && y is int) {
          if (y == 0) throw McuRuntimeError(line, 'division by zero (%)');
          return x.remainder(y);
        }
        return x.remainder(y);
      case '&':
        return _int(a, line) & _int(b, line);
      case '|':
        return _int(a, line) | _int(b, line);
      case '^':
        return _int(a, line) ^ _int(b, line);
      case '<<':
        final s = _int(b, line);
        return s < 0 || s > 62 ? 0 : _int(a, line) << s;
      case '>>':
        final s = _int(b, line);
        return s < 0 || s > 62 ? 0 : _int(a, line) >> s;
      case '==':
        return _cmpEq(a, b) ? 1 : 0;
      case '!=':
        return _cmpEq(a, b) ? 0 : 1;
      case '<':
        return _num(a, line) < _num(b, line) ? 1 : 0;
      case '>':
        return _num(a, line) > _num(b, line) ? 1 : 0;
      case '<=':
        return _num(a, line) <= _num(b, line) ? 1 : 0;
      case '>=':
        return _num(a, line) >= _num(b, line) ? 1 : 0;
    }
    throw McuRuntimeError(line, 'unknown operator $op');
  }

  bool _cmpEq(dynamic a, dynamic b) {
    if (a is num && b is num) return a == b;
    return a == b;
  }

  // ---- calls -----------------------------------------------------------------------------

  dynamic _call(CallE e) {
    final user = program.functions[e.name];
    if (user != null) {
      final args = [for (final a in e.args) _eval(a)];
      _pump(_callUser(user, args, e.line));
      return _retVal;
    }
    return _builtin(e);
  }

  int _ns(num v) => v.isFinite && v > 0 ? v.round() : 0;

  dynamic _builtin(CallE e) {
    final name = e.name;
    final line = e.line;

    // These write back into their first argument.
    if (name == 'bitWrite' || name == 'bitSet' || name == 'bitClear') {
      final cur = _int(_eval(e.args[0]), line);
      final n = _int(_eval(e.args[1]), line);
      if (n < 0 || n > 31) throw McuRuntimeError(line, 'bit number $n is out of range');
      final on = name == 'bitSet'
          ? true
          : name == 'bitClear'
              ? false
              : _truthy(_eval(e.args[2]));
      final nv = on ? (cur | (1 << n)) : (cur & ~(1 << n));
      _store(e.args[0], nv, line);
      return 0;
    }

    final a = [for (final x in e.args) _eval(x)];
    switch (name) {
      case 'pinMode':
        io.pinMode(_pin(a[0], line), _int(a[1], line), _acc);
        _acc += costPinMode;
        return 0;
      case 'digitalWrite':
        io.digitalWrite(_pin(a[0], line), _truthy(a[1]) ? 1 : 0, _acc);
        _acc += costDigital;
        return 0;
      case 'digitalRead':
        final v = io.digitalRead(_pin(a[0], line));
        _acc += costDigital;
        return v;
      case 'analogRead':
        // A0-A5 may be written as 0-5 or 14-19.
        var pin = _int(a[0], line);
        if (pin >= 0 && pin <= 5) pin += 14;
        if (pin < 14 || pin > 19) {
          throw McuRuntimeError(line, 'analogRead() needs A0-A5');
        }
        final v = io.analogRead(pin);
        _acc += costAnalogRead;
        return v;
      case 'analogWrite':
        final duty = _int(a[1], line).clamp(0, 255).toInt();
        io.analogWrite(_pin(a[0], line), duty, _acc);
        _acc += costAnalogWrite;
        return 0;
      case 'analogReference':
        return 0;
      case 'delay':
        _acc += _ns(_num(a[0], line) * 1000000);
        return 0;
      case 'delayMicroseconds':
        _acc += _ns(_num(a[0], line) * 1000);
        return 0;
      case 'millis':
        return ((io.nowNs + _acc) ~/ 1000000) & 0xFFFFFFFF;
      case 'micros':
        return ((io.nowNs + _acc) ~/ 1000) & 0xFFFFFFFF;
      case 'min':
        final x = _num(a[0], line), y = _num(a[1], line);
        return x < y ? x : y;
      case 'max':
        final x = _num(a[0], line), y = _num(a[1], line);
        return x > y ? x : y;
      case 'abs':
        return _num(a[0], line).abs();
      case 'constrain':
        final x = _num(a[0], line), lo = _num(a[1], line), hi = _num(a[2], line);
        return x < lo ? lo : (x > hi ? hi : x);
      case 'map':
        final x = _int(a[0], line);
        final inMin = _int(a[1], line), inMax = _int(a[2], line);
        final outMin = _int(a[3], line), outMax = _int(a[4], line);
        if (inMax == inMin) throw McuRuntimeError(line, 'map(): the input range is empty');
        return (x - inMin) * (outMax - outMin) ~/ (inMax - inMin) + outMin;
      case 'pow':
        return math.pow(_num(a[0], line), _num(a[1], line)).toDouble();
      case 'sqrt':
        final x = _num(a[0], line).toDouble();
        return x < 0 ? double.nan : math.sqrt(x);
      case 'sq':
        final x = _num(a[0], line);
        return x * x;
      case 'sin':
        return math.sin(_num(a[0], line).toDouble());
      case 'cos':
        return math.cos(_num(a[0], line).toDouble());
      case 'tan':
        return math.tan(_num(a[0], line).toDouble());
      case 'atan2':
        return math.atan2(_num(a[0], line).toDouble(), _num(a[1], line).toDouble());
      case 'exp':
        return math.exp(_num(a[0], line).toDouble());
      case 'log':
        return math.log(_num(a[0], line).toDouble());
      case 'floor':
        return _num(a[0], line).floorToDouble();
      case 'ceil':
        return _num(a[0], line).ceilToDouble();
      case 'round':
        return _num(a[0], line).roundToDouble();
      case 'random':
        final lo = a.length == 2 ? _int(a[0], line) : 0;
        final hi = a.length == 2 ? _int(a[1], line) : _int(a[0], line);
        if (hi <= lo) return lo;
        return lo + _rng.nextInt(math.min(hi - lo, 1 << 30));
      case 'randomSeed':
        _rng = math.Random(_int(a[0], line));
        return 0;
      case 'tone':
        io.tone(
          _pin(a[0], line),
          _int(a[1], line),
          a.length > 2 ? _int(a[2], line) : 0,
          _acc,
        );
        _acc += costDigital;
        return 0;
      case 'noTone':
        io.noTone(_pin(a[0], line), _acc);
        _acc += costDigital;
        return 0;
      case 'bitRead':
        final n = _int(a[1], line);
        return n < 0 || n > 62 ? 0 : (_int(a[0], line) >> n) & 1;
      case 'bit':
        final n = _int(a[0], line);
        return n < 0 || n > 31 ? 0 : 1 << n;
      case 'lowByte':
        return _int(a[0], line) & 0xFF;
      case 'highByte':
        return (_int(a[0], line) >> 8) & 0xFF;
      case 'isDigit':
        final c = _int(a[0], line);
        return c >= 48 && c <= 57 ? 1 : 0;
      case 'isAlpha':
        final c = _int(a[0], line);
        return (c >= 65 && c <= 90) || (c >= 97 && c <= 122) ? 1 : 0;
      case 'shiftOut':
        final data = _pin(a[0], line), clock = _pin(a[1], line);
        final msbFirst = _int(a[2], line) != 0;
        final val = _int(a[3], line);
        for (var i = 0; i < 8; i++) {
          final bit = msbFirst ? (val >> (7 - i)) & 1 : (val >> i) & 1;
          io.digitalWrite(data, bit, _acc);
          _acc += costDigital;
          io.digitalWrite(clock, 1, _acc);
          _acc += costDigital;
          io.digitalWrite(clock, 0, _acc);
          _acc += costDigital;
        }
        return 0;
    }
    throw McuRuntimeError(line, '$name() is not supported');
  }

  // ---- Serial and String methods -----------------------------------------------------------

  bool _isCharExpr(Expr e) {
    if (e is NumLit) return e.isChar;
    if (e is CastE) return e.type == McuType.int8;
    if (e is VarRef) return _find(e.name)?.type == McuType.int8;
    if (e is IndexE && e.base is VarRef) {
      return _find((e.base as VarRef).name)?.type == McuType.int8;
    }
    if (e is MethodE && e.name == 'charAt') return true;
    return false;
  }

  String _printText(Expr argExpr, dynamic v, dynamic extra, int line) {
    if (v is String) return v;
    if (v is _Arr) throw McuRuntimeError(line, 'cannot print an array');
    if (_isCharExpr(argExpr) && v is int) return String.fromCharCode(v & 0xFFFF);
    if (v is double) {
      if (v.isNaN) return 'nan';
      if (v.isInfinite) return 'inf';
      final digits = extra is int ? extra.clamp(0, 9).toInt() : 2;
      return v.toStringAsFixed(digits);
    }
    if (v is int) {
      final base = extra is int ? extra : 10;
      if (base == 2 || base == 8 || base == 16) {
        final u = v < 0 ? (v < -32768 ? v & 0xFFFFFFFF : v & 0xFFFF) : v;
        return u.toRadixString(base).toUpperCase();
      }
      return v.toString();
    }
    return '';
  }

  // ---- LiquidCrystal (4-bit parallel LCD, bit-banged on real pins) ---------

  final Map<String, List<int>> _lcdPins = {};
  final Set<String> _lcdReady = {};
  final Map<String, int> _lcdCols = {};

  void _lcdNibble(List<int> pins, int n) {
    // pins: rs, en, d4, d5, d6, d7
    for (var i = 0; i < 4; i++) {
      io.digitalWrite(pins[2 + i], (n >> i) & 1, _acc);
    }
    _acc += 1000;
    io.digitalWrite(pins[1], 1, _acc);
    _acc += 1000;
    io.digitalWrite(pins[1], 0, _acc);
    _acc += 50000;
  }

  void _lcdSend(List<int> pins, int value, bool data) {
    io.digitalWrite(pins[0], data ? 1 : 0, _acc);
    _lcdNibble(pins, (value >> 4) & 0xF);
    _lcdNibble(pins, value & 0xF);
    _acc += 40000;
  }

  List<int> _lcdSetup(String name, int line) {
    final pins = _lcdPins.putIfAbsent(name, () {
      final a = program.lcds[name]!;
      // LiquidCrystal(rs, rw, en, d4..d7) has an extra rw pin: skip it.
      final v = [for (final x in a) _pin(_eval(x), line)];
      return v.length == 7 ? [v[0], v[2], v[3], v[4], v[5], v[6]] : v;
    });
    if (_lcdReady.add(name)) {
      for (final p in pins) {
        io.pinMode(p, 1, _acc);
      }
      _acc += 50000000; // the chip needs 50 ms after power-up
      io.digitalWrite(pins[0], 0, _acc);
      io.digitalWrite(pins[1], 0, _acc);
      for (final n in const [3, 3, 3, 2]) {
        _lcdNibble(pins, n);
        _acc += 4500000;
      }
      _lcdSend(pins, 0x28, false); // 4-bit, 2 lines
      _lcdSend(pins, 0x0C, false); // display on
      _lcdSend(pins, 0x01, false); // clear
      _acc += 2000000;
      _lcdSend(pins, 0x06, false); // entry mode
      _lcdCols.putIfAbsent(name, () => 16);
    }
    return pins;
  }

  dynamic _lcdMethod(String name, MethodE e) {
    final line = e.line;
    final pins = _lcdSetup(name, line);
    final a = [for (final x in e.args) _eval(x)];
    switch (e.name) {
      case 'begin':
        if (a.isNotEmpty) _lcdCols[name] = _int(a[0], line);
        return 0;
      case 'clear':
        _lcdSend(pins, 0x01, false);
        _acc += 2000000;
        return 0;
      case 'home':
        _lcdSend(pins, 0x02, false);
        _acc += 2000000;
        return 0;
      case 'setCursor':
        final cols = _lcdCols[name] ?? 16;
        final c = _int(a[0], line);
        var r = _int(a[1], line);
        if (r < 0) r = 0;
        if (r > 3) r = 3;
        final offsets = [0x00, 0x40, cols, 0x40 + cols];
        _lcdSend(pins, 0x80 | ((c + offsets[r]) & 0x7F), false);
        return 0;
      case 'display':
        _lcdSend(pins, 0x0C, false);
        return 0;
      case 'noDisplay':
        _lcdSend(pins, 0x08, false);
        return 0;
      case 'cursor':
      case 'blink':
        _lcdSend(pins, 0x0F, false);
        return 0;
      case 'noCursor':
      case 'noBlink':
        _lcdSend(pins, 0x0C, false);
        return 0;
      case 'leftToRight':
        _lcdSend(pins, 0x06, false);
        return 0;
      case 'rightToLeft':
        _lcdSend(pins, 0x04, false);
        return 0;
      case 'print':
      case 'println':
        var text = '';
        if (e.args.isNotEmpty) {
          final extra = e.args.length > 1 ? a[1] : null;
          text = _printText(e.args[0], a[0], extra, line);
        }
        for (final u in text.codeUnits) {
          _lcdSend(pins, u & 0xFF, true);
        }
        return text.length;
      case 'write':
        _lcdSend(pins, _int(a[0], line) & 0xFF, true);
        return 1;
      default:
        return 0; // scrolling and custom characters are accepted, ignored
    }
  }

  dynamic _method(MethodE e) {
    final line = e.line;
    if (e.target is VarRef && program.lcds.containsKey((e.target as VarRef).name)) {
      return _lcdMethod((e.target as VarRef).name, e);
    }
    if (e.isSerial) {
      switch (e.name) {
        case 'begin':
        case 'end':
        case 'flush':
        case 'setTimeout':
          _acc += 10000;
          return 0;
        case 'print':
        case 'println':
          var text = '';
          if (e.args.isNotEmpty) {
            final v = _eval(e.args[0]);
            final extra = e.args.length > 1 ? _eval(e.args[1]) : null;
            text = _printText(e.args[0], v, extra, line);
          }
          if (e.name == 'println') text += '\n';
          io.serialWrite(text);
          _acc += costSerial;
          return text.length;
        case 'write':
          final v = _eval(e.args[0]);
          io.serialWrite(v is String ? v : String.fromCharCode(_int(v, line) & 0xFF));
          _acc += costSerial;
          return 1;
        case 'available':
          return io.serialAvailable();
        case 'read':
          return io.serialRead();
        case 'peek':
          return io.serialPeek();
        case 'parseInt':
          return _parseNumber(false);
        case 'parseFloat':
          return _parseNumber(true);
        case 'readString':
          final sb = StringBuffer();
          while (io.serialAvailable() > 0) {
            sb.writeCharCode(io.serialRead());
          }
          return sb.toString();
        case 'readStringUntil':
          final stop = _int(_eval(e.args[0]), line);
          final sb = StringBuffer();
          while (io.serialAvailable() > 0) {
            final c = io.serialRead();
            if (c == stop) break;
            sb.writeCharCode(c);
          }
          return sb.toString();
      }
      throw McuRuntimeError(line, 'Serial.${e.name}() is not supported');
    }

    // String methods.
    final target = _eval(e.target);
    if (target is! String) {
      throw McuRuntimeError(line, '${e.name}() works on a String');
    }
    final a = [for (final x in e.args) _eval(x)];
    dynamic mutate(String nv) {
      _store(e.target, nv, line);
      return 0;
    }

    switch (e.name) {
      case 'length':
        return target.length;
      case 'isEmpty':
        return target.isEmpty ? 1 : 0;
      case 'charAt':
        final i = _int(a[0], line);
        return i < 0 || i >= target.length ? 0 : target.codeUnitAt(i);
      case 'substring':
        final from = _int(a[0], line).clamp(0, target.length).toInt();
        final to = a.length > 1 ? _int(a[1], line).clamp(from, target.length).toInt() : target.length;
        return target.substring(from, to);
      case 'toInt':
        final m = RegExp(r'^\s*[-+]?\d+').firstMatch(target);
        return m == null ? 0 : int.parse(m.group(0)!.trim().replaceFirst('+', ''));
      case 'toFloat':
        final m = RegExp(r'^\s*[-+]?\d*\.?\d+').firstMatch(target);
        return m == null ? 0.0 : double.parse(m.group(0)!.trim());
      case 'indexOf':
        final needle = a[0] is String ? a[0] as String : String.fromCharCode(_int(a[0], line));
        return target.indexOf(needle, a.length > 1 ? _int(a[1], line).clamp(0, target.length).toInt() : 0);
      case 'lastIndexOf':
        final needle = a[0] is String ? a[0] as String : String.fromCharCode(_int(a[0], line));
        return target.lastIndexOf(needle);
      case 'equals':
        return target == _str(a[0]) ? 1 : 0;
      case 'equalsIgnoreCase':
        return target.toLowerCase() == _str(a[0]).toLowerCase() ? 1 : 0;
      case 'startsWith':
        return target.startsWith(_str(a[0])) ? 1 : 0;
      case 'endsWith':
        return target.endsWith(_str(a[0])) ? 1 : 0;
      case 'toUpperCase':
        return mutate(target.toUpperCase());
      case 'toLowerCase':
        return mutate(target.toLowerCase());
      case 'trim':
        return mutate(target.trim());
      case 'concat':
        return mutate(target + _str(a[0]));
      case 'replace':
        return mutate(target.replaceAll(_str(a[0]), _str(a[1])));
      case 'remove':
        final from = _int(a[0], line).clamp(0, target.length).toInt();
        final to = a.length > 1 ? (from + _int(a[1], line)).clamp(from, target.length).toInt() : target.length;
        return mutate(target.replaceRange(from, to, ''));
    }
    throw McuRuntimeError(line, 'unknown method ${e.name}()');
  }

  dynamic _parseNumber(bool isFloat) {
    final sb = StringBuffer();
    // Skip anything that cannot start a number.
    while (io.serialAvailable() > 0) {
      final c = io.serialPeek();
      if ((c >= 48 && c <= 57) || c == 45 || (isFloat && c == 46)) break;
      io.serialRead();
    }
    while (io.serialAvailable() > 0) {
      final c = io.serialPeek();
      final ok = (c >= 48 && c <= 57) || (sb.isEmpty && c == 45) || (isFloat && c == 46);
      if (!ok) break;
      sb.writeCharCode(io.serialRead());
    }
    final text = sb.toString();
    if (isFloat) return double.tryParse(text) ?? 0.0;
    return int.tryParse(text) ?? 0;
  }
}
