import 'lesson_models.dart';

/// A 9 V battery driving a resistor, written directly as board JSON.
///
/// Grid geometry (cell = 20 px): the source is rotated to stand upright with
/// "+" on top, the resistor stands on the right, and a ground symbol hangs
/// under the battery's "−" pin. Wires are routed by the canvas.
Map<String, dynamic> ohmsLawCircuit({double volts = 9.0, double ohms = 3000.0}) {
  return {
    'format': 'voltsim-circuit',
    'version': 1,
    'nextId': 6,
    'components': [
      {
        'id': 'c0',
        'type': 'DC voltage source',
        'x': 8.0,
        'y': 10.0,
        'rotation': 1,
        'label': 'V1',
        'params': {'volts': volts},
      },
      {
        'id': 'c1',
        'type': 'Resistor',
        'x': 22.0,
        'y': 10.0,
        'rotation': 1,
        'label': 'R1',
        'params': {'ohms': ohms},
      },
      {
        'id': 'c2',
        'type': 'Ground',
        'x': 10.0,
        'y': 16.0,
        'rotation': 0,
        'label': 'GND1',
        'params': <String, dynamic>{},
      },
    ],
    'wires': [
      {
        'id': 'w3',
        'from': {'component': 'c0', 'pin': 0},
        'to': {'component': 'c1', 'pin': 0},
      },
      {
        'id': 'w4',
        'from': {'component': 'c1', 'pin': 1},
        'to': {'component': 'c0', 'pin': 1},
      },
      {
        'id': 'w5',
        'from': {'component': 'c0', 'pin': 1},
        'to': {'component': 'c2', 'pin': 0},
      },
    ],
  };
}

const _readI = ReadoutSpec(
  kind: ReadoutKind.current,
  component: 'R1',
  label: 'I',
);
const _readV = ReadoutSpec(
  kind: ReadoutKind.voltage,
  component: 'R1',
  label: 'V(R)',
);

const _adjustR = AdjustSpec(
  component: 'R1',
  param: 'ohms',
  label: 'R',
  min: 1000,
  max: 10000,
  step: 1000,
  unit: 'Ω',
  initial: 3000,
);
const _adjustV = AdjustSpec(
  component: 'V1',
  param: 'volts',
  label: 'V',
  min: 1,
  max: 12,
  step: 1,
  unit: 'V',
  initial: 9,
);

/// The demo lesson shown on the Learn tab (and in the dev session). It
/// mirrors the lesson-player design: intro, multiple choice, fill in the
/// blank, multi-select, a free-play VoltSim window and a recap.
Lesson buildDemoLesson() {
  WindowSpec window({
    List<AdjustSpec> adjust = const [],
    List<ReadoutSpec> readouts = const [_readI, _readV],
    double volts = 9,
    double ohms = 3000,
  }) => WindowSpec(
    circuit: ohmsLawCircuit(volts: volts, ohms: ohms),
    adjust: adjust,
    readouts: readouts,
  );

  return Lesson(
    title: "Ohm's law",
    path: 'Basics',
    order: 2,
    xp: 10,
    published: true,
    steps: [
      LessonStep(
        type: StepType.intro,
        title: 'Intro',
        body: [
          'This is a live circuit. Wires change colour with voltage and the '
              'dots show current flowing.',
          'Pinch and drag to look around, or tap the window to open it in '
              '**VoltSim**. In this lesson you’ll see how **Ohm’s law** '
              'connects voltage, current and resistance.',
        ],
        window: window(),
      ),
      LessonStep(
        type: StepType.multipleChoice,
        title: 'Doubling R',
        prompt:
            'If the resistance doubles and the voltage stays the same, the '
            'current…',
        options: ['doubles', 'halves'],
        correct: [1],
        explanation: 'I = V ÷ R, so doubling R halves I.',
        hint: 'Change R with the + button and watch I.',
        window: window(adjust: [_adjustR]),
      ),
      LessonStep(
        type: StepType.fillBlank,
        title: 'Find the current',
        prompt: 'Use Ohm’s law to find the current.',
        lines: ['I = V ÷ R', 'I = 9 V ÷ 3 kΩ', 'I = {{blank}} mA'],
        tokens: ['3', '9', '27'],
        answer: '3',
        explanation: '9 V ÷ 3 kΩ = 3 mA.',
        hint: 'Volts divided by kilo-ohms gives milliamps.',
        window: window(readouts: const [_readV]),
      ),
      LessonStep(
        type: StepType.multiSelect,
        title: 'Which 2 quantities',
        prompt: 'Which 2 quantities does Ohm’s law use to find the current?',
        formula: 'V = I × R\nI = V ÷ R',
        instruction: 'Select all correct answers.',
        options: ['voltage', 'resistance', 'wire colour'],
        correct: [0, 1],
        explanation:
            'Current is voltage divided by resistance. Wire colour is only a '
            'display aid in VoltSim.',
      ),
      LessonStep(
        type: StepType.voltsim,
        title: 'Try it live',
        prompt:
            'Change **V** and **R** and watch the current respond. Tap the '
            'window to open the full simulator.',
        window: window(adjust: [_adjustV, _adjustR]),
      ),
      LessonStep(
        type: StepType.recap,
        title: 'Your toolkit so far',
        subtitle: 'Three things you can now do',
        formula: 'V = I × R',
        items: [
          const RecapItem(
            title: 'Predict current',
            body: 'Divide voltage by resistance.',
            action: 'Try it',
          ),
          const RecapItem(
            title: 'Spot the trade-off',
            body: 'More resistance, less current.',
            action: 'Try it',
          ),
          const RecapItem(
            title: 'Test it live',
            body: 'Open any circuit in VoltSim.',
            action: 'Open',
          ),
        ],
        upNext: 'Voltage divider',
      ),
    ],
  );
}
