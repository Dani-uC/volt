import '../../mcu/cpu_element.dart' show cpuOutputNames;
import '../../mcu/cpu_examples.dart' show kCpuHello;
import '../../mcu/mcu_element.dart' show mcuPinNames;
import '../../mcu/mcu_examples.dart' show kMcuStarterSketch;

/// Single source of truth for every digital part: its display name, engine
/// type, pin names and which pins are inputs or outputs.
///
/// Pin order is always `inputs` then `outputs`. The engine, the palette and
/// the netlist builder all derive from this table, so they cannot drift.
class DigitalPartInfo {
  const DigitalPartInfo(
    this.type,
    this.engineType,
    this.category,
    this.inputs,
    this.outputs, {
    this.params = const {},
  });

  /// Display name shown in the parts drawer, e.g. "AND (2-input)".
  final String type;

  /// Key used by the engine factory, e.g. `dgAnd`.
  final String engineType;
  final String category;
  final List<String> inputs;
  final List<String> outputs;
  final Map<String, dynamic> params;

  List<String> get pinNames => [...inputs, ...outputs];
  int get pinCount => inputs.length + outputs.length;
  bool isOutputPin(int index) => index >= inputs.length;
}

const String kCatInputs = 'Inputs & Sources';
const String kCatOutputs = 'Outputs & Displays';
const String kCatGates = 'Logic Gates';
const String kCatComb = 'Combinational';
const String kCatSeq = 'Flip-Flops & Latches';
const String kCatRegs = 'Registers & Counters';
const String kCatMem = 'Memory';
const String kCatMisc = 'Timing & Misc';

/// Mixed-signal only: never shown in the Digital mode palette.
const String kCatMcu = 'Microcontrollers';

const List<String> kDigitalCategoryOrder = [
  kCatInputs,
  kCatOutputs,
  kCatGates,
  kCatComb,
  kCatSeq,
  kCatRegs,
  kCatMem,
  kCatMisc,
];

List<String> _bits(String prefix, int n) => [
  for (var i = 0; i < n; i++) '$prefix$i',
];

List<String> _abc(int n) => ['A', 'B', 'C', 'D'].sublist(0, n);

final List<DigitalPartInfo> kDigitalParts = _buildParts();

List<DigitalPartInfo> _buildParts() {
  final parts = <DigitalPartInfo>[
    // ---- inputs & sources ------------------------------------------
    const DigitalPartInfo(
      'Toggle switch',
      'dgToggle',
      kCatInputs,
      [],
      ['Y'],
      params: {'value': 0},
    ),
    const DigitalPartInfo(
      '4-bit input (0-15)',
      'dgInput4',
      kCatInputs,
      [],
      ['D0', 'D1', 'D2', 'D3'],
      params: {'value': 0},
    ),
    const DigitalPartInfo(
      'Clock',
      'dgClock',
      kCatInputs,
      [],
      ['Y'],
      params: {'frequencyHz': 1.0, 'dutyPercent': 50.0},
    ),
    const DigitalPartInfo('Constant 0', 'dgConst0', kCatInputs, [], ['Y']),
    const DigitalPartInfo('Constant 1', 'dgConst1', kCatInputs, [], ['Y']),
    const DigitalPartInfo('Pull-up', 'dgPullUp', kCatInputs, [], ['Y']),
    const DigitalPartInfo('Pull-down', 'dgPullDown', kCatInputs, [], ['Y']),

    // ---- outputs ---------------------------------------------------
    const DigitalPartInfo('LED', 'dgLed', kCatOutputs, ['A'], []),
    DigitalPartInfo('Seven-segment display', 'dgSevenSeg', kCatOutputs, [
      'a',
      'b',
      'c',
      'd',
      'e',
      'f',
      'g',
      'dp',
    ], const []),
    DigitalPartInfo(
      'Hex display',
      'dgHexDisplay',
      kCatOutputs,
      _bits('D', 4),
      const [],
    ),

    // ---- gates (2, 3 and 4 inputs) ---------------------------------
    for (final g in const [
      ['AND', 'dgAnd'],
      ['OR', 'dgOr'],
      ['NAND', 'dgNand'],
      ['NOR', 'dgNor'],
      ['XOR', 'dgXor'],
      ['XNOR', 'dgXnor'],
    ])
      for (final n in const [2, 3, 4])
        DigitalPartInfo(
          '${g[0]} ($n-input)',
          g[1],
          kCatGates,
          _abc(n),
          const ['Y'],
          params: const {'delayNs': 1},
        ),
    const DigitalPartInfo(
      'NOT',
      'dgNot',
      kCatGates,
      ['A'],
      ['Y'],
      params: {'delayNs': 1},
    ),
    const DigitalPartInfo(
      'Buffer',
      'dgBuffer',
      kCatGates,
      ['A'],
      ['Y'],
      params: {'delayNs': 1},
    ),
    const DigitalPartInfo(
      'Tri-state buffer',
      'dgTristate',
      kCatGates,
      ['A', 'EN'],
      ['Y'],
      params: {'delayNs': 1},
    ),

    // ---- combinational ---------------------------------------------
    const DigitalPartInfo(
      'Multiplexer 2:1',
      'dgMux2',
      kCatComb,
      ['D0', 'D1', 'S'],
      ['Y'],
      params: {'delayNs': 1},
    ),
    const DigitalPartInfo(
      'Multiplexer 4:1',
      'dgMux4',
      kCatComb,
      ['D0', 'D1', 'D2', 'D3', 'S0', 'S1'],
      ['Y'],
      params: {'delayNs': 1},
    ),
    const DigitalPartInfo(
      'Demultiplexer 1:2',
      'dgDemux2',
      kCatComb,
      ['D', 'S'],
      ['Y0', 'Y1'],
      params: {'delayNs': 1},
    ),
    const DigitalPartInfo(
      'Demultiplexer 1:4',
      'dgDemux4',
      kCatComb,
      ['D', 'S0', 'S1'],
      ['Y0', 'Y1', 'Y2', 'Y3'],
      params: {'delayNs': 1},
    ),
    const DigitalPartInfo(
      'Decoder 2-to-4',
      'dgDecoder2',
      kCatComb,
      ['A0', 'A1', 'EN'],
      ['Y0', 'Y1', 'Y2', 'Y3'],
      params: {'delayNs': 1},
    ),
    DigitalPartInfo(
      'Decoder 3-to-8',
      'dgDecoder3',
      kCatComb,
      ['A0', 'A1', 'A2', 'EN'],
      _bits('Y', 8),
      params: const {'delayNs': 1},
    ),
    const DigitalPartInfo(
      'Priority encoder 4-to-2',
      'dgEncoder4',
      kCatComb,
      ['I0', 'I1', 'I2', 'I3'],
      ['A0', 'A1', 'V'],
      params: {'delayNs': 1},
    ),
    const DigitalPartInfo(
      'Half adder',
      'dgHalfAdder',
      kCatComb,
      ['A', 'B'],
      ['S', 'C'],
      params: {'delayNs': 1},
    ),
    const DigitalPartInfo(
      'Full adder',
      'dgFullAdder',
      kCatComb,
      ['A', 'B', 'CIN'],
      ['S', 'COUT'],
      params: {'delayNs': 1},
    ),
    DigitalPartInfo(
      '4-bit adder',
      'dgAdder4',
      kCatComb,
      [..._bits('A', 4), ..._bits('B', 4), 'CIN'],
      [..._bits('S', 4), 'COUT'],
      params: const {'delayNs': 1},
    ),
    DigitalPartInfo(
      '4-bit comparator',
      'dgComparator4',
      kCatComb,
      [..._bits('A', 4), ..._bits('B', 4)],
      const ['LT', 'EQ', 'GT'],
      params: const {'delayNs': 1},
    ),
    DigitalPartInfo(
      'BCD to 7-segment',
      'dgBcd7Seg',
      kCatComb,
      _bits('D', 4),
      const ['a', 'b', 'c', 'd', 'e', 'f', 'g'],
      params: const {'delayNs': 1},
    ),

    // ---- latches & flip-flops --------------------------------------
    const DigitalPartInfo(
      'SR latch',
      'dgSrLatch',
      kCatSeq,
      ['S', 'R'],
      ['Q', 'QN'],
      params: {'delayNs': 1},
    ),
    const DigitalPartInfo(
      'D latch',
      'dgDLatch',
      kCatSeq,
      ['D', 'EN'],
      ['Q', 'QN'],
      params: {'delayNs': 1},
    ),
    const DigitalPartInfo(
      'D flip-flop',
      'dgDff',
      kCatSeq,
      ['D', 'CLK', 'PRE', 'CLR'],
      ['Q', 'QN'],
      params: {'delayNs': 1},
    ),
    const DigitalPartInfo(
      'JK flip-flop',
      'dgJkff',
      kCatSeq,
      ['J', 'K', 'CLK', 'PRE', 'CLR'],
      ['Q', 'QN'],
      params: {'delayNs': 1},
    ),
    const DigitalPartInfo(
      'T flip-flop',
      'dgTff',
      kCatSeq,
      ['T', 'CLK', 'CLR'],
      ['Q', 'QN'],
      params: {'delayNs': 1},
    ),

    // ---- registers & counters --------------------------------------
    DigitalPartInfo(
      '4-bit register',
      'dgRegister4',
      kCatRegs,
      [..._bits('D', 4), 'CLK', 'EN', 'CLR'],
      _bits('Q', 4),
      params: const {'delayNs': 1},
    ),
    DigitalPartInfo(
      '4-bit shift register',
      'dgShift4',
      kCatRegs,
      const ['SER', 'CLK', 'CLR'],
      _bits('Q', 4),
      params: const {'delayNs': 1},
    ),
    DigitalPartInfo(
      '4-bit counter',
      'dgCounter4',
      kCatRegs,
      const ['CLK', 'EN', 'CLR'],
      [..._bits('Q', 4), 'CO'],
      params: const {'modulus': 16, 'delayNs': 1},
    ),

    // ---- memory ----------------------------------------------------
    DigitalPartInfo(
      'Octal D latch (74HC573)',
      'dgLatch8',
      kCatRegs,
      [..._bits('D', 8), 'LE', 'OE'],
      _bits('Q', 8),
      params: const {'delayNs': 1},
    ),
    DigitalPartInfo(
      'Octal register (74HC574)',
      'dgRegister8',
      kCatRegs,
      [..._bits('D', 8), 'CLK', 'OE'],
      _bits('Q', 8),
      params: const {'delayNs': 1},
    ),
    DigitalPartInfo(
      '8-bit shift register (74HC595)',
      'dgShift595',
      kCatRegs,
      const ['SER', 'SRCLK', 'RCLK', 'SRCLR', 'OE'],
      [..._bits('Q', 8), 'Q7S'],
      params: const {'delayNs': 1},
    ),
    DigitalPartInfo(
      '8-bit counter',
      'dgCounter8',
      kCatRegs,
      const ['CLK', 'EN', 'CLR'],
      [..._bits('Q', 8), 'CO'],
      params: const {'delayNs': 1},
    ),
    DigitalPartInfo(
      'ROM 16x4',
      'dgRom16x4',
      kCatMem,
      _bits('A', 4),
      _bits('Y', 4),
      params: {'delayNs': 1, for (var i = 0; i < 16; i++) 'w$i': 0},
    ),
    DigitalPartInfo(
      'RAM 256x8 (bus)',
      'dgRam256x8',
      kCatMem,
      [..._bits('A', 8), 'WE', 'RD'],
      _bits('D', 8),
      params: const {},
    ),
    DigitalPartInfo(
      'RAM 16x4',
      'dgRam16x4',
      kCatMem,
      [..._bits('A', 4), ..._bits('D', 4), 'WE', 'CLK'],
      _bits('Q', 4),
      params: const {'delayNs': 1},
    ),

    // ---- microcontrollers (Mixed mode only) ------------------------
    DigitalPartInfo(
      'Arduino-style MCU',
      'dgMcu',
      kCatMcu,
      const [],
      mcuPinNames(),
      params: {'code': kMcuStarterSketch},
    ),

    DigitalPartInfo(
      'Keypad 4x4',
      'dgKeypad',
      kCatMcu,
      const ['C1', 'C2', 'C3', 'C4'],
      const ['R1', 'R2', 'R3', 'R4'],
      params: const {'value': 0},
    ),
    DigitalPartInfo(
      'LCD 16x4',
      'dgLcd16x4',
      kCatMcu,
      ['RS', 'E', ..._bits('D', 8)],
      const [],
    ),
    DigitalPartInfo(
      'VS8 microprocessor',
      'dgCpu',
      kCatMcu,
      const ['RST'],
      cpuOutputNames(),
      params: {'code': kCpuHello, 'clockHz': 10000.0},
    ),

    // ---- timing & misc ---------------------------------------------
    const DigitalPartInfo(
      'Delay element',
      'dgDelay',
      kCatMisc,
      ['A'],
      ['Y'],
      params: {'delayNs': 10},
    ),
  ];
  return parts;
}

final Map<String, DigitalPartInfo> kDigitalPartByEngineType = {
  for (final p in kDigitalParts) p.engineType: p,
};

/// Valid pin counts per engine type. Gates share one engine type across
/// their 2-, 3- and 4-input variants, so a type can allow several counts.
final Map<String, Set<int>> kPinCountsByEngineType = () {
  final result = <String, Set<int>>{};
  for (final p in kDigitalParts) {
    result.putIfAbsent(p.engineType, () => <int>{}).add(p.pinCount);
  }
  return result;
}();

/// Reference-designator prefix for a digital part (G1, FF1, SW1, ...).
String digitalReferencePrefix(String engineType) {
  switch (engineType) {
    case 'dgToggle':
      return 'SW';
    case 'dgInput4':
      return 'IN';
    case 'dgClock':
      return 'CK';
    case 'dgConst0':
    case 'dgConst1':
      return 'K';
    case 'dgPullUp':
      return 'PU';
    case 'dgPullDown':
      return 'PD';
    case 'dgLed':
      return 'LED';
    case 'dgSevenSeg':
    case 'dgHexDisplay':
      return 'DISP';
    case 'dgDelay':
      return 'DLY';
    case 'dgSrLatch':
    case 'dgDLatch':
    case 'dgDff':
    case 'dgJkff':
    case 'dgTff':
      return 'FF';
    case 'dgRegister4':
    case 'dgShift4':
    case 'dgLatch8':
    case 'dgRegister8':
    case 'dgShift595':
      return 'REG';
    case 'dgCounter8':
      return 'CNT';
    case 'dgCounter4':
      return 'CNT';
    case 'dgRom16x4':
    case 'dgRam16x4':
      return 'MEM';
    case 'dgMcu':
      return 'MCU';
    case 'dgCpu':
      return 'CPU';
    case 'dgRam256x8':
      return 'MEM';
    case 'dgKeypad':
      return 'KP';
    case 'dgLcd16x4':
      return 'LCD';
  }
  final info = kDigitalPartByEngineType[engineType];
  if (info != null && info.category == kCatGates) return 'G';
  return 'U';
}
