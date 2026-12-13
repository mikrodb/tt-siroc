# Ukur lebar pulsa di pin masukan 2, lalu kirim hasilnya lewat UART sebagai 4 angka
# heksadesimal, dalam satuan detak (25 nanodetik pada 40 MHz). Contoh: 03E8 = 1000.
#
# Yang mengukur adalah timer 16 bit, bukan program: hitungannya mulai dari 0 saat
# pin naik dan dicatat saat pin turun. Jadi pulsa 1 detak pun terukur tepat, padahal
# satu instruksi saja butuh sekitar 130 detak.

        lui  x10, 0x40000
        addi x1, x0, 0x10
        sw   x1, 0x18(x10)       # FUNC: pin 4 = UART TX, 115200 baud

        addi x1, x0, 0x71        # catat naik dan turun, CAPCLR, 1 detak per langkah
        sw   x1, 0x400(x10)

tunggu: lw   x2, 0x410(x10)      # STATUS
        andi x2, x2, 4           # CAPTURED
        beq  x2, x0, tunggu
naik:   lw   x2, 0x08(x10)       # IN
        andi x2, x2, 4
        bne  x2, x0, naik        # pin 2 masih 1: pulsa belum selesai
        lw   x3, 0x414(x10)      # CAPTURE = lebar pulsa
        addi x2, x0, 4
        sw   x2, 0x410(x10)      # siap untuk pulsa berikutnya

        slli x3, x3, 16
        addi x5, x0, 4           # 4 angka, dari yang terbesar
angka:  srli x4, x3, 28
        slli x3, x3, 4
        addi x4, x4, 48          # 0..9 menjadi '0'..'9'
        sltiu x6, x4, 58
        bne  x6, x0, jadi
        addi x4, x4, 7           # 10..15 menjadi 'A'..'F'
jadi:   jal  x1, kirim
        addi x5, x5, -1
        bne  x5, x0, angka
        addi x4, x0, 10          # baris baru
        jal  x1, kirim
        j    tunggu

kirim:  lw   x6, 0x204(x10)
        andi x6, x6, 2           # TX_READY
        beq  x6, x0, kirim
        sw   x4, 0x200(x10)
        ret
