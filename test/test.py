# SPDX-License-Identifier: Apache-2.0

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge, Timer

# Isi flash:
#   demo.s       LED bernapas di uo[0], dan ui[4] menyalakan uo[5]
#   uart_halo.s  kirim salam lewat UART, lalu kembalikan setiap huruf yang diterima
#   ukur_pulsa.s ukur pulsa di ui[2] dengan timer 16 bit, kirim hasilnya lewat UART
#   jadwal.s     pulsa 100 detak di uo[5], tepat setiap 10.000 detak
#   darurat.s    ui[5] mematikan PWM di uo[0] dan menyalakan uo[6] tanpa CPU
#
# Jamnya 5 MHz, bukan 40 MHz: pada uji gerbang, tiap sel diberi tunda 1 ns yang
# bukan tunda aslinya. Kecepatan sebenarnya diperiksa oleh analisis timing.
# Lama satu bit UART ikut diperpanjang 8 kali.
BIT_NS = round(40e6 / 115200 * 200)


DEMO, UART, PULSE, SCHEDULE, EMERGENCY, INTERRUPT, SAFETY = range(7)


async def start(dut, program=DEMO):
    dut.program_id.value = program
    cocotb.start_soon(Clock(dut.clk, 200, unit="ns").start())
    dut.ena.value = 1
    dut.ui_in.value = 8 if program == UART else 0     # kabel RX yang diam bernilai 1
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


async def uart_read(dut, count):
    """Terima byte dari uo[4], tiap bit dicicipi di tengahnya."""
    tx = lambda: int(dut.uo_out.value) >> 4 & 1
    data = bytearray()
    while len(data) < count:
        for _ in range(60000):
            await FallingEdge(dut.clk)
            if not tx():
                break
        else:
            raise AssertionError(f"UART diam setelah {bytes(data)}")
        await Timer(BIT_NS // 2, unit="ns")
        bits = [tx()]
        for _ in range(9):
            await Timer(BIT_NS, unit="ns")
            bits.append(tx())
        assert bits[0] == 0 and bits[9] == 1, f"bingkai UART salah: {bits}"
        data.append(sum(bit << i for i, bit in enumerate(bits[1:9])))
    return bytes(data)


async def uart_write(dut, data):
    for byte in data:
        for bit in [0] + [byte >> i & 1 for i in range(8)] + [1]:
            dut.ui_in.value = bit << 3
            await Timer(BIT_NS, unit="ns")


@cocotb.test()
async def test_uart(dut):
    errors_before = await start(dut, UART)
    while not int(dut.uo_out.value) >> 4 & 1:      # sebelum FUNC diatur, pin masih 0
        await FallingEdge(dut.clk)
    greeting = await uart_read(dut, 17)
    dut._log.info(f"Diterima: {greeting}")
    assert greeting == b"Halo dari SiroC\r\n"

    reader = cocotb.start_soon(uart_read(dut, 5))
    await uart_write(dut, b"Uji1!")
    assert await reader == b"Uji1!"
    assert int(dut.board.errors.value) == errors_before, "aturan SPI dilanggar"


@cocotb.test()
async def test_pulse_width(dut):
    errors_before = await start(dut, PULSE)
    while not int(dut.uo_out.value) >> 4 & 1:
        await FallingEdge(dut.clk)
    await ClockCycles(dut.clk, 1000)
    for width in (1, 1000, 0x2BCD):
        await FallingEdge(dut.clk)
        dut.ui_in.value = 4
        await ClockCycles(dut.clk, width)
        await FallingEdge(dut.clk)
        dut.ui_in.value = 0
        answer = await uart_read(dut, 5)
        dut._log.info(f"Pulsa {width} detak, jawaban {answer}")
        assert answer == b"%04X\n" % width
        await ClockCycles(dut.clk, 1000)
    assert int(dut.board.errors.value) == errors_before, "aturan SPI dilanggar"


@cocotb.test()
async def test_scheduled_output(dut):
    errors_before = await start(dut, SCHEDULE)

    async def wait_level(level):
        """Jumlah detak sampai uo[5] bernilai level."""
        for n in range(1, 30000):
            await FallingEdge(dut.clk)
            if (int(dut.uo_out.value) >> 5 & 1) == level:
                return n
        assert False, f"uo[5] tidak pernah menjadi {level}"

    await wait_level(1)
    for _ in range(4):
        high = await wait_level(0)
        low = await wait_level(1)
        dut._log.info(f"Pulsa {high} detak, jarak {high + low} detak")
        assert (high, high + low) == (100, 10000)
    assert int(dut.board.errors.value) == errors_before, "aturan SPI dilanggar"


@cocotb.test()
async def test_emergency_stop(dut):
    errors_before = await start(dut, EMERGENCY)
    out = lambda bit: int(dut.uo_out.value) >> bit & 1

    async def motor_on_time(clocks=1000):
        """Berapa detak PWM menyala selama itu."""
        on = 0
        for _ in range(clocks):
            await FallingEdge(dut.clk)
            on += out(0)
        return on

    for press in range(5):
        # Penekanan kelima terjadi setelah CPU berhenti (ebreak).
        await ClockCycles(dut.clk, 6000)
        assert await motor_on_time() == 500
        assert not out(6)

        dut.ui_in.value = 1 << 5            # tepat setelah clk turun
        await ClockCycles(dut.clk, 3)
        await FallingEdge(dut.clk)
        assert out(6) and not out(0), "aksi otomatis lebih lama dari 3 detak"
        assert await motor_on_time(3000) == 0
        # Pin 5 dinyalakan program, jadi hanya berubah selama CPU masih berjalan.
        assert out(5) == (press < 4)
        dut.ui_in.value = 0
    await ClockCycles(dut.clk, 3000)
    assert await motor_on_time() == 0       # tidak ada program yang menyalakannya lagi
    dut._log.info("Tombol darurat bekerja, juga setelah CPU berhenti")
    assert int(dut.board.errors.value) == errors_before, "aturan SPI dilanggar"


@cocotb.test()
async def test_interrupts(dut):
    """Runs interrupt.s. The tester sends byte 0x55 (20 clocks per bit) when uo[5]
    rises and copies uo[3] to ui[2]. uo[6] = pass, uo[7] = fail."""
    errors_before = await start(dut, INTERRUPT)
    rx, copy, previous = 1, 0, 0
    bits = []                                   # remaining UART levels, one per clock
    dut.ui_in.value = 8
    for _ in range(3_000_000):
        await FallingEdge(dut.clk)
        out = int(dut.uo_out.value)
        if out >> 6:
            break
        if out >> 5 & 1 and not previous:
            bits = [level for level in [0, 1, 0, 1, 0, 1, 0, 1, 0, 1] for _ in range(20)]
        previous = out >> 5 & 1
        new_rx = bits.pop(0) if bits else 1
        new_copy = out >> 3 & 1
        if (new_rx, new_copy) != (rx, copy):
            rx, copy = new_rx, new_copy
            dut.ui_in.value = rx << 3 | copy << 2
    assert int(dut.uo_out.value) >> 6 == 1, "interrupt program did not report success"
    assert int(dut.board.errors.value) == errors_before, "SPI rules broken"


@cocotb.test()
async def test_safety(dut):
    """Runs safety.s: a program that gets stuck asking for everything to be on.
    The pump (uo[5], 8 units) and the PWM heater (uo[0], 12 units) must be cut."""
    errors_before = await start(dut, SAFETY)
    out = lambda bit: int(dut.uo_out.value) >> bit & 1

    async def pump_pulse():
        """Width of the next pulse on uo[5], in clocks."""
        for level in (0, 1):
            for _ in range(100_000):
                await FallingEdge(dut.clk)
                if out(5) == level:
                    break
            else:
                raise AssertionError(f"uo[5] never became {level}")
        for width in range(1, 20_000):
            await FallingEdge(dut.clk)
            if not out(5):
                return width
        raise AssertionError("the pump was never cut")

    async def on_clocks(bit, clocks):
        on = 0
        for _ in range(clocks):
            await FallingEdge(dut.clk)
            on += out(bit)
        return on

    for _ in range(5):                          # normal work is left alone
        assert await pump_pulse() < 1024
    width = await pump_pulse()                  # stuck: cut between 7 and 8 units
    dut._log.info(f"Pump cut after {width} clocks")
    assert 7168 <= width <= 8192
    await ClockCycles(dut.clk, 8000)            # by now the heater is cut too
    assert await on_clocks(0, 5000) == 0 and await on_clocks(5, 5000) == 0

    assert await on_clocks(6, 5000) > 2500
    dut.ui_in.value = 1 << 5                    # stop button, rule is locked
    await ClockCycles(dut.clk, 5)
    assert await on_clocks(6, 5000) == 0
    dut.ui_in.value = 1 << 4                    # the program recovers
    width = await pump_pulse()
    dut._log.info(f"After recovery the pump was cut after {width} clocks")
    assert 7168 <= width <= 8192
    assert await on_clocks(5, 10_000) == 0 and await on_clocks(0, 5000) == 0
    assert int(dut.board.errors.value) == errors_before, "SPI rules broken"
