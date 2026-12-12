# SPDX-License-Identifier: Apache-2.0

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge

# Flash berisi demo.s: LED bernapas di uo[0], dan ui[4] menyalakan uo[5].
#
# Jamnya 5 MHz, bukan 50 MHz: pada uji gerbang, tiap sel diberi tunda 1 ns yang
# bukan tunda aslinya. Kecepatan sebenarnya diperiksa oleh analisis timing.


async def start(dut):
    cocotb.start_soon(Clock(dut.clk, 200, unit="ns").start())
    dut.ena.value = 1
    dut.ui_in.value = 0
    dut.uio_in.value = 0
    dut.rst_n.value = 0
    await ClockCycles(dut.clk, 10)
    await FallingEdge(dut.clk)
    dut.rst_n.value = 1
    # Reset boleh memotong transaksi SPI, jadi pelanggaran dihitung mulai dari sini.
    return int(dut.board.errors.value)


async def pulse_width(dut):
    """Lebar pulsa berikutnya di uo[0], dalam detak."""
    for level in (0, 1):
        for width in range(20000):
            await FallingEdge(dut.clk)
            if int(dut.uo_out.value) & 1 != level:
                break
        else:
            raise AssertionError("uo[0] tidak berubah")
    return width + 1


@cocotb.test()
async def test_breathing_led(dut):
    errors_before = await start(dut)
    assert int(dut.uio_oe.value) == 0b11111011
    seen = []
    while len(seen) < 4:
        width = await pulse_width(dut)
        if not seen or width != seen[-1]:
            seen.append(width)
    dut._log.info(f"Lebar pulsa: {seen}")
    assert seen == [16, 32, 48, 64]
    assert int(dut.board.errors.value) == errors_before, "aturan SPI dilanggar"


@cocotb.test()
async def test_button(dut):
    errors_before = await start(dut)
    await ClockCycles(dut.clk, 3000)
    for pins in (0x10, 0x00, 0xFF, 0xEF, 0x10):
        dut.ui_in.value = pins
        await ClockCycles(dut.clk, 4000)
        await FallingEdge(dut.clk)
        assert int(dut.uo_out.value) >> 1 == (0x10 if pins & 0x10 else 0), f"ui_in={pins:#x}"
    assert int(dut.board.errors.value) == errors_before, "aturan SPI dilanggar"
