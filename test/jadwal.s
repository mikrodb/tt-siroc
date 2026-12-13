# Keluaran terjadwal, dibandingkan dengan cara biasa.
#   pin 5: nyala tepat setiap 10.000 detak selama 100 detak, oleh perangkat keras
#   pin 6: dibalik oleh program segera setelah ia tahu pulsa di pin 5 selesai
# Pulsa 100 detak (2,5 mikrodetik) lebih pendek dari satu instruksi, dan programnya
# sengaja dibuat sibuk dengan lama yang berubah-ubah. Pin 5 tetap tepat; pin 6 tidak.

        lui  x10, 0x40000        # GPIO; jadwal di +0x500
        addi x1, x0, 0x60
        sw   x1, 0x04(x10)       # DIR: pin 5 dan 6 keluaran
        addi x1, x0, 0x120
        sw   x1, 0x510(x10)      # slot 0, ACT: nyalakan pin 5
        addi x1, x0, 0x220
        sw   x1, 0x518(x10)      # slot 1, ACT: matikan pin 5

        lui  x4, 2
        addi x4, x4, 1808        # 8192 + 1808 = 10000
        addi x3, x0, 0x40        # pin 6
        addi x8, x0, 0
        lw   x5, 0x500(x10)      # NOW
        add  x5, x5, x4          # pulsa pertama: 10.000 detak dari sekarang

ulang:  sw   x5, 0x514(x10)      # slot 0, TIME
        addi x6, x5, 100
        sw   x6, 0x51C(x10)      # slot 1, TIME
tunggu: lw   x7, 0x504(x10)      # STATUS
        andi x7, x7, 2           # slot 1 masih menunggu?
        bne  x7, x0, tunggu
        sw   x3, 0x14(x10)       # TGL: balik pin 6

        addi x8, x8, 5           # pura-pura sibuk, 0 sampai 15 putaran
        andi x9, x8, 15
sibuk:  beq  x9, x0, lagi
        addi x9, x9, -1
        j    sibuk
lagi:   add  x5, x5, x4          # dihitung dari jadwal lama, jadi tidak pernah bergeser
        j    ulang
