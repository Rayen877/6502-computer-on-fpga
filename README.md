# 6502 Computer on the Tang Nano 20K

A small 8-bit computer built in Verilog on the Sipeed Tang Nano 20K FPGA: a MOS 6502 core with RAM, ROM, UART, LEDs and buttons. It runs programs written in C or assembly and compiled with cc65.

## Demo

A C program compiled with cc65, running on the board:



https://github.com/user-attachments/assets/96b17a4d-0600-4bb5-b2e8-2b95a19308ae



## Features
- 6502 core with all 151 official opcodes, decimal mode, IRQ, NMI and reset
- 8 KB RAM (Gowin block RAM) and 8 KB ROM loaded from a `.hex` file
- UART transmitter (115200 8N1), 6 LEDs, 2 buttons
- CPU clock of 6.75 MHz (27 MHz / `CE_DIV`, default 4)
- Optional bus trace over UART for debugging (`TRACE = 1`)

## Memory map

| Address | Function |
|---|---|
| `$0000-$1FFF` | RAM |
| `$4000` | LEDs (bits 5..0) |
| `$4001` | UART transmit |
| `$4002` | UART status (bit 7 = busy) |
| `$4003` | Buttons (bit 0 = S1, bit 1 = S2) |
| `$E000-$FFFF` | ROM, vectors at `$FFFA` |

S2 also resets the system.

## Build and run

You need [cc65](https://cc65.github.io/), Python 3 and the Gowin IDE.

1. Build the program (PowerShell):
   ```
   cd sw\c        # or sw\asm
   .\build.bat
   ```
2. Copy `program.hex` into the Gowin project as `program_1.hex` (the name set in `rom.v`).
3. In Gowin, run Synthesize and Place & Route, then program the board.
4. Open a serial terminal at 115200 8N1 and press S2 to restart the program.

Expected output of the C example:

```
Hello from C on the FPGA 6502!
count =   0   hex = 00   buttons = 0
count =   1   hex = 01   buttons = 0
```

## Project structure

```
.
├── src/              Verilog sources, pin constraints, Gowin IP, program_1.hex
├── sw/
│   ├── c/            C example, tested on the board
│   ├── asm/          assembly example
│   ├── bin2hex.py    converts the binary to .hex
│   └── hex2rom.py    optional: turns a .hex into a Verilog ROM
├── *.gprj            Gowin project file
└── README.md
```

The C example in `sw/c` contains `main.c` (your program), `hal.c` (UART and `printf` support), `delay.s`, `crt0.s` (startup code), `fpga6502.h`, `fpga6502.cfg` (linker memory layout) and `build.bat`.
