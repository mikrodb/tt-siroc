// Register SiroC: 16 register 32-bit (RV32E), x0 sampai x15.
//
// Satu jalur baca dan satu jalur tulis. Instruksi seperti
//   add x3, x1, x2
// membaca dua register, jadi CPU memakai jalur bacanya dua kali.
//
//  - Baca : langsung, tanpa menunggu clk.
//  - Tulis: we dan rd diberikan sebelum clk naik, wdata menyusul setelah clk naik itu
//           dan sudah harus tenang sebelum clk turun.
//  - x0   : selalu 0. Tulisan ke x0 diabaikan.
//  - Tidak ada reset: isi awal x1..x15 tidak menentu, program wajib mengisinya
//    dulu. RISC-V mengizinkan ini, dan luasnya jadi lebih kecil.
//
// Isinya disimpan di latch, bukan flip-flop. Latch ibarat pintu: selama terbuka,
// nilainya mengikuti wdata; begitu ditutup, nilai terakhir tersimpan. Luasnya sekitar
// setengah flip-flop dengan pemilih "tahan atau tulis".
//
// Pintunya terbuka selama clk = 1 dan menutup saat clk turun, di tengah detak. wdata
// datang dari flip-flop, jadi baru berubah lagi pada clk naik berikutnya. Jarak setengah
// detak itu yang menjaga datanya; kalau pintu menutup tepat saat clk naik, alat layout
// terpaksa memasang satu penyangga penunda di setiap bit.
//
// Keputusan "pintu mana yang dibuka" ditahan oleh latch kecil yang hanya terbuka saat
// clk = 0, supaya diam selama pintu terbuka. Tiap register punya penahannya sendiri,
// jadi clk hanya bertemu satu gerbang AND. Dengan satu penahan bersama sebelum pemilih
// nomor, sintesis mencampur clk ke dalam pemilih itu, dan pintu register lain sempat
// terbuka sekejap saat clk turun.

`default_nettype none

module siroc_regfile (
    input  wire        clk,
    input  wire        we,      // 1 = tulis pada clk naik berikutnya
    input  wire [3:0]  rd,      // nomor register tujuan
    input  wire [31:0] wdata,   // data yang ditulis, setelah clk naik itu
    input  wire [3:0]  rs,      // nomor register yang dibaca
    output wire [31:0] rdata
);

    // Hanya 15 register yang disimpan. x0 tidak butuh tempat.
    wire [31:0] regs [0:15];
    assign regs[0] = 32'd0;

    genvar g;
    generate
        for (g = 1; g < 16; g = g + 1) begin : simpan
            reg        pilih;
            always_latch if (!clk) pilih = we && rd == g;
            wire       buka = clk && pilih;
            reg [31:0] nilai;
            always_latch if (buka) nilai = wdata;
            assign regs[g] = nilai;
        end
    endgenerate

    assign rdata = regs[rs];

endmodule

`default_nettype wire
