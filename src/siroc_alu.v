// ALU SiroC: bagian CPU yang menghitung.
// Murni kombinasional: tidak ada clk dan tidak ada yang diingat.
//
// op = {alt, funct3}. funct3 dan bit alt diambil langsung dari instruksi
// RISC-V, sehingga pembaca instruksi (decoder) nanti menjadi sederhana.
//
//   op    nama   hasil
//   0000  ADD    a + b
//   1000  SUB    a - b
//   x001  SLL    a digeser ke kiri
//   x010  SLT    1 jika a < b (bertanda: bisa negatif)
//   x011  SLTU   1 jika a < b (tak bertanda)
//   x100  XOR    a ^ b
//   0101  SRL    a digeser ke kanan, diisi 0
//   1101  SRA    a digeser ke kanan, diisi bit tanda
//   x110  OR     a | b
//   x111  AND    a & b

`default_nettype none

module siroc_alu (
    input  wire [31:0] a,
    input  wire [31:0] b,
    input  wire [3:0]  op,
    output reg  [31:0] y
);

    wire       alt    = op[3];
    wire [2:0] funct3 = op[2:0];

    // --- Satu penjumlah untuk ADD, SUB, SLT, dan SLTU ---
    // a - b dihitung sebagai a + (~b) + 1 (komplemen dua).
    // Hanya ADD yang tidak mengurangi.
    wire        sub = (funct3 != 3'b000) || alt;
    // "+ 1" dititipkan lewat satu bit tambahan di bawah: 1 + sub menghasilkan
    // carry tepat saat sub = 1. Dengan begitu cukup satu penjumlah, bukan dua.
    wire [33:0] total = {1'b0, a, 1'b1} + {1'b0, b ^ {32{sub}}, sub};
    wire [32:0] sum   = total[33:1];

    // Saat mengurangi, carry = 0 berarti a < b (tak bertanda).
    // Untuk bilangan bertanda: jika tandanya berbeda, yang negatif lebih kecil.
    wire ltu = ~sum[32];
    wire lt  = (a[31] != b[31]) ? a[31] : ltu;

    // --- Satu penggeser untuk SLL, SRL, dan SRA ---
    // Geser kiri = balik urutan bit, geser kanan, lalu balik lagi.
    wire left = (funct3 == 3'b001);
    wire fill = alt && !left && a[31];

    wire [31:0] a_rev, shifted_rev;
    wire [31:0] shift_in = left ? a_rev : a;

    // Lima tahap: geser 16, 8, 4, 2, 1. Kombinasinya mencakup 0 sampai 31.
    wire [31:0] s16 = b[4] ? {{16{fill}}, shift_in[31:16]} : shift_in;
    wire [31:0] s8  = b[3] ? {{8{fill}},  s16[31:8]}       : s16;
    wire [31:0] s4  = b[2] ? {{4{fill}},  s8[31:4]}        : s8;
    wire [31:0] s2  = b[1] ? {{2{fill}},  s4[31:2]}        : s4;
    wire [31:0] shifted = b[0] ? {fill, s2[31:1]}          : s2;

    genvar i;
    generate
        for (i = 0; i < 32; i = i + 1) begin : rev
            assign a_rev[i]       = a[31-i];
            assign shifted_rev[i] = shifted[31-i];
        end
    endgenerate

    // --- Pilih hasil ---
    always @(*) begin
        case (funct3)
            3'b000:  y = sum[31:0];       // ADD, SUB
            3'b001:  y = shifted_rev;     // SLL
            3'b010:  y = {31'b0, lt};     // SLT
            3'b011:  y = {31'b0, ltu};    // SLTU
            3'b100:  y = a ^ b;           // XOR
            3'b101:  y = shifted;         // SRL, SRA
            3'b110:  y = a | b;           // OR
            default: y = a & b;           // AND
        endcase
    end

endmodule

`default_nettype wire
