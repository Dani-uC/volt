import 'logic.dart';

/// Thrown when a circuit never settles at one instant (for example a ring
/// of an odd number of zero-delay inverters).
class OscillationError extends StateError {
  OscillationError(super.message);
}

enum DriveStrength { strong, weak }

/// One output pin driving a net.
class Driver {
  Driver(this.net, this.strength, {this.isAnalogSense = false});

  final int net;
  final DriveStrength strength;

  /// True for the driver that mirrors an analog voltage onto this net
  /// (see the mixed-signal bridge). It is a weak driver, and it is left out
  /// when asking what the digital side itself is driving ([driveOf]).
  final bool isAnalogSense;

  /// Value currently placed on the net.
  Logic current = Logic.z;

  /// Last value queued for this driver (used to drop redundant events).
  Logic scheduled = Logic.z;
}

/// A logic part. Pins are net ids (-1 means the pin is unconnected).
abstract class DigitalElement {
  DigitalElement(this.label, this.pins, this.params);

  final String label;
  final List<int> pins;
  final Map<String, dynamic> params;

  late DigitalCircuit circuit;
  final Map<int, Driver> drivers = {};

  /// Pins this element reads. The element is re-evaluated whenever one of
  /// their nets changes.
  List<int> get inputPins;

  /// Pins this element drives.
  List<int> get outputPins;

  DriveStrength get strength => DriveStrength.strong;

  /// Propagation delay in nanoseconds ("delayNs" parameter).
  int get delayNs {
    final v = params['delayNs'];
    if (v is num && v.isFinite && v >= 0) return v.round();
    return 1;
  }

  /// Called once at t = 0 after every element is attached.
  void start() => evaluate();

  /// React to an input change.
  void evaluate();

  // ---- helpers for subclasses -------------------------------------------

  Logic read(int pin) {
    final net = pins[pin];
    return net < 0 ? Logic.z : circuit.netValue(net);
  }

  /// Read as a logic input: floating reads as unknown.
  Logic readIn(int pin) => read(pin).asInput;

  /// Read a control pin that defaults to [fallback] when nothing drives it.
  Logic readOr(int pin, Logic fallback) {
    final v = read(pin);
    return v == Logic.z ? fallback : v;
  }

  void drive(int pin, Logic value, {int? delay}) {
    final d = drivers[pin];
    if (d == null) return;
    circuit.scheduleDrive(d, value, delay ?? delayNs);
  }

  /// Value of a bus made of [bitPins] (LSB first), or -1 if any bit is
  /// unknown or floating.
  int readBus(List<int> bitPins) {
    var value = 0;
    for (var i = 0; i < bitPins.length; i++) {
      final b = readIn(bitPins[i]);
      if (!b.isKnown) return -1;
      if (b == Logic.one) value |= 1 << i;
    }
    return value;
  }

  void driveBus(List<int> bitPins, int value, {int? delay}) {
    for (var i = 0; i < bitPins.length; i++) {
      drive(bitPins[i], logicOf(((value >> i) & 1) == 1), delay: delay);
    }
  }

  void driveBusUnknown(List<int> bitPins, {int? delay}) {
    for (final p in bitPins) {
      drive(p, Logic.x, delay: delay);
    }
  }
}

class _Event {
  _Event(this.time, this.seq, this.action);
  final int time;
  final int seq;
  final void Function() action;
}

/// Minimal binary min-heap ordered by (time, seq).
class _EventHeap {
  final List<_Event> _a = [];

  bool get isEmpty => _a.isEmpty;
  bool get isNotEmpty => _a.isNotEmpty;
  _Event get first => _a.first;

  bool _less(_Event x, _Event y) =>
      x.time != y.time ? x.time < y.time : x.seq < y.seq;

  void add(_Event e) {
    _a.add(e);
    var i = _a.length - 1;
    while (i > 0) {
      final p = (i - 1) >> 1;
      if (!_less(_a[i], _a[p])) break;
      final t = _a[i];
      _a[i] = _a[p];
      _a[p] = t;
      i = p;
    }
  }

  _Event removeFirst() {
    final top = _a.first;
    final last = _a.removeLast();
    if (_a.isNotEmpty) {
      _a[0] = last;
      var i = 0;
      while (true) {
        final l = 2 * i + 1, r = l + 1;
        var m = i;
        if (l < _a.length && _less(_a[l], _a[m])) m = l;
        if (r < _a.length && _less(_a[r], _a[m])) m = r;
        if (m == i) break;
        final t = _a[i];
        _a[i] = _a[m];
        _a[m] = t;
        i = m;
      }
    }
    return top;
  }
}

typedef NetChangeCallback = void Function(int net, Logic value, int timeNs);

/// Event-driven logic simulator.
///
/// Time is an integer number of nanoseconds. All events that share one
/// timestamp are applied together (one "delta round"), then every element
/// whose inputs changed is evaluated once; any zero-delay results land in
/// the next round of the same instant. That removes ordering races between
/// signals that change at the same moment.
class DigitalCircuit {
  DigitalCircuit({required this.netCount, required this.elements})
    : _value = List<Logic>.filled(netCount, Logic.z),
      _drivers = List.generate(netCount, (_) => <Driver>[]),
      _readers = List.generate(netCount, (_) => <DigitalElement>[]) {
    for (final e in elements) {
      e.circuit = this;
      for (final pin in e.outputPins) {
        final net = e.pins[pin];
        if (net < 0 || net >= netCount) continue;
        final d = Driver(net, e.strength);
        e.drivers[pin] = d;
        _drivers[net].add(d);
      }
      for (final pin in e.inputPins) {
        final net = e.pins[pin];
        if (net < 0 || net >= netCount) continue;
        if (!_readers[net].contains(e)) _readers[net].add(e);
      }
    }
  }

  final int netCount;
  final List<DigitalElement> elements;

  final List<Logic> _value;
  final List<List<Driver>> _drivers;
  final List<List<DigitalElement>> _readers;
  final _EventHeap _queue = _EventHeap();
  final Set<DigitalElement> _dirty = <DigitalElement>{};

  int _seq = 0;
  bool _started = false;

  /// Current simulation time in nanoseconds.
  int timeNs = 0;

  /// Maximum delta rounds at one instant before declaring oscillation.
  int maxDeltaRounds = 1000;

  /// Called whenever a net's resolved value changes.
  NetChangeCallback? onNetChange;

  /// Set by the mixed-signal host: the analog voltage on a digital net, or
  /// null when the net has no analog side (a microcontroller's ADC uses it).
  double? Function(int net)? analogVoltage;

  /// Logic supply / ADC reference voltage of the mixed circuit.
  double analogRefVolts = 5.0;

  Logic netValue(int net) => _value[net];

  /// Adds a weak driver that carries an analog voltage (already converted
  /// to a logic level) onto [net]. Call before the simulation starts.
  Driver addAnalogSenseDriver(int net) {
    final d = Driver(net, DriveStrength.weak, isAnalogSense: true);
    _drivers[net].add(d);
    return d;
  }

  /// Queue a new level for an analog-sense [driver]. It lands at the
  /// current simulation time, on the next [advanceTo].
  void setAnalogSense(Driver driver, Logic level) {
    scheduleDrive(driver, level, 0);
  }

  /// What the digital parts themselves put on [net], ignoring analog-sense
  /// drivers: the resolved strong value, else the resolved weak value (a
  /// pull-up or pull-down), else [Logic.z]. [strong] says which tier won.
  ({Logic value, bool strong}) driveOf(int net) {
    var strong = Logic.z;
    var weak = Logic.z;
    for (final d in _drivers[net]) {
      if (d.isAnalogSense) continue;
      if (d.strength == DriveStrength.strong) {
        strong = resolveLogic(strong, d.current);
      } else {
        weak = resolveLogic(weak, d.current);
      }
    }
    return strong != Logic.z
        ? (value: strong, strong: true)
        : (value: weak, strong: false);
  }

  /// Time of the next queued event, or null when the circuit is idle.
  int? get nextEventTimeNs => _queue.isEmpty ? null : _queue.first.time;

  // ---- scheduling -----------------------------------------------------

  void _push(int time, void Function() action) {
    _queue.add(_Event(time, _seq++, action));
  }

  /// Run [action] [delayNs] from now (used by self-timed parts like clocks).
  void scheduleCall(int delayNs, void Function() action) {
    _push(timeNs + (delayNs < 0 ? 0 : delayNs), action);
  }

  void scheduleDrive(Driver d, Logic value, int delayNs) {
    if (d.scheduled == value) return;
    d.scheduled = value;
    _push(timeNs + (delayNs < 0 ? 0 : delayNs), () => _applyDrive(d, value));
  }

  void _applyDrive(Driver d, Logic value) {
    d.current = value;
    final resolved = _resolve(d.net);
    if (resolved == _value[d.net]) return;
    _value[d.net] = resolved;
    onNetChange?.call(d.net, resolved, timeNs);
    _dirty.addAll(_readers[d.net]);
  }

  /// Strong drivers win; weak drivers (pull-ups/downs) only matter when no
  /// strong driver is active.
  Logic _resolve(int net) {
    var strong = Logic.z;
    var weak = Logic.z;
    for (final d in _drivers[net]) {
      if (d.strength == DriveStrength.strong) {
        strong = resolveLogic(strong, d.current);
      } else {
        weak = resolveLogic(weak, d.current);
      }
    }
    return strong != Logic.z ? strong : weak;
  }

  // ---- running --------------------------------------------------------

  /// Initialise: evaluate every element once at t = 0.
  void start() {
    if (_started) return;
    _started = true;
    for (final e in elements) {
      e.start();
    }
    // Net values at t = 0 are reported as unresolved until drivers apply.
    if (onNetChange != null) {
      for (var n = 0; n < netCount; n++) {
        onNetChange!(n, _value[n], timeNs);
      }
    }
  }

  void _runInstant(int t) {
    timeNs = t;
    var rounds = 0;
    while (_queue.isNotEmpty && _queue.first.time == t) {
      if (++rounds > maxDeltaRounds) {
        throw OscillationError(
          'Circuit does not settle: still changing after $maxDeltaRounds '
          'zero-delay rounds at t = $t ns. Look for a feedback loop with no '
          'delay (give a gate in the loop a delay of at least 1 ns).',
        );
      }
      final batch = <_Event>[];
      while (_queue.isNotEmpty && _queue.first.time == t) {
        batch.add(_queue.removeFirst());
      }
      for (final e in batch) {
        e.action();
      }
      if (_dirty.isNotEmpty) {
        final todo = _dirty.toList();
        _dirty.clear();
        for (final e in todo) {
          e.evaluate();
        }
      }
    }
  }

  /// Process every event up to and including [targetNs]. Returns the time
  /// actually reached, which is less than [targetNs] only when
  /// [maxInstants] distinct timestamps were processed first (a work cap so
  /// a very fast clock cannot freeze the UI).
  int advanceTo(int targetNs, {int maxInstants = 1 << 30}) {
    start();
    var instants = 0;
    while (_queue.isNotEmpty && _queue.first.time <= targetNs) {
      if (instants++ >= maxInstants) return timeNs;
      _runInstant(_queue.first.time);
    }
    if (targetNs > timeNs) timeNs = targetNs;
    return timeNs;
  }

  /// Process the next timestamp that has events. Returns false if idle.
  bool stepToNextEvent() {
    start();
    if (_queue.isEmpty) return false;
    _runInstant(_queue.first.time);
    return true;
  }
}
