// Timer SiroC: pencacah yang naik 1 setiap langkah, dari 0 sampai TOP, lalu
// kembali ke 0. Dipakai dua kali: WIDTH = 8 (hemat) dan WIDTH = 16 dengan
// CAPTURE = 1 (bisa mencatat kapan sebuah pin berubah).
//
//   alamat  nama    fungsi
//   0x00    CTRL    bit 2:0  CLKSEL  lama satu langkah, sama dengan ATmega:
//                            0 berhenti     1 = 1 detak      2 = 8 detak
//                            3 = 64 detak   4 = 256 detak    5 = 1024 detak
//                            6 = tepi turun pin luar         7 = tepi naik pin luar
//                   bit 3    ONCE    berhenti sendiri setelah satu putaran
//                   bit 5:4  CAPSEL  catat COUNT saat pin naik (1), turun (2),
//                            atau keduanya (3); 0 = tidak mencatat
//                   bit 6    CAPCLR  setelah mencatat, mulai lagi dari 0
//   0x04    TOP     satu putaran = TOP + 1 langkah
//   0x08    COUNT   hitungan saat ini; bisa ditulis
//   0x0C    CMP     pembanding
//   0x10    STATUS  bit 0 OVF: satu putaran selesai. bit 1 MATCH: langkah CMP
//                   selesai. bit 2 CAPTURED: ada catatan baru. Tulis 1 = hapus.
//   0x14    CAPTURE catatan terakhir
//
// Pembagi detak mulai dari 0 saat timer dijalankan atau COUNT ditulis, jadi putaran
// pertama pun tepat (TOP + 1) x pembagi detak. Di ATmega pembaginya dipakai bersama
// dan terus berjalan, sehingga langkah pertamanya bisa lebih pendek.

`default_nettype none

module siroc_timer #(
    parameter WIDTH   = 16,
    parameter CAPTURE = 1
) (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        sel,        // CPU mengakses blok ini
    input  wire [5:0]  addr,       // nomor kata: alamat byte dibagi 4
    input  wire [3:0]  wmask,
    input  wire [31:0] wdata,
    output reg  [31:0] rdata,
    input  wire        lock,       // 1 = CTRL, TOP, dan CMP tidak bisa diubah (pengaman)

    // Pin luar, sudah diselaraskan dengan clk
    input  wire        ext,        // sumber langkah untuk CLKSEL 6 dan 7
    input  wire        cap,        // pin yang dicatat

    // Aksi otomatis
    input  wire        hw_restart, // mulai lagi dari 0
    output wire        ev_wrap,    // kejadian: satu putaran selesai
    output wire        ev_match,   // kejadian: langkah CMP selesai
    output wire        ev_cap,     // kejadian: COUNT dicatat
    output wire [2:0]  irq         // permintaan interupsi: {CAPTURED, MATCH, OVF}
);

    reg [2:0]       clksel;
    reg             once, cap_clr;
    reg [1:0]       cap_sel;
    reg [WIDTH-1:0] top, count, cmp, captured_count;
    reg             ovf, match, captured;
    reg [9:0]       presc;
    reg             ext_old, cap_old;

    // --- Tulisan CPU, per byte ---
    wire [15:0]      mask16 = {{8{wmask[1]}}, {8{wmask[0]}}};
    wire [WIDTH-1:0] mask   = mask16[WIDTH-1:0];
    wire [WIDTH-1:0] w      = wdata[WIDTH-1:0];

    wire we_ctrl   = sel && addr == 6'd0 && wmask[0] && !lock;
    wire we_top    = sel && addr == 6'd1 && !lock;
    wire we_count  = sel && addr == 6'd2 && (mask != {WIDTH{1'b0}});
    wire we_cmp    = sel && addr == 6'd3 && !lock;
    wire we_status = sel && addr == 6'd4 && wmask[0];

    // --- Kapan melangkah ---
    reg tick;
    always @(*) begin
        case (clksel)
            3'd0: tick = 1'b0;
            3'd1: tick = 1'b1;
            3'd2: tick = &presc[2:0];
            3'd3: tick = &presc[5:0];
            3'd4: tick = &presc[7:0];
            3'd5: tick = &presc[9:0];
            3'd6: tick = ext_old && !ext;
            3'd7: tick = !ext_old && ext;
        endcase
    end

    // ">=" dan bukan "==", supaya TOP boleh diperkecil di tengah jalan.
    wire             at_top = (count >= top);
    wire [WIDTH-1:0] next   = !tick  ? count :
                              at_top ? {WIDTH{1'b0}} : count + {{(WIDTH-1){1'b0}}, 1'b1};
    wire             wrap   = tick && at_top;

    wire cap_hit = (cap_sel[0] && cap && !cap_old) || (cap_sel[1] && !cap && cap_old);
    wire restart = (cap_hit && cap_clr) || hw_restart;
    wire at_cmp  = tick && count == cmp;

    assign ev_wrap  = wrap;
    assign ev_match = at_cmp;
    assign ev_cap   = cap_hit;

    always @(posedge clk) begin
        if (!rst_n) begin
            clksel  <= 3'd0;
            once    <= 1'b0;
            top     <= {WIDTH{1'b1}};
            count   <= {WIDTH{1'b0}};
            cmp     <= {WIDTH{1'b0}};
            presc   <= 10'd0;
            ovf     <= 1'b0;
            match   <= 1'b0;
            ext_old <= 1'b0;
        end else begin
            ext_old <= ext;

            if (we_ctrl)           {once, clksel} <= wdata[3:0];
            else if (wrap && once) clksel <= 3'd0;

            if (we_top) top <= (top & ~mask) | (w & mask);
            if (we_cmp) cmp <= (cmp & ~mask) | (w & mask);

            if (we_count)     count <= (count & ~mask) | (w & mask);
            else if (restart) count <= {WIDTH{1'b0}};
            else              count <= next;

            if (clksel == 3'd0 || we_count || restart || (we_ctrl && wdata[2:0] != clksel))
                presc <= 10'd0;
            else
                presc <= presc + 10'd1;

            // Kejadian baru menang atas penghapusan, supaya tidak ada yang terlewat.
            ovf   <= wrap                   || (ovf   && !(we_status && wdata[0]));
            match <= at_cmp                 || (match && !(we_status && wdata[1]));
        end
    end

    // --- Pencatat --- (CAPTURE = 0: selalu 0, dan sintesis membuangnya)
    always @(posedge clk) begin
        if (!rst_n || CAPTURE == 0) begin
            cap_sel        <= 2'd0;
            cap_clr        <= 1'b0;
            cap_old        <= 1'b0;
            captured       <= 1'b0;
            captured_count <= {WIDTH{1'b0}};
        end else begin
            cap_old <= cap;
            if (we_ctrl) {cap_clr, cap_sel} <= wdata[6:4];
            // "next", bukan "count": langkah di detak ini ikut terhitung.
            if (cap_hit) captured_count <= next;
            captured <= cap_hit || (captured && !(we_status && wdata[2]));
        end
    end

    always @(*) begin
        rdata = 32'd0;
        case (addr)
            6'd0:    rdata[6:0]       = {cap_clr, cap_sel, once, clksel};
            6'd1:    rdata[WIDTH-1:0] = top;
            6'd2:    rdata[WIDTH-1:0] = count;
            6'd3:    rdata[WIDTH-1:0] = cmp;
            6'd4:    rdata[2:0]       = {captured, match, ovf};
            6'd5:    rdata[WIDTH-1:0] = captured_count;
            default: ;
        endcase
    end

    assign irq = {captured, match, ovf};

endmodule

`default_nettype wire
