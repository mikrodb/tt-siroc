// Inti CPU SiroC: RV32E, tiga tahap per instruksi.
//
//   tahap 1 (2 detak):  instruksi -> decoder -> baca rs1, lalu rs2 -> [simpan]
//   tahap 2 (exec = 1): [simpan] -> ALU -> [hasil ALU]
//   tahap 3 (mem = 1):  [hasil ALU] -> memori dan periferal -> [hasil], PC pindah
//   sesudahnya:         [hasil] -> register CPU, setengah detak pertama instruksi berikutnya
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
//
// Interupsi (mode mesin RISC-V, seminimal mungkin):
//   irq[i]  = permintaan dari periferal i, selama benderanya menyala (bukan pulsa).
//   Diterima jika mstatus.MIE = 1 dan mie[16+i] = 1, tepat setelah sebuah instruksi
//   selesai: mepc = alamat instruksi berikutnya, mcause = 0x80000000 + 16 + i
//   (i terkecil menang), MIE dimatikan, lalu CPU melompat ke mtvec = 0x00000004.
//   MRET kembali ke mepc dan memulihkan MIE.
//
//   CSR     nomor  isi
//   mstatus 0x300  bit 3 MIE, bit 7 MPIE, bit 12:11 MPP selalu 11 (mode mesin)
//   mie     0x304  bit 16+i: izinkan interupsi i
//   mtvec   0x305  0x00000004, hanya baca
//   mepc    0x341  alamat kembali, bit 23:2 (flash 16 MB); tanpa nilai awal
//   mcause  0x342  0x80000000 + 16 + i, hanya baca
//   mip     0x344  bit 16+i: interupsi i sedang diminta, hanya baca
//   CSR lain terbaca 0 dan tulisannya diabaikan. Kesalahan dan ECALL/EBREAK tetap
//   menghentikan CPU (tidak lewat mtvec), jadi mcause selalu berisi interupsi.
//   CSR, MRET, dan instruksi yang berhenti tidak langsung diikuti interupsi; interupsi
//   menunggu instruksi berikutnya selesai.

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

    input  wire [11:0] irq,         // permintaan interupsi dari periferal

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
    wire        is_csr_d, is_mret_d;

    siroc_decoder u_decoder (
        .instr(imem_rdata), .rd(rd_d), .rs1(rs1), .rs2(rs2), .imm(imm), .funct3(funct3_d),
        .alu_op(alu_op_d), .alu_a_pc(alu_a_pc), .alu_b_imm(alu_b_imm), .reg_we(reg_we_d),
        .is_load(is_load_d), .is_store(is_store_d), .is_branch(is_branch_d), .is_jal(is_jal),
        .is_jalr(is_jalr), .is_system(is_system_d), .is_csr(is_csr_d), .is_mret(is_mret_d),
        .illegal(illegal_d)
    );

    // --- Register ---
    wire [31:0] rdata;
    reg  [31:0] wb_data;    // hasil instruksi yang baru selesai
    wire        commit;     // instruksi selesai tanpa kesalahan

    // --- Register antara tahap 1 dan 2 ---
    // Selain a, semuanya diisi setiap detak, tanpa syarat: sejak rs2 dibaca sampai tahap 3
    // selesai, instruksi dan isi register CPU tidak berubah, jadi nilainya juga tetap.
    reg        second;      // 0 = pemilih membaca rs1, 1 = rs2
    reg [31:0] a, b;        // masukan ALU
    reg [3:0]  rd, alu_op;
    reg [2:0]  funct3;
    reg        reg_we, is_load, is_store, is_branch, jump, is_system, illegal;
    reg        is_csr, is_mret;
    reg [4:0]  zimm;        // angka langsung CSRRWI/CSRRSI/CSRRCI (kolom rs1)

    // CSR yang diingat
    reg        mie_g, mpie;     // mstatus.MIE (izin global) dan salinannya
    reg [11:0] irq_en;          // mie[27:16]
    reg [21:0] mepc;            // alamat kembali, bit 23:2 (flash hanya 16 MB)
    reg [3:0]  cause;           // nomor interupsi terakhir

    always @(posedge clk) begin
        is_csr    <= is_csr_d;
        is_mret   <= is_mret_d;
        zimm      <= imem_rdata[19:15];
    end

    always @(posedge clk) begin
        if (!second) a <= alu_a_pc ? pc : rdata;
        b         <= is_mret_d ? {8'd0, mepc, 2'b00} :     // MRET: 0 + mepc, lalu melompat
                     alu_b_imm ? imm : rdata;
        rd        <= rd_d;
        alu_op    <= alu_op_d;
        funct3    <= funct3_d;
        reg_we    <= reg_we_d;
        is_load   <= is_load_d;
        is_store  <= is_store_d;
        is_branch <= is_branch_d;
        jump      <= is_jal || is_jalr || is_mret_d;   // MRET: lompat ke 0 + mepc, seperti JALR
        is_system <= is_system_d;
        illegal   <= illegal_d;
    end

    reg read2, exec, mem;   // 1 = sedang membaca rs2, di tahap 2, di tahap 3
    wire start = imem_ready && !second && !halted;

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
        .clk(clk), .we(commit && reg_we), .rd(rd), .wdata(wb_data),
        .rs(second ? rs2 : rs1), .rdata(rdata)
    );

    // ======================= Tahap 2 =======================

    wire [31:0] alu_out;
    reg  [31:0] alu_y;      // hasil ALU, juga diisi setiap detak tanpa syarat

    siroc_alu u_alu (
        .a(a), .b(b), .op(alu_op), .y(alu_out)
    );
    // Hasil ALU langsung disimpan. Pemilih apa pun di sini memperlambat penjumlah.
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
    assign commit = retire && !fault;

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

    // --- CSR dan interupsi ---
    // (mie_g, mpie, irq_en, mepc, cause dideklarasikan di atas, dekat tahap 1)
    wire [11:0] csr = b[11:0];  // nomor CSR, dari kolom imm
    reg  [31:0] csr_old;
    always @(*) begin
        case (csr)
            12'h300: csr_old = {19'd0, 2'b11, 3'd0, mpie, 3'd0, mie_g, 3'd0};
            12'h304: csr_old = {4'd0, irq_en, 16'd0};
            12'h305: csr_old = 32'h00000004;
            12'h341: csr_old = {8'd0, mepc, 2'b00};
            12'h342: csr_old = {1'b1, 26'd0, 1'b1, cause};
            12'h344: csr_old = {4'd0, irq, 16'd0};
            default: csr_old = 32'd0;
        endcase
    end

    wire [31:0] next_pc = redirect ? target : pc_plus4;  // alamat instruksi berikutnya
    wire [11:0] pending = irq & irq_en;
    wire        take = mie_g && (pending != 12'd0);

    reg [3:0] first;            // interupsi bernomor terkecil yang diminta
    integer k;
    always @(*) begin
        first = 4'd0;
        for (k = 11; k >= 0; k = k - 1)
            if (pending[k]) first = k[3:0];
    end

    // CSRRW menulis nilai baru, CSRRS menyalakan bit, CSRRC mematikan bit.
    wire [31:0] csr_src = funct3[2] ? {27'd0, zimm} : a;
    wire [31:0] csr_new = (funct3[1:0] == 2'b01) ? csr_src :
                          (funct3[1:0] == 2'b10) ? (csr_old | csr_src) :
                                                   (csr_old & ~csr_src);
    wire csr_we = commit && is_csr;
    wire enter  = commit && !is_system && !is_csr && !is_mret && take;

    // mepc tidak punya nilai awal (tidak perlu reset): hemat luas.
    always @(posedge clk)
        if (enter)               mepc <= next_pc[23:2];
        else if (csr_we && csr == 12'h341) mepc <= csr_new[23:2];

    always @(posedge clk) begin
        if (!rst_n) begin
            mie_g  <= 1'b0;
            mpie   <= 1'b0;
            irq_en <= 12'd0;
            cause  <= 4'd0;
        end else if (enter) begin
            cause <= first;
            mpie  <= mie_g;
            mie_g <= 1'b0;
        end else if (commit && is_mret) begin
            mie_g <= mpie;
            mpie  <= 1'b1;
        end else if (csr_we) begin
            if (csr == 12'h300) begin
                mie_g <= csr_new[3];
                mpie  <= csr_new[7];
            end
            if (csr == 12'h304) irq_en <= csr_new[27:16];
        end
    end

    // --- Hasil ---
    reg [31:0] wdata;

    always @(*) begin
        if (is_load)     wdata = load_value;
        else if (jump)   wdata = pc_plus4;  // alamat kembali
        else if (is_csr) wdata = csr_old;
        else             wdata = alu_y;
    end

    always @(posedge clk) wb_data <= wdata;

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
                pc <= enter ? 32'h00000004 : next_pc;
        end
    end

endmodule

`default_nettype wire
