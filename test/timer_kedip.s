# Dua LED berkedip dengan irama berbeda, diatur kedua timer.
#   pin 5: timer 16 bit, berbalik setiap 10.000 detak (250 mikrodetik pada 40 MHz)
#   pin 6: timer 8 bit,  berbalik setiap 100 x 256 = 25.600 detak (640 mikrodetik)
# Untuk mata manusia: CTRL = 5 (satu langkah 1024 detak) dan TOP = 19530 memberi
# setengah detik.

        lui  x10, 0x40000        # GPIO; timer 8 bit di +0x300, 16 bit di +0x400
        addi x1, x0, 0x60
        sw   x1, 0x04(x10)       # DIR: pin 5 dan 6 keluaran

        lui  x1, 2
        addi x1, x1, 1807        # 8192 + 1807 = 9999
        sw   x1, 0x404(x10)      # timer 16 bit: TOP = 9999
        addi x1, x0, 99
        sw   x1, 0x304(x10)      # timer 8 bit: TOP = 99
        addi x1, x0, 1
        sw   x1, 0x400(x10)      # mulai, satu langkah = 1 detak
        addi x1, x0, 4
        sw   x1, 0x300(x10)      # mulai, satu langkah = 256 detak

        addi x2, x0, 0x20        # pin 5
        addi x3, x0, 0x40        # pin 6
        addi x4, x0, 1           # bit OVF

ulang:  lw   x5, 0x410(x10)      # STATUS timer 16 bit
        andi x5, x5, 1
        beq  x5, x0, kedua
        sw   x4, 0x410(x10)      # hapus OVF
        sw   x2, 0x14(x10)       # TGL: balik pin 5
kedua:  lw   x5, 0x310(x10)      # STATUS timer 8 bit
        andi x5, x5, 1
        beq  x5, x0, ulang
        sw   x4, 0x310(x10)
        sw   x3, 0x14(x10)       # balik pin 6
        j    ulang
