# Mixed mode: microcontroller and code editor (desktop only)

**Part:** Parts > "Mixed: Microcontrollers" > Arduino-style MCU. Pins: D0-D13,
A0-A5, 5V, GND. Wire LEDs, buttons, potentiometers or any analog or logic
part to it. The 5V and GND pins drive their nets; ground symbols still work
as the analog reference.

**Editor:** the `</>` button in the left bar (Ctrl+E / Cmd+E), or select the
MCU and press "Edit code". Typing only edits a draft. **Upload (Ctrl+U)**
compiles, writes the code into the MCU and restarts the simulation. Saving
the circuit also applies the code. The sketch is stored inside the
`.voltsim` file.

**Language:** an Arduino-style C++ subset, run by a built-in interpreter, so
there is nothing to install. Supported: int/long/byte/bool/float/char/String
(and unsigned or fixed-width forms, with real 16/32-bit wrap-around),
1-D arrays, `#define`, functions (recursion up to 100 deep), if/for/while/
do/switch, all C operators, casts, `sizeof`, `pinMode`, `digitalRead/Write`,
`analogRead` (reads the real analog voltage on the pin), `analogWrite` (490 Hz
PWM), `tone/noTone`, `delay`, `delayMicroseconds`, `millis`, `micros`, math
and bit helpers, `shiftOut`, `random`, `Serial` (print, println, write,
available, read, parseInt ...) and basic String methods.
Not supported yet: pointers, structs/classes, templates, interrupts
(`attachInterrupt`), `pulseIn`, EEPROM, `static` locals keep no state.

**Timing:** the chip is modelled with Arduino-like costs (digitalWrite about
4 us, analogRead 112 us, a few hundred ns per statement). Mixed circuits are
accurate to about 1 kHz across the logic/analog boundary.

**Serial monitor:** bottom tab of the editor. Output from `Serial.print`
appears there; type a line and press Enter to send it to the MCU.

Files: `packages/voltsim/lib/mcu/` (`mcu_lang.dart` parser and checker,
`mcu_runtime.dart` interpreter, `mcu_element.dart` the chip,
`mcu_code_panel.dart` the editor). Tests: `test/mcu_test.dart`.
