// PWM SiroC: 4 kanal 12-bit dengan satu pencacah bersama.
//
//   alamat  nama    fungsi
//   0x00    CTRL    bit 0: 1 = berjalan
//   0x04    PRESC   pembagi jam: satu hitungan = PRESC + 1 detak (0..255)
//   0x08    TOP     satu putaran = TOP + 1 hitungan (0..4095)
//   0x0C    STATUS  bit 0 menjadi 1 tiap putaran selesai; tulis 1 untuk menghapus
//   0x10    COUNT   hitungan saat ini (hanya baca)
//   0x20    DUTY0   lama menyala kanal 0, dalam hitungan. 0 = mati,
//   0x24    DUTY1   lebih dari TOP = menyala terus (100%)
//   0x28    DUTY2
//   0x2C    DUTY3
//
// Ciri khas SiroC: PRESC, TOP, dan semua DUTY punya salinan "aktif" yang hanya
// diperbarui di awal putaran. Nilai baru boleh ditulis kapan saja tanpa pernah
// menghasilkan pulsa tanggung, dan keempat kanal berubah serentak.
//
// Aksi otomatis bisa menghentikan PWM di tengah putaran. CTRL menjadi 0 dan semua kanal
// mati sampai program menyalakannya lagi.

`default_nettype none

module siroc_pwm (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        sel,
    input  wire [5:0]  addr,       // nomor kata: alamat byte dibagi 4
    input  wire [3:0]  wmask,
    input  wire [31:0] wdata,
    output reg  [31:0] rdata,
    input  wire        hw_stop,    // aksi otomatis: berhenti sekarang juga
    output wire        ev_wrap,    // kejadian: satu putaran selesai
    output reg  [3:0]  pwm,
    output wire        irq         // permintaan interupsi: STATUS bit 0
);

    // Yang ditulis program
    reg        run, flag;
    reg [7:0]  presc;
    reg [11:0] top;
    reg [11:0] duty [0:3];

    // Yang sedang dipakai rangkaian
    reg [7:0]  act_presc;
    reg [11:0] act_top;
    reg [11:0] act_duty [0:3];

    reg [7:0]  pcnt;
    reg [11:0] count;

    wire tick = (pcnt == act_presc);
    wire wrap = run && tick && (count == act_top);   // detak terakhir satu putaran
    assign ev_wrap = wrap;

    // Tulisan bisa 1, 2, atau 4 byte: byte yang tidak ditulis tetap.
    wire [11:0] keep = ~{{4{wmask[1]}}, {8{wmask[0]}}};
    wire        we   = sel && (wmask[1:0] != 2'b00);

    always @(posedge clk) begin : registers
        integer i;
        if (!rst_n) begin
            run   <= 1'b0;
            flag  <= 1'b0;
            presc <= 8'd0;
            top   <= 12'hFFF;
            for (i = 0; i < 4; i = i + 1) duty[i] <= 12'd0;
        end else begin
            if (we)
                case (addr)
                    6'd0: if (wmask[0]) run <= wdata[0];
                    6'd1: if (wmask[0]) presc <= wdata[7:0];
                    6'd2: top <= (top & keep) | (wdata[11:0] & ~keep);
                    6'd3: if (wmask[0] && wdata[0]) flag <= 1'b0;
                    6'd8, 6'd9, 6'd10, 6'd11:
                        duty[addr[1:0]] <= (duty[addr[1:0]] & keep) | (wdata[11:0] & ~keep);
                    default: ;
                endcase
            if (wrap) flag <= 1'b1;   // menang jika bersamaan dengan penghapusan
            if (hw_stop) run <= 1'b0; // menang atas tulisan program ke CTRL
        end
    end

    // Salinan aktif: diperbarui di akhir putaran, atau terus-menerus saat berhenti.
    always @(posedge clk) begin : shadow
        integer i;
        if (!run || wrap) begin
            act_presc <= presc;
            act_top   <= top;
            for (i = 0; i < 4; i = i + 1) act_duty[i] <= duty[i];
        end
    end

    always @(posedge clk) begin : counter
        integer i;
        if (!rst_n || !run || hw_stop) begin
            pcnt  <= 8'd0;
            count <= 12'd0;
            pwm   <= 4'd0;
        end else begin
            pcnt <= tick ? 8'd0 : pcnt + 8'd1;
            if (tick) count <= wrap ? 12'd0 : count + 12'd1;
            for (i = 0; i < 4; i = i + 1) pwm[i] <= (count < act_duty[i]);
        end
    end

    wire [11:0] duty_read = duty[addr[1:0]];

    always @(*) begin
        case (addr)
            6'd0:    rdata = {31'd0, run};
            6'd1:    rdata = {24'd0, presc};
            6'd2:    rdata = {20'd0, top};
            6'd3:    rdata = {31'd0, flag};
            6'd4:    rdata = {20'd0, count};
            6'd8, 6'd9, 6'd10, 6'd11:
                     rdata = {20'd0, duty_read};
            default: rdata = 32'd0;
        endcase
    end

    assign irq = flag;

endmodule

`default_nettype wire
