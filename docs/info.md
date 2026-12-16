## How it works

SiroC is a small 32-bit microcontroller built around a RISC-V RV32E core.

- **CPU:** RV32E. Once fetched, an instruction takes four clocks: two register
  reads, ALU, then memory access. Results are written back while the next fetch starts.
  The registers are latches, about half the area of flip-flops with write enable.
- **Memory:** programs run from external SPI flash, data lives in external PSRAM.
  Plain SPI is used, so one instruction takes about 130 clock cycles.
- **GPIO:** 8 inputs and 8 outputs with atomic set, clear and toggle registers.
- **PWM:** 4 channels, 12 bits, on `uo[3:0]`. Duty, period and prescaler are
  double-buffered and only change at the start of a period, so there are never
  partial pulses. Duty can reach a true 0% and 100%.
- **UART:** 8N1 with a 4-byte receive queue. RX is `ui[3]`, TX is `uo[4]`
  (set bit 4 of GPIO `FUNC`). The default is 115200 baud with a 40 MHz clock.
- **Timers:** timer 0 (8 bits) and timer 1 (16 bits), each with its own prescaler
  (1, 8, 64, 256, 1024 or an external pin), a settable top value, a compare flag
  and a one-shot mode. Timer 1 can also capture edges on `ui[2]`, so it measures
  pulse widths to one clock without software timing.
- **Scheduled outputs:** a free-running 32-bit clock (`NOW`) and 2 slots. Each slot
  sets, clears or toggles any of the 8 GPIO outputs on the exact clock given in
  `TIME`, however busy the program is. A time that has already passed is executed
  at once and flagged as late.
- **Automatic actions:** 2 rules of the form "when this happens, do that", carried
  out without the CPU. An event is an input pin (rising, falling, high or low), a
  timer period, compare or capture, a PWM period, or a received UART byte. An
  action sets, clears or toggles GPIO outputs, stops the PWM, or restarts a timer.
  A pin takes effect within 3 clocks (75 ns at 40 MHz), even if the CPU has halted.
- **Interrupts:** 12 sources from the peripherals, one handler at `0x00000004`.
- **Safety block:** pin on-time limits and rule locks, so the outputs stay safe even
  if the program is wrong (see below).

| Address      | Function                                                      |
|--------------|---------------------------------------------------------------|
| `0x00000000` | Flash (reset vector)                                          |
| `0x20000000` | PSRAM (RAM A)                                                 |
| `0x40000000` | GPIO: OUT, DIR, IN, SET, CLR, TGL, FUNC                       |
| `0x40000100` | PWM: CTRL, PRESC, TOP, STATUS, COUNT; DUTY0-3 at offset 0x20  |
| `0x40000200` | UART: DATA, STATUS, BAUD (clocks per bit)                     |
| `0x40000300` | Timer 0: CTRL, TOP, COUNT, CMP, STATUS                        |
| `0x40000400` | Timer 1: CTRL, TOP, COUNT, CMP, STATUS, CAPTURE               |
| `0x40000500` | Schedule: NOW, STATUS, CANCEL; per slot ACT, TIME from 0x10   |
| `0x40000600` | Actions: STATUS; RULE0-1 from 0x10 (bit fields in `src/siroc_aksi.v`) |
| `0x40000700` | Safety: STATUS, LOCK; CHANNEL0-1 from 0x10                    |

Illegal instructions, misaligned accesses, `ecall` and `ebreak` halt the CPU
until reset. `DIR` has no effect on this chip because the Tiny Tapeout pins are
unidirectional.

### Interrupts

A small version of RISC-V machine-mode interrupts: `mstatus`, `mie`, `mtvec` (fixed
at `0x4`), `mepc`, `mcause`, `mip` and `mret`. Interrupt `i` uses bit `16 + i` of
`mie` and `mip`, and `mcause` = `0x80000010 + i`. The lowest number goes first. The
request lasts as long as the peripheral flag is set, so the handler clears the flag
(or disables the source) before `mret`. Registers are not saved by hardware.

| i  | Source                  | i  | Source                  |
|----|-------------------------|----|-------------------------|
| 0  | Timer 0 period          | 6  | UART byte received      |
| 1  | Timer 0 compare         | 7  | UART ready to send      |
| 2  | Timer 1 period          | 8  | Schedule slot 0 free    |
| 3  | Timer 1 compare         | 9  | Schedule slot 1 free    |
| 4  | Timer 1 captured        | 10 | Action rule 0 fired     |
| 5  | PWM period              | 11 | Action rule 1 fired     |

A pin interrupt is made with an action rule that has no action.

### Safety block

| Offset       | Name    | Function                                                    |
|--------------|---------|-------------------------------------------------------------|
| `0x00`       | STATUS  | Bit i = channel i is cutting its pins. Write 1 to reconnect |
| `0x04`       | LOCK    | Bit 0: channel settings. Bit 1: action rules. Bit 2: timer 0 CTRL, TOP, CMP. Only a reset unlocks |
| `0x10 + 4*i` | CHANNEL | Bits 7:0 guarded pins, bit 8 unit, bits 31:16 limit (write with `sw`) |

- The unit is 1,024 clocks (25.6 us at 40 MHz) or 1,048,576 clocks (26.2 ms), so
  limits range from 25.6 us to about 28 minutes.
- A guarded pin is forced off after being on continuously for between limit-1 and
  limit units, whoever is driving it: program, PWM, UART, schedule or action.
- A gap shorter than one unit still counts as on, so fast PWM is limited too. PWM
  whose off time is longer than one unit is not.
- To reconnect, the program must stop asking for the pin for one whole unit and then
  write STATUS. A stuck program that keeps asking cannot do this.
- Settings can be changed until they are locked, so lock them at the start of the
  program. This does not replace a fuse or a thermal cut-off.

## How to test

1. Write a program to the flash. `test/demo.s` breathes an LED on `uo[0]` and
   copies the button on `ui[4]` to `uo[5]`. `test/uart_halo.s` sends a greeting
   over the UART and echoes every character it receives. `test/ukur_pulsa.s`
   measures pulses on `ui[2]` and sends their width in clocks over the UART.
   `test/jadwal.s` makes a 100-clock pulse on `uo[5]` exactly every 10,000 clocks.
   `test/darurat.s` runs a PWM on `uo[0]` that a button on `ui[5]` stops.
   `test/interrupt.s` checks the interrupts and reports pass on `uo[6]`, fail on
   `uo[7]`. `test/safety.s` sets and locks the limits, then gets stuck on purpose:
   the pins on `uo[5]` and `uo[0]` are still switched off.
2. Make sure the flash and PSRAM are in normal SPI mode, not QPI.
3. Apply a clock, hold `rst_n` low for a few cycles, then release it.

## External hardware

[QSPI Pmod](https://github.com/mole99/qspi-pmod) on the bidirectional pins,
an LED on `uo[0]` and `uo[5]`, and a button on `ui[4]`. For the UART, a 3.3 V
USB-to-serial adapter.
