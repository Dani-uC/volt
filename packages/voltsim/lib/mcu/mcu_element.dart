import '../digitalSim/engine/digital_circuit.dart';
import '../digitalSim/engine/logic.dart';
import 'mcu_lang.dart';
import 'mcu_runtime.dart';
import 'mcu_serial.dart';

/// Pins of the Arduino-style board, in part order:
/// D0-D13 (0-13), A0-A5 (14-19), 5V (20), GND (21).
const int kMcuPinCount = 22;
const int kMcuFirstAnalog = 14;
const int kMcuPin5V = 20;
const int kMcuPinGnd = 21;

List<String> mcuPinNames() => [
  for (var i = 0; i < 14; i++) 'D$i',
  for (var i = 0; i < 6; i++) 'A$i',
  '5V',
  'GND',
];

/// The simulated microcontroller: runs the sketch in its "code" parameter.
///
/// Pins drive the net strongly as outputs and float (high impedance) as
/// inputs, so the mixed-signal bridge turns them into real voltages for the
/// analog parts and reads the analog parts' voltages back (analogRead).
class McuElement extends DigitalElement implements McuIo, McuSerialDevice {
  McuElement(super.label, super.pins, super.params) {
    final code = params['code'];
    final result = compileSketch(code is String ? code : '');
    if (result.ok) {
      _interp = McuInterpreter(result.program!, this);
    } else {
      final lines = result.errors.map((d) => d.toString()).join('\n');
      _pendingError = 'Compile error\n$lines';
    }
  }

  McuInterpreter? _interp;
  Iterator<int>? _iter;
  bool _halted = false;
  String? _pendingError;

  final List<int> _mode = List<int>.filled(20, 0);
  final List<int> _latch = List<int>.filled(20, 0);
  final List<int> _pwmGen = List<int>.filled(20, 0);

  final StringBuffer _out = StringBuffer();
  final List<int> _rx = [];

  static const int _pwmPeriodNs = 2040000; // ~490 Hz like an Uno

  @override
  List<int> get inputPins => const [];

  @override
  List<int> get outputPins => [for (var i = 0; i < kMcuPinCount; i++) i];

  @override
  void evaluate() {}

  @override
  void start() {
    drive(kMcuPin5V, Logic.one, delay: 0);
    drive(kMcuPinGnd, Logic.zero, delay: 0);
    if (_interp == null) return;
    // The chip boots a microsecond in, after the rest of the circuit settles.
    circuit.scheduleCall(1000, _resume);
  }

  void _resume() {
    if (_halted) return;
    try {
      final it = _iter ??= _interp!.run().iterator;
      if (it.moveNext()) {
        final wait = it.current;
        circuit.scheduleCall(wait < 1 ? 1 : wait, _resume);
      } else {
        _halted = true;
      }
    } on McuRuntimeError catch (e) {
      _halted = true;
      _pendingError = 'Runtime error, $e\nThe MCU has stopped.';
    } catch (e) {
      _halted = true;
      _pendingError = 'The MCU stopped: $e';
    }
  }

  // ---- text in and out ------------------------------------------------------

  /// Serial text printed since the last call.
  String drainSerial() {
    if (_out.isEmpty) return '';
    final s = _out.toString();
    _out.clear();
    return s;
  }

  /// A compile or runtime error, reported once.
  String? takeError() {
    final e = _pendingError;
    _pendingError = null;
    return e;
  }

  /// Text typed into the serial monitor.
  void receive(String text) {
    for (final c in text.codeUnits) {
      if (_rx.length < 256) _rx.add(c & 0xFF);
    }
  }

  @override
  void serialWrite(String text) {
    if (_out.length < 20000) _out.write(text);
  }

  @override
  int serialAvailable() => _rx.length;

  @override
  int serialRead() => _rx.isEmpty ? -1 : _rx.removeAt(0);

  @override
  int serialPeek() => _rx.isEmpty ? -1 : _rx.first;

  // ---- pins ------------------------------------------------------------------

  @override
  int get nowNs => circuit.timeNs;

  Logic _levelOfLatch(int pin) => _latch[pin] != 0 ? Logic.one : Logic.zero;

  @override
  void pinMode(int pin, int mode, int delayNs) {
    _pwmGen[pin]++;
    _mode[pin] = mode;
    if (mode == 1) {
      drive(pin, _levelOfLatch(pin), delay: delayNs);
    } else {
      // Inputs float; INPUT_PULLUP is applied when the pin is read.
      drive(pin, Logic.z, delay: delayNs);
    }
  }

  @override
  void digitalWrite(int pin, int value, int delayNs) {
    _pwmGen[pin]++;
    _latch[pin] = value;
    if (_mode[pin] == 1) {
      drive(pin, _levelOfLatch(pin), delay: delayNs);
    } else if (_mode[pin] != 2) {
      // Writing HIGH to an input turns its pull-up on (as on the real chip).
      _mode[pin] = value != 0 ? 3 : 0;
    }
  }

  @override
  int digitalRead(int pin) {
    final v = read(pin);
    if (v == Logic.one) return 1;
    if (v == Logic.zero) return 0;
    if (_mode[pin] == 1) return _latch[pin];
    return (_mode[pin] == 2 || _mode[pin] == 3) ? 1 : 0;
  }

  @override
  int analogRead(int pin) {
    final net = pins[pin];
    if (net < 0) return 0;
    final volts = circuit.analogVoltage?.call(net);
    if (volts != null) {
      final ref = circuit.analogRefVolts;
      return (volts / ref * 1023).round().clamp(0, 1023).toInt();
    }
    final v = read(pin);
    return v == Logic.one ? 1023 : 0;
  }

  @override
  void analogWrite(int pin, int duty, int delayNs) {
    _pwmGen[pin]++;
    _mode[pin] = 1;
    if (duty <= 0) {
      _latch[pin] = 0;
      drive(pin, Logic.zero, delay: delayNs);
    } else if (duty >= 255) {
      _latch[pin] = 1;
      drive(pin, Logic.one, delay: delayNs);
    } else {
      final high = (_pwmPeriodNs * duty / 255).round();
      _startWave(pin, _pwmPeriodNs, high, delayNs);
    }
  }

  @override
  void tone(int pin, int hz, int durationMs, int delayNs) {
    if (hz <= 0) {
      noTone(pin, delayNs);
      return;
    }
    _mode[pin] = 1;
    final period = (1e9 / hz).round().clamp(2000, 1 << 40).toInt();
    _startWave(pin, period, period ~/ 2, delayNs);
    if (durationMs > 0) {
      final gen = _pwmGen[pin];
      circuit.scheduleCall(delayNs + durationMs * 1000000, () {
        if (_pwmGen[pin] != gen) return;
        _pwmGen[pin]++;
        drive(pin, Logic.zero, delay: 0);
      });
    }
  }

  @override
  void noTone(int pin, int delayNs) {
    _pwmGen[pin]++;
    if (_mode[pin] == 1) drive(pin, Logic.zero, delay: delayNs);
  }

  void _startWave(int pin, int periodNs, int highNs, int delayNs) {
    final gen = ++_pwmGen[pin];
    circuit.scheduleCall(delayNs, () => _wave(pin, gen, periodNs, highNs));
  }

  void _wave(int pin, int gen, int periodNs, int highNs) {
    if (_pwmGen[pin] != gen) return;
    drive(pin, Logic.one, delay: 0);
    circuit.scheduleCall(highNs, () {
      if (_pwmGen[pin] == gen) drive(pin, Logic.zero, delay: 0);
    });
    circuit.scheduleCall(periodNs, () => _wave(pin, gen, periodNs, highNs));
  }
}
