// Decoder SiroC: menerjemahkan instruksi RV32E 32-bit menjadi sinyal kendali.
// Murni kombinasional.
//
// Yang dikerjakan ALU untuk tiap jenis instruksi:
//   OP, OP-IMM   hitungan yang diminta
//   LOAD, STORE  alamat memori    = rs1 + imm
//   JAL          alamat tujuan    = pc  + imm
//   JALR         alamat tujuan    = rs1 + imm
//   AUIPC        pc + imm
//   LUI          0 + imm          (rs1 dipaksa ke x0)
//   BRANCH       membandingkan rs1 dan rs2 (tujuan pc + imm dihitung di core)
//   CSR          tidak dipakai; nomor CSR ikut lewat b = imm, nilai rs1 lewat a
//
// SYSTEM yang dikenal: ECALL, EBREAK, MRET, WFI (tidak melakukan apa-apa), dan
// keenam instruksi CSR (CSRRW, CSRRS, CSRRC, dan versi angka langsungnya).

`default_nettype none

module siroc_decoder (
    input  wire [31:0] instr,

    output wire [3:0]  rd,
    output wire [3:0]  rs1,
    output wire [3:0]  rs2,
    output reg  [31:0] imm,       // angka yang tertanam di instruksi
    output wire [2:0]  funct3,    // ukuran load/store dan jenis percabangan

    output reg  [3:0]  alu_op,
    output wire        alu_a_pc,  // masukan a ALU: 1 = pc,  0 = rs1
    output wire        alu_b_imm, // masukan b ALU: 1 = imm, 0 = rs2

    output wire        reg_we,    // hasil ditulis ke rd
    output wire        is_load,
    output wire        is_store,
    output wire        is_branch,
    output wire        is_jal,
    output wire        is_jalr,
    output wire        is_system, // ECALL atau EBREAK: CPU berhenti
    output wire        is_csr,    // CSRRW, CSRRS, CSRRC, CSRRWI, CSRRSI, CSRRCI
    output wire        is_mret,   // kembali dari penanganan interupsi
    output wire        illegal    // instruksi tidak dikenal
);

    localparam [6:0] OP_LUI    = 7'b0110111,
                     OP_AUIPC  = 7'b0010111,
                     OP_JAL    = 7'b1101111,
                     OP_JALR   = 7'b1100111,
                     OP_BRANCH = 7'b1100011,
                     OP_LOAD   = 7'b0000011,
                     OP_STORE  = 7'b0100011,
                     OP_IMM    = 7'b0010011,
                     OP_REG    = 7'b0110011,
                     OP_FENCE  = 7'b0001111,
                     OP_SYSTEM = 7'b1110011;

    wire [6:0] opcode = instr[6:0];
    wire [6:0] funct7 = instr[31:25];
    assign     funct3 = instr[14:12];

    // Posisi nomor register selalu sama di semua instruksi RISC-V.
    assign rd  = instr[10:7];
    assign rs1 = (opcode == OP_LUI) ? 4'd0 : instr[18:15];
    assign rs2 = instr[23:20];

    // --- Imm: potongan bitnya teracak, tetapi bit tanda selalu instr[31] ---
    wire [31:0] imm_i = {{20{instr[31]}}, instr[31:20]};
    wire [31:0] imm_s = {{20{instr[31]}}, instr[31:25], instr[11:7]};
    wire [31:0] imm_b = {{19{instr[31]}}, instr[31], instr[7], instr[30:25], instr[11:8], 1'b0};
    wire [31:0] imm_u = {instr[31:12], 12'b0};
    wire [31:0] imm_j = {{11{instr[31]}}, instr[31], instr[19:12], instr[20], instr[30:21], 1'b0};

    always @(*) begin
        case (opcode)
            OP_STORE:         imm = imm_s;
            OP_BRANCH:        imm = imm_b;
            OP_LUI, OP_AUIPC: imm = imm_u;
            OP_JAL:           imm = imm_j;
            default:          imm = imm_i;
        endcase
    end

    // --- Apakah instruksi ini sah? ---
    reg legal;      // opcode, funct3, dan funct7 dikenal
    reg uses_rd, uses_rs1, uses_rs2;

    always @(*) begin
        legal    = 1'b0;
        uses_rd  = 1'b0;
        uses_rs1 = 1'b0;
        uses_rs2 = 1'b0;
        case (opcode)
            OP_LUI, OP_AUIPC, OP_JAL: begin
                legal   = 1'b1;
                uses_rd = 1'b1;
            end
            OP_JALR: begin
                legal    = (funct3 == 3'b000);
                uses_rd  = 1'b1;
                uses_rs1 = 1'b1;
            end
            OP_BRANCH: begin  // BEQ BNE BLT BGE BLTU BGEU
                legal    = (funct3[2:1] != 2'b01);
                uses_rs1 = 1'b1;
                uses_rs2 = 1'b1;
            end
            OP_LOAD: begin    // LB LH LW LBU LHU
                legal    = (funct3[1:0] != 2'b11) && (funct3 != 3'b110);
                uses_rd  = 1'b1;
                uses_rs1 = 1'b1;
            end
            OP_STORE: begin   // SB SH SW
                legal    = !funct3[2] && (funct3[1:0] != 2'b11);
                uses_rs1 = 1'b1;
                uses_rs2 = 1'b1;
            end
            OP_IMM: begin     // funct7 hanya bermakna untuk geseran
                case (funct3)
                    3'b001:  legal = (funct7 == 7'b0000000);
                    3'b101:  legal = (funct7 == 7'b0000000) || (funct7 == 7'b0100000);
                    default: legal = 1'b1;
                endcase
                uses_rd  = 1'b1;
                uses_rs1 = 1'b1;
            end
            OP_REG: begin     // funct7 = 0100000 hanya untuk SUB dan SRA
                legal    = (funct7 == 7'b0000000) ||
                           (funct7 == 7'b0100000 && (funct3 == 3'b000 || funct3 == 3'b101));
                uses_rd  = 1'b1;
                uses_rs1 = 1'b1;
                uses_rs2 = 1'b1;
            end
            OP_FENCE:         // tidak melakukan apa-apa di CPU sederhana
                legal = (funct3 == 3'b000);
            OP_SYSTEM:
                if (funct3 == 3'b000)       // ECALL, EBREAK, MRET, WFI
                    legal = (instr == 32'h00000073) || (instr == 32'h00100073) ||
                            (instr == 32'h30200073) || (instr == 32'h10500073);
                else begin                  // CSR; funct3 = 100 tidak dipakai
                    legal    = (funct3 != 3'b100);
                    uses_rd  = 1'b1;
                    uses_rs1 = !funct3[2];  // versi "i": kolom rs1 berisi angka 0..31
                end
            default: ;
        endcase
    end

    // RV32E hanya punya x0..x15, jadi bit ke-5 nomor register harus 0.
    wire bad_reg = (uses_rd  && instr[11]) ||
                   (uses_rs1 && instr[19]) ||
                   (uses_rs2 && instr[24]);

    assign illegal = !legal || bad_reg;
    wire   ok      = !illegal;

    // Instruksi tidak sah tidak boleh mengubah register, memori, atau pc.
    assign reg_we    = ok && uses_rd;
    assign is_load   = ok && (opcode == OP_LOAD);
    assign is_store  = ok && (opcode == OP_STORE);
    assign is_branch = ok && (opcode == OP_BRANCH);
    assign is_jal    = ok && (opcode == OP_JAL);
    assign is_jalr   = ok && (opcode == OP_JALR);
    assign is_system = ok && (opcode == OP_SYSTEM) && (funct3 == 3'b000) && !instr[29] && !instr[28];
    assign is_csr    = ok && (opcode == OP_SYSTEM) && (funct3 != 3'b000);
    assign is_mret   = ok && (opcode == OP_SYSTEM) && (funct3 == 3'b000) && instr[29];

    // --- Kendali ALU ---
    assign alu_a_pc  = (opcode == OP_AUIPC) || (opcode == OP_JAL);
    assign alu_b_imm = (opcode != OP_REG) && (opcode != OP_BRANCH);

    always @(*) begin
        case (opcode)
            OP_REG:    alu_op = {funct7[5], funct3};
            // Hati-hati: di ADDI, bit itu bagian dari imm, bukan tanda "SUB".
            OP_IMM:    alu_op = {funct7[5] && (funct3 == 3'b101), funct3};
            OP_BRANCH: case (funct3[2:1])
                           2'b10:   alu_op = 4'b0010;  // BLT, BGE   -> SLT
                           2'b11:   alu_op = 4'b0011;  // BLTU, BGEU -> SLTU
                           default: alu_op = 4'b1000;  // BEQ, BNE   -> SUB
                       endcase
            default:   alu_op = 4'b0000;               // ADD
        endcase
    end

endmodule

`default_nettype wire
