// Register SiroC: 16 register 32-bit (RV32E), x0 sampai x15.
//
// Dua jalur baca dan satu jalur tulis, karena instruksi seperti
//   add x3, x1, x2
// membaca dua register dan menulis satu register.
//
//  - Baca : langsung, tanpa menunggu clk.
//  - Tulis: di paruh kedua detak (clk = 0), jika we = 1.
//  - x0   : selalu 0. Tulisan ke x0 diabaikan.
//  - Tidak ada reset: isi awal x1..x15 tidak menentu, program wajib mengisinya
//    dulu. RISC-V mengizinkan ini, dan luasnya jadi lebih kecil.
//
// Isinya disimpan di latch, bukan flip-flop. Latch ibarat pintu: selama terbuka,
// nilainya mengikuti wdata; begitu ditutup, nilai terakhir tersimpan. Luasnya sekitar
// setengah flip-flop dengan pemilih "tahan atau tulis".
//
// Syaratnya: we, rd, dan wdata harus datang langsung dari flip-flop (clk naik).
// Ketiganya berubah sesaat setelah clk naik, saat semua pintu tertutup, lalu sudah
// tenang ketika pintunya dibuka pada clk turun. Pintu menutup lagi saat clk naik,
// sebelum nilai berikutnya datang.

`default_nettype none

module siroc_regfile (
    input  wire        clk,
    input  wire        we,      // 1 = tulis
    input  wire [3:0]  rd,      // nomor register tujuan
    input  wire [31:0] wdata,   // data yang ditulis
    input  wire [3:0]  rs1,     // nomor register yang dibaca, jalur 1
    input  wire [3:0]  rs2,     // nomor register yang dibaca, jalur 2
    output wire [31:0] rdata1,
    output wire [31:0] rdata2
);

    // Hanya 15 register yang disimpan. x0 tidak butuh tempat.
    wire [31:0] regs [0:15];
    assign regs[0] = 32'd0;

    genvar g;
    generate
        for (g = 1; g < 16; g = g + 1) begin : simpan
            wire       buka = !clk && we && rd == g;
            reg [31:0] nilai;
            always_latch if (buka) nilai = wdata;
            assign regs[g] = nilai;
        end
    endgenerate

    assign rdata1 = regs[rs1];
    assign rdata2 = regs[rs2];

endmodule

`default_nettype wire
