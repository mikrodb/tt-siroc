## How it works

SiroC is a small 32-bit microcontroller built around a RISC-V RV32E core.

- **CPU:** RV32E, each instruction executes in one clock once it has been fetched.
- **Memory:** programs run from external SPI flash, data lives in external PSRAM.
  Plain SPI is used, so one instruction takes about 130 clock cycles.
- **GPIO:** 8 inputs and 8 outputs with atomic set, clear and toggle registers.
- **PWM:** 4 channels, 12 bits, on `uo[3:0]`. Duty, period and prescaler are
  double-buffered and only change at the start of a period, so there are never
  partial pulses. Duty can reach a true 0% and 100%.

| Address      | Function                                                      |
|--------------|---------------------------------------------------------------|
| `0x00000000` | Flash (reset vector)                                          |
| `0x20000000` | PSRAM (RAM A)                                                 |
| `0x40000000` | GPIO: OUT, DIR, IN, SET, CLR, TGL, FUNC                       |
| `0x40000100` | PWM: CTRL, PRESC, TOP, STATUS, COUNT; DUTY0-3 at offset 0x20  |

Illegal instructions, misaligned accesses, `ecall` and `ebreak` halt the CPU
until reset. There are no interrupts, and `DIR` has no effect on this chip
because the Tiny Tapeout pins are unidirectional.

## How to test

1. Write a program to the flash. `test/demo.s` breathes an LED on `uo[0]` and
   copies the button on `ui[4]` to `uo[5]`.
2. Make sure the flash and PSRAM are in normal SPI mode, not QPI.
3. Apply a clock, hold `rst_n` low for a few cycles, then release it.

## External hardware

[QSPI Pmod](https://github.com/mole99/qspi-pmod) on the bidirectional pins,
an LED on `uo[0]` and `uo[5]`, and a button on `ui[4]`.
