// Keluaran terjadwal SiroC: program menentukan pada detak ke berapa sebuah pin
// berubah, lalu perangkat keras yang melakukannya, tepat di detak itu.
//
//   alamat      nama    fungsi
//   0x00        NOW     jam chip: naik 1 setiap detak sejak reset (hanya baca)
//   0x04        STATUS  bit 0+i  BUSY  slot i masih menunggu waktunya (hanya baca)
//                       bit 8+i  LATE  jadwal slot i sudah lewat saat ditulis.
//                                      Tulis 1 = hapus.
//   0x08        CANCEL  tulis 1 di bit i = batalkan slot i
//   0x10 + 8*i  ACT     bit 7:0  pin mana saja
//                       bit 9:8  0 = tidak ada, 1 = nyalakan, 2 = matikan, 3 = balik
//   0x14 + 8*i  TIME    detak kejadiannya. Menulis TIME memasang slot i.
//
// Pin berubah pada detak saat NOW menjadi sama dengan TIME. ACT tetap tersimpan,
// jadi untuk mengulang cukup tulis TIME yang baru.
//
// Jarak terjauh 2^31 - 1 detak (53 detik pada 40 MHz). Lebih dari itu dianggap sudah
// lewat. Jadwal yang sudah lewat langsung dikerjakan dan LATE menyala, jadi tidak ada
// yang hilang diam-diam.
//
// ACT dan TIME hanya menerima tulisan 32 bit (sw), supaya jadwal tidak pernah
// terpasang dengan nilai setengah jadi. Keduanya terbaca 0.

`default_nettype none

module siroc_jadwal #(
    parameter SLOTS = 2             // 1 sampai 8, sekitar 2.100 um2 per slot
) (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        sel,
    input  wire [5:0]  addr,        // nomor kata: alamat byte dibagi 4
    input  wire [3:0]  wmask,
    input  wire [31:0] wdata,
    output reg  [31:0] rdata,

    // Perintah ke register OUT milik GPIO, berlaku di akhir detak ini
    output reg  [7:0]  pin_set,
    output reg  [7:0]  pin_clr,
    output reg  [7:0]  pin_tgl,
    output wire [SLOTS-1:0] irq,   // permintaan interupsi: slot i kosong (tidak BUSY)

    // Detak pelan untuk pengaman, diambil dari jam chip supaya tidak perlu pencacah lagi
    output wire        tick_fast,  // tiap 1.024 detak
    output wire        tick_slow   // tiap 1.048.576 detak
);

    reg  [31:0] now;
    wire [31:0] next = now + 32'd1;

    reg  [31:0]      waktu [0:SLOTS-1];
    reg  [9:0]       act   [0:SLOTS-1];
    reg  [SLOTS-1:0] busy, late;
    reg  [SLOTS-1:0] fresh;         // TIME baru ditulis di detak sebelumnya

    wire             we_word   = sel && (&wmask);
    wire             we_status = sel && addr == 6'd1 && wmask[1];
    wire             we_cancel = sel && addr == 6'd2 && wmask[0];
    reg  [SLOTS-1:0] we_act, we_time;

    // --- Sudah lewat? ---
    // Cukup diperiksa sekali, sedetak setelah TIME ditulis. Karena CPU hanya bisa
    // menulis satu slot per detak, satu pengurang dipakai bersama.
    reg  [31:0] checked;
    wire [31:0] ago  = now - checked;
    wire        past = !ago[31];

    // --- Siapa yang waktunya tiba ---
    reg [SLOTS-1:0] fire;
    integer i, j, k, n;             // satu penghitung untuk tiap blok always

    always @(*) begin
        checked = 32'd0;
        for (i = 0; i < SLOTS; i = i + 1) begin
            we_act[i]  = we_word && addr == 4 + 2 * i;
            we_time[i] = we_word && addr == 5 + 2 * i;
            checked    = checked | (waktu[i] & {32{fresh[i]}});
        end
    end

    always @(*) begin
        for (j = 0; j < SLOTS; j = j + 1)
            fire[j] = busy[j] && (waktu[j] == next || (fresh[j] && past));
    end

    always @(*) begin
        pin_set = 8'd0;
        pin_clr = 8'd0;
        pin_tgl = 8'd0;
        for (k = 0; k < SLOTS; k = k + 1) begin
            if (fire[k] && act[k][9:8] == 2'd1) pin_set = pin_set | act[k][7:0];
            if (fire[k] && act[k][9:8] == 2'd2) pin_clr = pin_clr | act[k][7:0];
            if (fire[k] && act[k][9:8] == 2'd3) pin_tgl = pin_tgl ^ act[k][7:0];
        end
    end

    always @(posedge clk) begin
        for (n = 0; n < SLOTS; n = n + 1) begin
            if (we_act[n])  act[n]   <= wdata[9:0];
            if (we_time[n]) waktu[n] <= wdata;
        end
        if (!rst_n) begin
            now   <= 32'd0;
            busy  <= {SLOTS{1'b0}};
            late  <= {SLOTS{1'b0}};
            fresh <= {SLOTS{1'b0}};
        end else begin
            now   <= next;
            fresh <= we_time;
            busy  <= we_time | (busy & ~fire & ~(we_cancel ? wdata[SLOTS-1:0] : {SLOTS{1'b0}}));
            late  <= (fresh & busy & {SLOTS{past}}) |
                     (late & ~(we_status ? wdata[8 +: SLOTS] : {SLOTS{1'b0}}));
        end
    end

    always @(*) begin
        rdata = 32'd0;
        case (addr)
            6'd0: rdata = now;
            6'd1: begin
                rdata[SLOTS-1:0]  = busy;
                rdata[8 +: SLOTS] = late;
            end
            default: ;
        endcase
    end

    assign irq = ~busy;
    assign tick_fast = &now[9:0];
    assign tick_slow = &now[19:0];

endmodule

`default_nettype wire
