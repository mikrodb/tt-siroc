// Register SiroC: 16 register 32-bit (RV32E), x0 sampai x15.
//
// Dua jalur baca dan satu jalur tulis, karena instruksi seperti
//   add x3, x1, x2
// membaca dua register dan menulis satu register.
//
//  - Baca : langsung, tanpa menunggu clk.
//  - Tulis: terjadi saat clk naik, jika we = 1.
//  - x0   : selalu 0. Tulisan ke x0 diabaikan.
//  - Membaca register yang sedang ditulis memberi nilai LAMA sampai clk naik.
//  - Tidak ada reset: isi awal x1..x15 tidak menentu, program wajib mengisinya
//    dulu. RISC-V mengizinkan ini, dan luasnya jadi lebih kecil.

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

    // Hanya 15 register yang disimpan. x0 tidak butuh flip-flop.
    reg [31:0] regs [1:15];

    always @(posedge clk)
        if (we && rd != 4'd0)
            regs[rd] <= wdata;

    assign rdata1 = (rs1 == 4'd0) ? 32'd0 : regs[rs1];
    assign rdata2 = (rs2 == 4'd0) ? 32'd0 : regs[rs2];

endmodule

`default_nettype wire
