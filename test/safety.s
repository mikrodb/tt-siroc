# A program that goes wrong, and hardware that keeps the outputs safe anyway.
#   pin 5   "pump", guarded: at most 8 units on (1 unit = 1024 clocks)
#   pin 0   "heater" driven by PWM, guarded: at most 12 units on
#   pin 6   turned off by an action rule while input pin 5 (stop button) is 1
#   pin 7   toggled by timer 0 every 800 clocks through an action rule
# First the program behaves: 5 short pump pulses. Then it gets stuck: it keeps asking
# for everything to be on and tries to switch every protection off.
# Input pin 4 = 1 lets it recover, and it then halts with the pump still on.

        lui  x10, 0x40000        # GPIO; PWM +0x100, timer 0 +0x300, action +0x600, safety +0x700
        addi x2, x0, 1
        addi x3, x0, 0x20        # pin 5
        addi x4, x0, 0x60        # pins 5 and 6
        addi x5, x0, 3           # both safety channels
        sw   x2, 0x18(x10)       # FUNC: pin 0 driven by PWM

        lui  x1, 0x80            # channel 0: pin 5, limit 8
        addi x1, x1, 0x20
        sw   x1, 0x710(x10)
        lui  x1, 0xC0            # channel 1: pin 0, limit 12
        addi x1, x1, 1
        sw   x1, 0x714(x10)

        lui  x1, 0x24            # rule 0: while input 5 = 1, turn off pin 6
        addi x1, x1, 0x095
        sw   x1, 0x610(x10)
        lui  x1, 0x38            # rule 1: timer 0 one period, toggle pin 7
        addi x1, x1, 0x0A0
        sw   x1, 0x614(x10)
        addi x1, x0, 99
        sw   x1, 0x304(x10)      # timer 0: one period is 100 steps
        addi x6, x0, 2
        sw   x6, 0x300(x10)      # timer 0 runs, 1 step = 8 clocks

        addi x6, x0, 7
        sw   x6, 0x704(x10)      # lock the limits, the action rules, and timer 0

        sw   x1, 0x108(x10)      # PWM: one period is 100 clocks
        addi x1, x0, 50
        sw   x1, 0x120(x10)      # PWM channel 0 on half the time

# --- Normal work: short pulses with a real rest in between ---
        addi x7, x0, 5
pulse:  sw   x3, 0x0C(x10)       # SET pin 5
        sw   x3, 0x10(x10)       # CLR pin 5
        addi x8, x0, 20
rest1:  addi x8, x8, -1
        bne  x8, x0, rest1
        addi x7, x7, -1
        bne  x7, x0, pulse

# --- The bug: stuck here, asking for everything and attacking the protections ---
        sw   x2, 0x100(x10)      # PWM runs
stuck:  sw   x4, 0x0C(x10)       # SET pins 5 and 6
        sw   x2, 0x100(x10)      # PWM runs
        sw   x5, 0x700(x10)      # "reconnect"
        sw   x0, 0x710(x10)      # "remove the limit"
        sw   x0, 0x714(x10)
        sw   x0, 0x704(x10)      # "unlock"
        sw   x0, 0x610(x10)      # "remove the rules"
        sw   x0, 0x614(x10)
        sw   x0, 0x300(x10)      # "stop timer 0"
        sw   x0, 0x304(x10)
        lw   x6, 0x08(x10)       # IN
        andi x6, x6, 0x10
        beq  x6, x0, stuck

# --- Recovery: let go, rest at least one full unit, then reconnect ---
        sw   x3, 0x10(x10)       # CLR pin 5
        addi x8, x0, 20
rest2:  addi x8, x8, -1
        bne  x8, x0, rest2
        sw   x2, 0x700(x10)      # reconnect channel 0 only
        sw   x3, 0x0C(x10)       # SET pin 5
        ebreak                   # the CPU halts with the pump on; the limit still works
