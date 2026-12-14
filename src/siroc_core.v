// Inti CPU SiroC: RV32E, empat tahap per instruksi.
//
//   tahap 1 (2 detak):  instruksi -> decoder -> baca rs1, lalu rs2 -> [simpan]
//   tahap 2 (exec = 1): [simpan] -> ALU -> [hasil ALU]
//   tahap 3 (mem = 1):  [hasil ALU] -> memori dan periferal -> [hasil], PC pindah
//   tahap 4 (wb_we = 1): [hasil] -> register CPU, hanya jika ada yang ditulis
//
// Semuanya tidak tumpang tindih: instruksi berikutnya baru dibaca setelah yang
// sekarang selesai, jadi tidak ada konflik data. Tujuannya memendekkan jalur
// sinyal per detak, bukan menambah jumlah instruksi per detak.
//
// rs1 dan rs2 dibaca bergantian lewat satu pemilih 16-ke-1. Pemilih kedua akan menambah
// ribuan sambungan kabel, sedangkan satu detak ekstra hampir tidak terasa: mengambil
// instruksi dari flash saja butuh lebih dari 100 detak.
//
// imem_ready = 1 : imem_rdata sudah sah. Nilainya harus tetap sampai selesai.
// stall = 1      : memori data belum siap, tahap 3 menunggu. Akses memori
//                  terjadi hanya pada clk naik ketika retire = 1.
// halted    : CPU berhenti sampai reset. Penyebabnya ECALL/EBREAK (trap = 0)
//             atau kesalahan (trap = 1): instruksi tidak dikenal atau alamat
//             yang tidak rata (misalnya lw dari alamat 2).

`default_nettype none

module siroc_core (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        imem_ready,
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

    output wire        retire,      // satu instruksi selesai pada clk naik ini
    output reg         halted,
    output reg         trap
);

    reg [31:0] pc;
    assign imem_addr = pc;

    // ======================= Tahap 1 =======================

    // --- Decoder --- (akhiran _d: hasil decoder, belum disimpan)
    wire [3:0]  rd_d, rs1, rs2, alu_op_d;
    wire [31:0] imm;
    wire [2:0]  funct3_d;
    wire        alu_a_pc, alu_b_imm, reg_we_d;
    wire        is_load_d, is_store_d, is_branch_d, is_jal, is_jalr, is_system_d, illegal_d;

    siroc_decoder u_decoder (
        .instr(imem_rdata), .rd(rd_d), .rs1(rs1), .rs2(rs2), .imm(imm), .funct3(funct3_d),
        .alu_op(alu_op_d), .alu_a_pc(alu_a_pc), .alu_b_imm(alu_b_imm), .reg_we(reg_we_d),
        .is_load(is_load_d), .is_store(is_store_d), .is_branch(is_branch_d), .is_jal(is_jal),
        .is_jalr(is_jalr), .is_system(is_system_d), .illegal(illegal_d)
    );

    // --- Register ---
    wire [31:0] rdata;
    reg  [31:0] wb_data;
    reg  [3:0]  wb_rd;
    reg         wb_we;

    // --- Register antara tahap 1 dan 2 ---
    // Selain a, semuanya diisi setiap detak, tanpa syarat: sejak rs2 dibaca sampai tahap 3
    // selesai, instruksi dan isi register CPU tidak berubah, jadi nilainya juga tetap.
    reg        second;      // 0 = pemilih membaca rs1, 1 = rs2
    reg [31:0] a, b;        // masukan ALU
    reg [3:0]  rd, alu_op;
    reg [2:0]  funct3;
    reg        reg_we, is_load, is_store, is_branch, jump, is_system, illegal;

    always @(posedge clk) begin
        if (!second) a <= alu_a_pc ? pc : rdata;
        b         <= alu_b_imm ? imm : rdata;
        rd        <= rd_d;
        alu_op    <= alu_op_d;
        funct3    <= funct3_d;
        reg_we    <= reg_we_d;
        is_load   <= is_load_d;
        is_store  <= is_store_d;
        is_branch <= is_branch_d;
        jump      <= is_jal || is_jalr;
        is_system <= is_system_d;
        illegal   <= illegal_d;
    end

    // wb_we = 1: hasil sebelumnya sedang ditulis, jadi pembacaan register ditunda.
    reg read2, exec, mem;   // 1 = sedang membaca rs2, di tahap 2, di tahap 3
    wire start = imem_ready && !second && !wb_we && !halted;

    always @(posedge clk) begin
        if (!rst_n) begin
            second <= 1'b0;
            read2  <= 1'b0;
            exec   <= 1'b0;
            mem    <= 1'b0;
        end else begin
            second <= start || (second && !retire);
            read2  <= start;
            exec   <= read2;
            mem    <= exec || (mem && stall);
        end
    end

    assign retire = mem && !stall;

    siroc_regfile u_regfile (
        .clk(clk), .we(wb_we), .rd(wb_rd), .wdata(wb_data),
        .rs(second ? rs2 : rs1), .rdata(rdata)
    );

    // ======================= Tahap 2 =======================

    wire [31:0] alu_out;
    reg  [31:0] alu_y;      // hasil ALU, juga diisi setiap detak tanpa syarat

    siroc_alu u_alu (
        .a(a), .b(b), .op(alu_op), .y(alu_out)
    );
    always @(posedge clk) alu_y <= alu_out;

    // ======================= Tahap 3 =======================

    // --- PC berikutnya ---
    // Cabang: funct3[2] = 0 -> BEQ/BNE, 1 -> jawaban SLT/SLTU di alu_y[0].
    // funct3[0] = 1 membalik syaratnya (BNE, BGE, BGEU).
    wire        cond  = funct3[2] ? alu_y[0] : (alu_y == 32'd0);
    wire        taken = is_branch && (cond != funct3[0]);
    wire [31:0] pc_plus4 = pc + 32'd4;
    wire [31:0] target   = jump ? {alu_y[31:1], 1'b0} : pc + imm;
    wire        redirect = jump || taken;

    // --- Alamat tidak rata ---
    wire bad_mem = (is_load || is_store) &&
                   ((funct3[1:0] == 2'b01 && alu_y[0]) ||
                    (funct3[1:0] == 2'b10 && alu_y[1:0] != 2'b00));
    wire bad_pc  = redirect && target[1];

    wire fault  = illegal || bad_mem || bad_pc;
    wire commit = retire && !fault;     // selesai tanpa kesalahan

    // --- Memori data ---
    // Data yang ditulis = rs2, yang masih terpilih sampai tahap 3 selesai.
    // Byte dan setengah kata disalin ke semua jalur; wmask memilih yang dipakai.
    wire [1:0] lane = alu_y[1:0];
    reg  [3:0] mask;

    assign dmem_addr  = alu_y;
    assign dmem_re    = mem && is_load && !fault;
    assign dmem_wmask = (mem && is_store && !fault) ? mask : 4'b0000;
    assign dmem_wdata = (funct3[1:0] == 2'b00) ? {4{rdata[7:0]}}  :
                        (funct3[1:0] == 2'b01) ? {2{rdata[15:0]}} : rdata;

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

    // --- Hasil, ditulis ke register di tahap 4 ---
    reg [31:0] wdata;

    always @(*) begin
        if (is_load)   wdata = load_value;
        else if (jump) wdata = pc_plus4;    // alamat kembali
        else           wdata = alu_y;
    end

    always @(posedge clk) begin
        wb_data <= wdata;
        wb_rd   <= rd;
        wb_we   <= rst_n && commit && reg_we;
    end

    // --- Yang diingat CPU (selain isi register) ---
    always @(posedge clk) begin
        if (!rst_n) begin
            pc     <= 32'd0;
            halted <= 1'b0;
            trap   <= 1'b0;
        end else if (retire) begin
            if (fault || is_system) begin
                halted <= 1'b1;             // pc tetap menunjuk penyebabnya
                trap   <= fault;
            end else
                pc <= redirect ? target : pc_plus4;
        end
    end

endmodule

`default_nettype wire
