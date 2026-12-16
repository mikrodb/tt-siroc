# Interrupt test. Pass = pin 6 lights, fail = pin 7.
# The tester outside sends one UART byte (0x55, 20 clocks per bit) when pin 5 rises,
# and copies pin 3 to input pin 2 (same tester as events.s).
#
#   1. CSR values after reset (mepc has none)
#   2. pending interrupts wait while mstatus.MIE = 0; then the lowest number goes first
#   3. a long calculation gives the same result with and without timer interrupts
#      (the handler must save registers and return to exactly the right place)
#   4. UART receive interrupt, 5. pin interrupt through an automatic-action rule
#   6. MRET jumps to mepc
#
#   x2 stack, x3 RAM variables, x10 peripherals. Everything else is free.
#   RAM: +0 log length, +4 timer count, +8 received byte, +12 rule count,
#        +0x40 / +0x80 results without / with interrupts, +0x100 log of mcause bytes

        j    start

# ---- Interrupt handler: mtvec = 0x00000004 ----
handler:
        addi x2, x2, -12
        sw   x5, 0(x2)
        sw   x6, 4(x2)
        sw   x7, 8(x2)
        csrr x5, mcause
        lw   x6, 0(x3)           # append the low byte of mcause to the log
        add  x7, x3, x6
        sb   x5, 0x100(x7)
        addi x6, x6, 1
        sw   x6, 0(x3)
        andi x5, x5, 255
        addi x6, x0, 0x10
        beq  x5, x6, h_timer
        addi x6, x0, 0x16
        beq  x5, x6, h_rx
        addi x6, x0, 0x17
        beq  x5, x6, h_tx
        addi x6, x0, 0x1A
        beq  x5, x6, h_rule
        j    fail                # unexpected interrupt
h_timer:
        addi x6, x0, 1
        sw   x6, 0x310(x10)      # clear timer 0 OVF
        lw   x6, 4(x3)
        addi x6, x6, 1
        sw   x6, 4(x3)
        j    h_done
h_rx:   lw   x6, 0x200(x10)      # taking the byte clears RX_READY
        sw   x6, 8(x3)
        j    h_done
h_tx:   lui  x6, 0x800           # TX_READY stays on: turn its enable off instead
        csrc mie, x6
        j    h_done
h_rule: addi x6, x0, 1
        sw   x6, 0x600(x10)      # clear rule 0 STATUS
        lw   x6, 12(x3)
        addi x6, x6, 1
        sw   x6, 12(x3)
h_done: lw   x5, 0(x2)
        lw   x6, 4(x2)
        lw   x7, 8(x2)
        addi x2, x2, 12
        mret

# ---- 1. After reset ----
start:  addi x1, x0, 0           # registers have no reset value: the handler saves
        addi x4, x0, 0           # x5..x7, so give every register a value first
        addi x5, x0, 0
        addi x6, x0, 0
        addi x7, x0, 0
        addi x8, x0, 0
        addi x9, x0, 0
        addi x11, x0, 0
        addi x12, x0, 0
        addi x13, x0, 0
        addi x14, x0, 0
        addi x15, x0, 0
        lui  x10, 0x40000
        lui  x3, 0x20000
        addi x2, x3, 0x400
        sw   x0, 0(x3)
        sw   x0, 4(x3)
        sw   x0, 8(x3)
        sw   x0, 12(x3)
        csrr x4, mtvec
        addi x5, x0, 4
        bne  x4, x5, fail
        csrr x4, mstatus
        lui  x5, 0x2
        addi x5, x5, -2048       # 0x1800: MPP = machine, MIE = MPIE = 0
        bne  x4, x5, fail
        csrr x4, mie
        bne  x4, x0, fail
        csrr x4, mcause
        lui  x5, 0x80000
        addi x5, x5, 0x10
        bne  x4, x5, fail
        wfi                      # does nothing on SiroC

# ---- 2. Waiting and priority ----
        addi x4, x0, 5
        sw   x4, 0x304(x10)      # timer 0: TOP 5
        addi x4, x0, 255
        sw   x4, 0x30C(x10)      # CMP out of reach
        addi x4, x0, 1
        sw   x4, 0x300(x10)      # run, one step per clock
        sw   x0, 0x300(x10)      # stop; OVF stays on
        csrr x4, mip
        lui  x5, 0x3810          # 16 timer 0 OVF, 23 TX_READY, 24 25 schedule slots free
        bne  x4, x5, fail
        lui  x4, 0x810           # enable 16 and 23
        csrw mie, x4
        lw   x4, 0(x3)
        bne  x4, x0, fail        # MIE = 0: nothing taken yet
        csrsi mstatus, 8
        nop                      # 16 is taken after this instruction, then 23
        nop
        nop
        lw   x4, 0(x3)
        addi x5, x0, 2
        bne  x4, x5, fail
        lbu  x4, 0x100(x3)
        addi x5, x0, 0x10
        bne  x4, x5, fail
        lbu  x4, 0x101(x3)
        addi x5, x0, 0x17
        bne  x4, x5, fail
        csrr x4, mcause
        lui  x5, 0x80000
        addi x5, x5, 0x17
        bne  x4, x5, fail
        csrr x4, mie
        lui  x5, 0x10            # the handler turned 23 off
        bne  x4, x5, fail
        csrr x4, mstatus
        lui  x5, 0x2
        addi x5, x5, -1912       # 0x1888: MIE and MPIE back on
        bne  x4, x5, fail

# ---- 3. Same result with and without interrupts ----
        addi x4, x0, 199
        sw   x4, 0x304(x10)      # timer 0: OVF every 64 x 200 clocks
        sw   x0, 0x308(x10)
        addi x4, x0, 1
        sw   x4, 0x310(x10)
        csrw mie, x0             # first run: no interrupts
        addi x4, x0, 3
        sw   x4, 0x300(x10)
        jal  x1, work
        sw   x4, 0x40(x3)
        sw   x5, 0x44(x3)
        sw   x6, 0x48(x3)
        sw   x7, 0x4C(x3)
        sw   x8, 0x50(x3)
        sw   x9, 0x54(x3)
        sw   x11, 0x58(x3)
        sw   x12, 0x5C(x3)
        sw   x13, 0x60(x3)
        sw   x14, 0x64(x3)
        sw   x15, 0x68(x3)
        lw   x4, 4(x3)
        addi x5, x0, 1
        bne  x4, x5, fail        # still only the interrupt from part 2
        lui  x4, 0x10
        csrw mie, x4             # second run: timer 0 interrupts
        jal  x1, work
        csrw mie, x0
        sw   x4, 0x80(x3)
        sw   x5, 0x84(x3)
        sw   x6, 0x88(x3)
        sw   x7, 0x8C(x3)
        sw   x8, 0x90(x3)
        sw   x9, 0x94(x3)
        sw   x11, 0x98(x3)
        sw   x12, 0x9C(x3)
        sw   x13, 0xA0(x3)
        sw   x14, 0xA4(x3)
        sw   x15, 0xA8(x3)
        addi x4, x3, 0x40
        addi x5, x0, 11
same:   lw   x6, 0(x4)
        lw   x7, 0x40(x4)
        bne  x6, x7, fail
        addi x4, x4, 4
        addi x5, x5, -1
        bne  x5, x0, same
        lw   x4, 4(x3)
        addi x5, x0, 5
        blt  x4, x5, fail        # at least 4 timer interrupts during the second run
        sw   x0, 0x300(x10)

# ---- 4. UART receive ----
        addi x4, x0, 20
        sw   x4, 0x208(x10)      # 20 clocks per bit
        lui  x4, 0x400           # 22 RX_READY
        csrw mie, x4
        addi x4, x0, 0x20
        sw   x4, 0x00(x10)       # pin 5: the tester sends a byte
        addi x5, x0, 100
rx_wait:
        lw   x4, 8(x3)
        bne  x4, x0, rx_ok
        addi x5, x5, -1
        bne  x5, x0, rx_wait
        j    fail
rx_ok:  sw   x0, 0x00(x10)
        addi x5, x0, 0x55
        bne  x4, x5, fail

# ---- 5. Pin interrupt through an automatic-action rule ----
        addi x4, x0, 3
        sw   x4, 0x600(x10)      # clear rule STATUS
        addi x4, x0, 0x82        # rule 0: input pin 2 rising, no action
        sw   x4, 0x610(x10)
        lui  x4, 0x4000          # 26 rule 0
        csrw mie, x4
        addi x4, x0, 0x08
        sw   x4, 0x00(x10)       # pin 3: the tester raises input pin 2
        addi x5, x0, 100
rule_wait:
        lw   x4, 12(x3)
        bne  x4, x0, rule_ok
        addi x5, x5, -1
        bne  x5, x0, rule_wait
        j    fail
rule_ok:
        sw   x0, 0x00(x10)
        addi x5, x0, 1
        bne  x4, x5, fail

# ---- 6. MRET goes to mepc ----
        csrw mie, x0
        la   x4, back
        csrw mepc, x4
        mret
        j    fail
back:   csrr x5, mepc
        bne  x4, x5, fail

        addi x4, x0, 0x40
        sw   x4, 0x00(x10)
        ebreak
fail:   addi x4, x0, 0x80
        sw   x4, 0x00(x10)
        ebreak

# A calculation that uses every free register; x1 = return address
work:   addi x4, x0, 0
        addi x5, x0, 1
        addi x6, x0, 7
        addi x7, x0, 0
        addi x8, x0, 3
        addi x9, x0, -1
        addi x11, x0, 0
        addi x12, x0, 5
        addi x13, x0, 0
        addi x14, x0, 9
        addi x15, x0, 100
w_loop: add  x7, x7, x4
        slli x13, x5, 1
        add  x5, x5, x13
        xor  x6, x6, x5
        sub  x8, x8, x6
        srli x11, x8, 3
        or   x12, x12, x11
        xor  x9, x9, x12
        add  x14, x14, x9
        addi x4, x4, 1
        bne  x4, x15, w_loop
        ret
