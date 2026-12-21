# VS8 microprocessor (Mixed mode, desktop)

An 8-bit CPU you program in assembly in the same code editor as the Arduino
part (open it with **Edit code**, Ctrl+E, or the Code activity-bar item).
Parts drawer: Microcontrollers > **VS8 microprocessor**, Memory >
**RAM 256x8 (bus)**.

Pins: **RST** (active low, may be left open), **D0-D7** data bus, **A0-A7**
address bus, **RD**, **WR**. Wire RAM like this: A0-A7 to A0-A7, D0-D7 to
D0-D7, CPU RD to RAM RD, CPU WR to RAM WE. Add more devices on the same buses
and decode addresses with gates. The clock is the part's `clockHz` property
(default 10 kHz).

Registers A, B, X; flags Z, C, N. One cycle per instruction; LD/ST take three,
CALL/RET/IN/OUT two.

    LDI A, 5        MOV A, B        LD A, [0x10]   LD A, [X]
    ST [0x10], A    ST [X], B       ADD/SUB/AND/OR/XOR/CMP A, B|imm
    INC/DEC/NOT/SHL/SHR A           JMP/JZ/JNZ/JC/JNC/JN label
    CALL label      RET             OUT 0, A (char)   OUT 1, A (number)
    IN A, 0 (typed byte)  IN A, 2 (bytes waiting)     WAIT ms     NOP  HLT
    label:          .equ NAME, value        ; comment

Serial output and errors appear in the code panel's Serial and Problems tabs.
