// Penghubung SiroC ke flash (program) dan PSRAM (data) di luar chip lewat SPI.
//
// Untuk tiap instruksi:
//   1. ambil instruksi 32 bit dari flash
//   2. imem_ready = 1 selama satu detak: CPU membaca instruksi dan registernya
//   3. jika instruksinya lb/lh/lw/sb/sh/sw ke memori luar, lakukan akses itu
//   4. stall = 0 selama satu detak: CPU menyelesaikan instruksinya
//
// SPI mode 0, SCK = clk / 2, perintah 03h (baca) dan 02h (tulis) dengan alamat
// 24 bit. Satu instruksi butuh sekitar 130 detak. Sederhana dulu; versi 4 jalur
// (QSPI) bisa membuatnya beberapa kali lebih cepat.

`default_nettype none

module siroc_spimem (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        halted,

    // Sisi CPU
    input  wire [31:0] imem_addr,
    output reg  [31:0] imem_rdata,
    output wire        imem_ready,
    input  wire [31:0] dmem_addr,
    input  wire        dmem_re,
    input  wire [3:0]  dmem_wmask,
    input  wire [31:0] dmem_wdata,
    output wire [31:0] dmem_rdata,
    output wire        stall,

    // Sisi luar
    output reg         flash_cs_n,
    output reg         ram_cs_n,
    output reg         sck,
    output wire        mosi,
    input  wire        miso
);

    localparam [2:0] START  = 3'd0,   // siapkan perintah, CS masih tinggi
                     XFER   = 3'd1,   // geser bit
                     STOP   = 3'd2,   // naikkan CS
                     DECODE = 3'd3,   // CPU tahap 1, membaca rs1
                     BACA2  = 3'd6,   // CPU tahap 1, membaca rs2
                     HITUNG = 3'd4,   // CPU tahap 2 (ALU)
                     EXEC   = 3'd5;   // CPU tahap 3

    reg [2:0]  state;
    reg        data_phase;   // 0 = mengambil instruksi, 1 = akses data
    reg        header;       // sedang mengirim perintah + alamat
    reg [4:0]  left;         // sisa bit dikurangi satu
    reg [31:0] sh;           // register geser: keluar dari atas, masuk dari bawah

    assign mosi = sh[31];

    // Byte pertama di memori adalah byte terendah (little endian).
    wire [31:0] received = {sh[7:0], sh[15:8], sh[23:16], sh[31:24]};
    assign dmem_rdata = received;

    // RAM ada di 0x2xxxxxxx. Alamat lain dibaca dari flash; tulisan ke flash diabaikan.
    wire is_ram = (dmem_addr[31:28] == 4'h2);
    wire write  = (dmem_wmask != 4'b0000);
    wire need   = dmem_re || (write && is_ram);

    // Tahap 4 CPU butuh satu detak setelah EXEC; saat itu kita baru mulai mengambil
    // instruksi berikutnya, jadi CPU pasti sudah siap ketika DECODE tiba.
    assign imem_ready = (state == DECODE);
    assign stall = !(state == EXEC && (!need || data_phase));

    always @(posedge clk) begin
        if (!rst_n) begin
            state      <= START;
            data_phase <= 1'b0;
            flash_cs_n <= 1'b1;
            ram_cs_n   <= 1'b1;
            sck        <= 1'b0;
            // Tiga register ini selalu diisi ulang sebelum dipakai, jadi reset-nya
            // tidak wajib bagi chip. Tanpa itu, simulasi gerbang setelah layout
            // gagal: nilai awal "x" merembet ke penghitung bit dan state.
            header     <= 1'b0;
            left       <= 5'd0;
            imem_rdata <= 32'h0000_0013;   // NOP
        end else begin
            case (state)
                START: if (!halted) begin
                    header <= 1'b1;
                    left   <= 5'd31;
                    if (data_phase) begin
                        // Baca selalu satu kata utuh; tulis mulai dari byte-nya.
                        sh <= write ? {8'h02, dmem_addr[23:0]}
                                    : {8'h03, dmem_addr[23:2], 2'b00};
                        flash_cs_n <= is_ram;
                        ram_cs_n   <= !is_ram;
                    end else begin
                        sh         <= {8'h03, imem_addr[23:0]};
                        flash_cs_n <= 1'b0;
                    end
                    state <= XFER;
                end

                XFER: begin
                    sck <= !sck;
                    if (sck) begin   // SCK turun: ambil miso, siapkan mosi berikutnya
                        sh   <= {sh[30:0], miso};
                        left <= left - 5'd1;
                        if (left == 5'd0) begin
                            header <= 1'b0;
                            if (!header)
                                state <= STOP;
                            else if (data_phase && write) begin
                                // CPU menyalin byte/setengah kata ke semua jalur,
                                // jadi data yang dikirim selalu mulai dari bawah.
                                sh   <= {dmem_wdata[7:0], dmem_wdata[15:8],
                                         dmem_wdata[23:16], dmem_wdata[31:24]};
                                left <= (dmem_wmask == 4'b1111) ? 5'd31 :
                                        (dmem_wmask == 4'b0011 || dmem_wmask == 4'b1100) ? 5'd15 : 5'd7;
                            end else
                                left <= 5'd31;
                        end
                    end
                end

                STOP: begin
                    flash_cs_n <= 1'b1;
                    ram_cs_n   <= 1'b1;
                    if (data_phase)
                        state <= EXEC;
                    else begin
                        imem_rdata <= received;
                        state      <= DECODE;
                    end
                end

                DECODE: state <= BACA2;
                BACA2:  state <= HITUNG;
                HITUNG: state <= EXEC;

                default: begin   // EXEC
                    data_phase <= need && !data_phase;
                    state      <= START;
                end
            endcase
        end
    end

endmodule

`default_nettype wire
