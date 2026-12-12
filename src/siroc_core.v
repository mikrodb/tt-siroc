// Inti CPU SiroC: RV32E, satu instruksi per detak.
//
// Dalam satu detak:
//   ambil instruksi -> decoder -> baca register -> ALU -> memori -> tulis hasil
// Saat clk naik, hasil disimpan dan PC pindah ke instruksi berikutnya.
//
// stall = 1 : memori belum siap. CPU menahan semuanya; akses memori dianggap
//             terjadi hanya pada clk naik ketika stall = 0.
// halted    : CPU berhenti sampai reset. Penyebabnya ECALL/EBREAK (trap = 0)
//             atau kesalahan (trap = 1): instruksi tidak dikenal atau alamat
//             yang tidak rata (misalnya lw dari alamat 2).

`default_nettype none

module siroc_core (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        stall,

    // Memori program
    output wire [31:0] imem_addr,
    input  wire [31:0] imem_rdata,

    // Memori data
    output wire [31:0] dmem_addr,
    output wire        dmem_re,     // membaca
    output wire [3:0]  dmem_wmask,  // byte mana yang ditulis, 0 = tidak menulis
    output wire [31:0] dmem_wdata,
    input  wire [31:0] dmem_rdata,

    output reg         halted,
    output reg         trap
);

    reg [31:0] pc;
    assign imem_addr = pc;

    // --- Decoder ---
    wire [3:0]  rd, rs1, rs2, alu_op;
    wire [31:0] imm;
    wire [2:0]  funct3;
    wire        alu_a_pc, alu_b_imm, reg_we;
    wire        is_load, is_store, is_branch, is_jal, is_jalr, is_system, illegal;

    siroc_decoder u_decoder (
        .instr(imem_rdata), .rd(rd), .rs1(rs1), .rs2(rs2), .imm(imm), .funct3(funct3),
        .alu_op(alu_op), .alu_a_pc(alu_a_pc), .alu_b_imm(alu_b_imm), .reg_we(reg_we),
        .is_load(is_load), .is_store(is_store), .is_branch(is_branch), .is_jal(is_jal),
        .is_jalr(is_jalr), .is_system(is_system), .illegal(illegal)
    );

    // --- Register ---
    wire [31:0] rdata1, rdata2;
    reg  [31:0] wdata;
    wire        commit;  // instruksi ini benar-benar diselesaikan

    siroc_regfile u_regfile (
        .clk(clk), .we(commit && reg_we), .rd(rd), .wdata(wdata),
        .rs1(rs1), .rs2(rs2), .rdata1(rdata1), .rdata2(rdata2)
    );

    // --- ALU ---
    wire [31:0] alu_y;

    siroc_alu u_alu (
        .a(alu_a_pc ? pc : rdata1),
        .b(alu_b_imm ? imm : rdata2),
        .op(alu_op),
        .y(alu_y)
    );

    // --- PC berikutnya ---
    // Cabang: funct3[2] = 0 -> BEQ/BNE, 1 -> jawaban SLT/SLTU di alu_y[0].
    // funct3[0] = 1 membalik syaratnya (BNE, BGE, BGEU).
    wire        cond  = funct3[2] ? alu_y[0] : (alu_y == 32'd0);
    wire        taken = is_branch && (cond != funct3[0]);
    wire        jump  = is_jal || is_jalr;
    wire [31:0] pc_plus4 = pc + 32'd4;
    wire [31:0] target   = jump ? {alu_y[31:1], 1'b0} : pc + imm;
    wire        redirect = jump || taken;

    // --- Alamat tidak rata ---
    wire bad_mem = (is_load || is_store) &&
                   ((funct3[1:0] == 2'b01 && alu_y[0]) ||
                    (funct3[1:0] == 2'b10 && alu_y[1:0] != 2'b00));
    wire bad_pc  = redirect && target[1];

    wire fault  = illegal || bad_mem || bad_pc;
    wire active = rst_n && !halted;
    assign commit = active && !stall && !fault;

    // --- Memori data ---
    // Byte dan setengah kata disalin ke semua jalur; wmask memilih yang dipakai.
    wire [1:0] lane = alu_y[1:0];
    reg  [3:0] mask;

    assign dmem_addr  = alu_y;
    assign dmem_re    = active && is_load && !fault;
    assign dmem_wmask = (active && is_store && !fault) ? mask : 4'b0000;
    assign dmem_wdata = (funct3[1:0] == 2'b00) ? {4{rdata2[7:0]}}  :
                        (funct3[1:0] == 2'b01) ? {2{rdata2[15:0]}} : rdata2;

    always @(*) begin
        case (funct3[1:0])
            2'b00:   mask = 4'b0001 << lane;
            2'b01:   mask = 4'b0011 << lane;
            default: mask = 4'b1111;
        endcase
    end

    // Geser byte yang diminta ke bawah, lalu perpanjang tandanya
    // (funct3[2] = 1 berarti LBU/LHU: diisi 0).
    wire [15:0] half = lane[1] ? dmem_rdata[31:16] : dmem_rdata[15:0];
    wire [7:0]  bite = lane[0] ? half[15:8] : half[7:0];
    reg  [31:0] load_value;

    always @(*) begin
        case (funct3[1:0])
            2'b00:   load_value = {{24{bite[7]  && !funct3[2]}}, bite};
            2'b01:   load_value = {{16{half[15] && !funct3[2]}}, half};
            default: load_value = dmem_rdata;
        endcase
    end

    // --- Hasil yang ditulis ke register ---
    always @(*) begin
        if (is_load)   wdata = load_value;
        else if (jump) wdata = pc_plus4;    // alamat kembali
        else           wdata = alu_y;
    end

    // --- Yang diingat CPU (selain isi register) ---
    always @(posedge clk) begin
        if (!rst_n) begin
            pc     <= 32'd0;
            halted <= 1'b0;
            trap   <= 1'b0;
        end else if (!halted && !stall) begin
            if (fault || is_system) begin
                halted <= 1'b1;             // pc tetap menunjuk penyebabnya
                trap   <= fault;
            end else
                pc <= redirect ? target : pc_plus4;
        end
    end

endmodule

`default_nettype wire
