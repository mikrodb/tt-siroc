# Tombol darurat tanpa CPU.
#   pin masukan 5   tombol darurat
#   pin 0           PWM, misalnya motor
#   pin 6           lampu bahaya, dinyalakan aksi otomatis
#   pin 5           dinyalakan program setelah ia sadar tombolnya ditekan (pembanding)
#   pin 7           dibalik timer 0 setiap 800 detak, juga tanpa CPU
# Setelah tombol dipakai 4 kali, CPU sengaja dihentikan. PWM, pin 7, dan tombol
# darurat tetap bekerja.

        lui  x10, 0x40000        # GPIO; PWM +0x100, timer 0 +0x300, aksi +0x600
        addi x2, x0, 1
        sw   x2, 0x18(x10)       # FUNC: pin 0 dikendalikan PWM
        addi x1, x0, 0xE0
        sw   x1, 0x04(x10)       # DIR: pin 5, 6, 7 keluaran

        addi x1, x0, 99
        sw   x1, 0x108(x10)      # PWM: satu putaran 100 detak
        sw   x1, 0x304(x10)      # timer 0: satu putaran 100 langkah
        addi x1, x0, 50
        sw   x1, 0x120(x10)      # PWM kanal 0 menyala separuh waktu

        lui  x1, 0x54            # selama pin 5 = 1: hentikan PWM, nyalakan pin 6
        addi x1, x1, 0x095
        sw   x1, 0x610(x10)      # aturan 0
        lui  x1, 0x38            # timer 0 satu putaran: balik pin 7
        addi x1, x1, 0x0A0
        sw   x1, 0x614(x10)      # aturan 1

        sw   x2, 0x100(x10)      # PWM jalan
        addi x1, x0, 2
        sw   x1, 0x300(x10)      # timer 0 jalan, 1 langkah = 8 detak

        addi x3, x0, 0x20        # pin 5
        addi x4, x0, 0x40        # pin 6
        addi x5, x0, 4           # sisa giliran

tunggu: lw   x6, 0x08(x10)       # IN
        and  x6, x6, x3
        beq  x6, x0, tunggu
        sw   x3, 0x0C(x10)       # SET pin 5: baru sekarang program tahu
lepas:  lw   x6, 0x08(x10)
        and  x6, x6, x3
        bne  x6, x0, lepas
        sw   x3, 0x10(x10)       # CLR pin 5
        sw   x4, 0x10(x10)       # CLR pin 6
        sw   x2, 0x100(x10)      # PWM jalan lagi
        addi x5, x5, -1
        bne  x5, x0, tunggu
        ebreak                   # CPU berhenti, aksi otomatis tidak
