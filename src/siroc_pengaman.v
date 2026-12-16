// Pengaman SiroC: batas nyala pin dan kunci aturan, supaya keluaran tetap aman walaupun
// programnya salah.
//
//   alamat      nama    fungsi
//   0x00        STATUS  bit i = kanal i sedang memutus pinnya. Tulis 1 = sambung lagi,
//                       hanya diterima kalau pin sudah istirahat (lihat di bawah).
//   0x04        KUNCI   tulis 1 = kunci; hanya reset chip yang bisa membukanya.
//                       bit 0  pengaturan kanal pengaman ini
//                       bit 1  aturan aksi otomatis
//                       bit 2  CTRL, TOP, dan CMP timer 0 (COUNT tetap bisa ditulis)
//   0x10 + 4*i  KANAL   pengaturan kanal i, ditulis utuh 32 bit (sw), terbaca 0:
//                       bit 7:0    pin keluaran yang dijaga, 0 = kanal tidak dipakai
//                       bit 8      SATUAN: 0 = 1.024 detak (25,6 us pada 40 MHz)
//                                          1 = 1.048.576 detak (26,2 ms)
//                       bit 31:16  BATAS: lama nyala terpanjang, dalam satuan
//
// Waktu dibagi menjadi satuan-satuan. Sebuah satuan dihitung "nyala" kalau salah satu pin
// yang dijaga pernah bernilai 1 di dalamnya, sehingga PWM yang periodenya lebih pendek dari
// satu satuan juga terhitung nyala terus. Setelah BATAS satuan nyala berturut-turut, pin
// diputus: nyala terpanjang antara BATAS-1 dan BATAS satuan. Satu satuan penuh tanpa nyala
// mengembalikan hitungan ke 0.
//
// Pin yang sudah diputus tetap mati, apa pun yang dilakukan program, PWM, jadwal, atau aksi
// otomatis. Untuk menyambungnya lagi, program harus berhenti meminta pin itu menyala selama
// minimal satu satuan penuh, lalu menulis STATUS. Program yang macet dan terus meminta
// nyala tidak bisa menyambungnya.

`default_nettype none

module siroc_pengaman #(
    parameter CHANNELS = 2          // 1 sampai 8
) (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        sel,
    input  wire [5:0]  addr,        // nomor kata: alamat byte dibagi 4
    input  wire [3:0]  wmask,
    input  wire [31:0] wdata,
    output reg  [31:0] rdata,

    input  wire        tick_fast,   // 1 selama satu detak, tiap 1.024 detak
    input  wire        tick_slow,   // 1 selama satu detak, tiap 1.048.576 detak
    input  wire [7:0]  pin_req,     // nilai pin yang diminta, sebelum diputus
    output reg  [7:0]  pin_cut,     // 1 = paksa pin ini mati
    output wire        lock_aksi,
    output wire        lock_tim0
);

    reg [2:0]          kunci;
    reg [7:0]          pins   [0:CHANNELS-1];
    reg [15:0]         batas  [0:CHANNELS-1];
    reg [15:0]         hitung [0:CHANNELS-1];
    reg [CHANNELS-1:0] lambat, pernah, putus;
    reg [CHANNELS-1:0] we_kanal, kini, tick;
    integer i, k, n;                // satu penghitung untuk tiap blok always

    wire we_word   = sel && (&wmask);
    wire we_status = sel && addr == 6'd0 && wmask[0];
    wire we_kunci  = sel && addr == 6'd1 && wmask[0];

    always @(*) begin
        for (i = 0; i < CHANNELS; i = i + 1) begin
            we_kanal[i] = we_word && addr == 4 + i && !kunci[0];
            kini[i]     = |(pin_req & pins[i]);
            tick[i]     = lambat[i] ? tick_slow : tick_fast;
        end
    end

    always @(*) begin
        pin_cut = 8'd0;
        for (k = 0; k < CHANNELS; k = k + 1)
            if (putus[k]) pin_cut = pin_cut | pins[k];
    end

    always @(posedge clk) begin
        for (n = 0; n < CHANNELS; n = n + 1) begin
            if (!rst_n) begin
                pins[n]   <= 8'd0;
                lambat[n] <= 1'b0;
                batas[n]  <= 16'd0;
            end else if (we_kanal[n]) begin
                pins[n]   <= wdata[7:0];
                lambat[n] <= wdata[8];
                batas[n]  <= wdata[31:16];
            end

            if (!rst_n || we_kanal[n]) begin
                hitung[n] <= 16'd0;
                pernah[n] <= 1'b0;
                putus[n]  <= 1'b0;
            end else begin
                pernah[n] <= !tick[n] && (pernah[n] || kini[n]);
                if (tick[n]) begin
                    if (!(pernah[n] || kini[n]))
                        hitung[n] <= 16'd0;
                    else if (hitung[n] == 16'd0 || hitung[n] < batas[n])
                        hitung[n] <= hitung[n] + 16'd1;
                end
                // Sambung lagi hanya kalau satuan terakhir dan yang sedang berjalan
                // tidak meminta nyala. Pemutusan menang atas penyambungan.
                if (tick[n] && (pernah[n] || kini[n]) && {1'b0, hitung[n]} + 17'd1 >= {1'b0, batas[n]})
                    putus[n] <= 1'b1;
                else if (we_status && wdata[n] && hitung[n] == 16'd0 && !pernah[n] && !kini[n])
                    putus[n] <= 1'b0;
            end
        end

        if (!rst_n)        kunci <= 3'd0;
        else if (we_kunci) kunci <= kunci | wdata[2:0];
    end

    assign lock_aksi = kunci[1];
    assign lock_tim0 = kunci[2];

    always @(*) begin
        rdata = 32'd0;
        if (addr == 6'd0) rdata[CHANNELS-1:0] = putus;
        if (addr == 6'd1) rdata[2:0] = kunci;
    end

endmodule

`default_nettype wire
