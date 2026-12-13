# Kirim salam ke komputer lewat UART, lalu kembalikan setiap huruf yang diterima.
# Setelan terminal: 115200 baud, 8N1. TX di pin 4, RX di pin 3.

        lui  x10, 0x40000        # x10 = alamat GPIO; UART ada di x10 + 0x200

        addi x1, x0, 347
        sw   x1, 0x208(x10)      # BAUD: 40 MHz / 115200
        addi x1, x0, 0x10
        sw   x1, 0x18(x10)       # FUNC: pin 4 dikendalikan UART

        la   x2, salam           # x2 = alamat huruf berikutnya
kirim:  lbu  x3, 0(x2)
        beq  x3, x0, gema        # 0 = akhir teks
penuh:  lw   x4, 0x204(x10)      # STATUS
        andi x4, x4, 2           # TX_READY
        beq  x4, x0, penuh
        sw   x3, 0x200(x10)      # DATA: kirim
        addi x2, x2, 1
        j    kirim

gema:   lw   x4, 0x204(x10)
        andi x4, x4, 1           # RX_READY
        beq  x4, x0, gema
        lw   x3, 0x200(x10)      # DATA: ambil satu huruf
tunggu: lw   x4, 0x204(x10)
        andi x4, x4, 2
        beq  x4, x0, tunggu
        sw   x3, 0x200(x10)
        j    gema

salam:  .asciz "Halo dari SiroC\r\n"
