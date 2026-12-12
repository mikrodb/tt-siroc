# Demo SiroC: LED bernapas di pin 0, dan tombol di pin 4 menyalakan LED pin 5.

        lui  x10, 0x40000        # x10 = alamat GPIO; PWM ada di x10 + 0x100

        addi x7, x0, 0x20        # bit 5
        sw   x7, 0x04(x10)       # DIR: pin 5 keluaran
        addi x1, x0, 255
        sw   x1, 0x108(x10)      # PWM TOP = 255
        sw   x0, 0x120(x10)      # DUTY0 = 0
        addi x1, x0, 1
        sw   x1, 0x18(x10)       # FUNC: pin 0 dikendalikan PWM
        sw   x1, 0x100(x10)      # PWM mulai berjalan

        addi x2, x0, 0           # x2 = terang saat ini
        addi x3, x0, 16          # x3 = langkah: +16 naik, -16 turun
        addi x4, x0, 240         # batas atas

ulang:  add  x2, x2, x3
        sw   x2, 0x120(x10)      # DUTY0, berlaku di awal putaran berikutnya

        # Jeda antar tingkat terang. Di chip nyata, ganti 2 dengan sekitar
        # 1500 agar napasnya terlihat oleh mata.
        addi x5, x0, 2
tunggu: lw   x6, 0x08(x10)       # IN
        andi x6, x6, 0x10        # tombol di pin 4
        beq  x6, x0, mati
        sw   x7, 0x0C(x10)       # SET: LED pin 5 nyala
        j    lanjut
mati:   sw   x7, 0x10(x10)       # CLR: LED pin 5 mati
lanjut: addi x5, x5, -1
        bne  x5, x0, tunggu

        beq  x2, x4, balik       # sudah paling terang
        bne  x2, x0, ulang       # belum mati: teruskan arah yang sama
balik:  sub  x3, x0, x3          # balik arah
        j    ulang
