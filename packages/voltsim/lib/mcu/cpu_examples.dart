/// Starter programs for the VS8 microprocessor.
library;

import 'mcu_examples.dart' show McuExample;

const String kCpuHello = '''; Print a message, one character at a time.
; OUT 0 sends a character to the serial monitor.
        OUT 0, 'H'
        OUT 0, 'i'
        OUT 0, '!'
        OUT 0, 10         ; new line
        HLT
''';

const List<McuExample> kCpuExamples = [
  McuExample('Hello', 'Print text on the serial monitor.', kCpuHello),
  McuExample(
    'Count to 10',
    'A loop that prints 1 to 10 as numbers.',
    '''; Count from 1 to 10. OUT 1 prints a number and a new line.
        LDI A, 1
loop:   OUT 1, A
        WAIT 200          ; wait 200 ms
        INC A
        CMP A, 11
        JNZ loop
        HLT
''',
  ),
  McuExample(
    'Memory test (needs RAM)',
    'Writes 0-9 into the RAM chip on the bus, reads them back, prints them.',
    '''; Wire a "RAM 256x8 (bus)" part: A0-A7, D0-D7, RD and WR to the CPU.
; Tie nothing else. The CPU writes 0..9 to addresses 0..9, then reads back.
        LDI X, 0
write:  ST  [X], X        ; memory[X] = X
        INC X
        CMP X, 10
        JNZ write

        LDI X, 0
read:   LD  A, [X]
        OUT 1, A
        INC X
        CMP X, 10
        JNZ read
        HLT
''',
  ),
  McuExample(
    'Bus LEDs (memory mapped)',
    'Writes a counter to address 0x80: connect LEDs through a latch there.',
    '''; The CPU writes to address 0x80 on the bus. Decode A7 with RD/WR and a
; register (or the RAM chip) to show the value on LEDs.
        LDI B, 0
again:  ST  [0x80], B
        WAIT 250
        INC B
        JMP again
''',
  ),
  McuExample(
    'Echo (serial in)',
    'Type into the serial monitor; the CPU echoes it back.',
    '''; IN A, 2 = how many typed bytes are waiting. IN A, 0 = next byte.
idle:   IN  A, 2
        CMP A, 0
        JZ  idle
        IN  A, 0
        OUT 0, A
        JMP idle
''',
  ),
];
