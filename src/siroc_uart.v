// UART SiroC: bicara dengan komputer lewat dua kabel, TX (kirim) dan RX (terima).
//
// Format 8N1. Saat diam, kabel bernilai 1. Satu byte dikirim sebagai 10 bit:
//   0 (bit mulai), 8 bit data dari yang terendah, 1 (bit berhenti)
//
//   alamat  nama    fungsi
//   0x00    DATA    tulis = kirim satu byte, baca = ambil satu byte yang diterima
//   0x04    STATUS  bit 0  RX_READY  ada byte yang belum diambil
//                   bit 1  TX_READY  DATA boleh ditulis
//                   bit 2  TX_BUSY   masih mengirim
//                   bit 3  OVERRUN   byte hilang karena terlambat diambil
//                   bit 4  FRAME     bit berhenti salah, byte dibuang
//                   Tulis 1 untuk menghapus bit 3 dan 4.
//   0x08    BAUD    lama satu bit dalam detak: 40 MHz / 115200 = 347
//
// Setiap pembacaan DATA mengambil satu byte dari antrean (4 byte). Jika antrean
// kosong, hasilnya 0. Tulisan ke DATA saat TX_READY = 0 diabaikan.

`default_nettype none

module siroc_uart (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        sel,        // CPU mengakses blok ini
    input  wire        re,         // membaca; 1 hanya selama satu detak per instruksi
    input  wire [5:0]  addr,       // nomor kata: alamat byte dibagi 4
    input  wire [3:0]  wmask,
    input  wire [31:0] wdata,
    output reg  [31:0] rdata,

    output wire        ev_rx,      // kejadian: satu byte masuk antrean
    input  wire        rx,
    output wire        tx,
    output wire [1:0]  irq         // permintaan interupsi: {TX_READY, RX_READY}
);

    localparam [15:0] BAUD_AWAL = 16'd347;   // 115200 pada 40 MHz

    wire we_data   = sel && addr == 6'd0 && wmask[0];
    wire we_status = sel && addr == 6'd1 && wmask[0];
    wire we_baud   = sel && addr == 6'd2;
    wire re_data   = sel && addr == 6'd0 && re;

    reg [15:0] baud;
    always @(posedge clk) begin
        if (!rst_n) baud <= BAUD_AWAL;
        else if (we_baud) begin
            if (wmask[0]) baud[7:0]  <= wdata[7:0];
            if (wmask[1]) baud[15:8] <= wdata[15:8];
        end
    end

    // ======================= Pengirim =======================
    // tx_hold menampung byte berikutnya, supaya kiriman bisa sambung-menyambung.
    reg [7:0]  tx_hold;
    reg        tx_full;
    reg [8:0]  tx_sh;       // bit yang sedang dikirim ada di tx_sh[0]
    reg [3:0]  tx_left;     // sisa bit, 0 = diam
    reg [15:0] tx_cnt;      // sisa detak untuk bit ini

    wire tx_tick = (tx_cnt[15:1] == 15'd0);                 // detak terakhir bit ini
    wire tx_load = tx_full && (tx_left == 4'd0 || (tx_left == 4'd1 && tx_tick));

    assign tx = tx_sh[0];   // langsung dari flip-flop, jadi bebas glitch

    always @(posedge clk) begin
        if (!rst_n) begin
            tx_hold <= 8'd0;
            tx_full <= 1'b0;
            tx_sh   <= 9'h1FF;
            tx_left <= 4'd0;
            tx_cnt  <= 16'd0;
        end else begin
            if (we_data && !tx_full) begin
                tx_hold <= wdata[7:0];
                tx_full <= 1'b1;
            end
            if (tx_load) begin
                tx_sh   <= {tx_hold, 1'b0};
                tx_full <= 1'b0;
                tx_left <= 4'd10;
                tx_cnt  <= baud;
            end else if (tx_left != 4'd0) begin
                if (tx_tick) begin
                    tx_sh   <= {1'b1, tx_sh[8:1]};          // setelah data, keluar 1
                    tx_left <= tx_left - 4'd1;
                    tx_cnt  <= baud;
                end else
                    tx_cnt  <= tx_cnt - 16'd1;
            end
        end
    end

    // ======================= Penerima =======================
    // Dua flip-flop penstabil, ditambah satu untuk mengenali tepi turun. Nilai
    // awalnya 0, jadi pin yang selalu 0 tidak dikira bit mulai.
    reg [2:0]  line;
    reg        rx_busy;
    reg [3:0]  rx_bit;      // 0 = bit mulai, 1..8 = data, 9 = bit berhenti
    reg [15:0] rx_cnt;
    reg [7:0]  rx_sh;

    reg [7:0]  fifo [0:3];
    reg [1:0]  wr, rd;
    reg [2:0]  count;
    reg        overrun, frame;

    wire now      = line[1];
    wire fall     = line[2] && !line[1];
    wire rx_tick  = rx_busy && (rx_cnt[15:1] == 15'd0);     // tengah-tengah bit
    wire rx_last  = rx_tick && (rx_bit == 4'd9);
    wire full     = count[2];
    wire rx_ready = (count != 3'd0);
    wire push     = rx_last && now && !full;
    wire pop      = re_data && rx_ready;
    assign ev_rx  = push;
    wire [7:0] head = fifo[rd];                             // byte tertua

    always @(posedge clk) begin
        if (!rst_n) begin
            line    <= 3'b000;
            rx_busy <= 1'b0;
            rx_bit  <= 4'd0;
            rx_cnt  <= 16'd0;
            rx_sh   <= 8'd0;
        end else begin
            line <= {line[1:0], rx};
            if (!rx_busy) begin
                rx_busy <= fall;
                rx_bit  <= 4'd0;
                rx_cnt  <= {1'b0, baud[15:1]};              // setengah bit
            end else if (rx_tick) begin
                rx_cnt <= baud;
                rx_bit <= rx_bit + 4'd1;
                // Bit mulai yang sudah kembali 1 berarti hanya gangguan sesaat.
                if (rx_last || (rx_bit == 4'd0 && now)) rx_busy <= 1'b0;
                if (!rx_last) rx_sh <= {now, rx_sh[7:1]};
            end else
                rx_cnt <= rx_cnt - 16'd1;
        end
    end

    always @(posedge clk) begin
        if (push) fifo[wr] <= rx_sh;
        if (!rst_n) begin
            wr      <= 2'd0;
            rd      <= 2'd0;
            count   <= 3'd0;
            overrun <= 1'b0;
            frame   <= 1'b0;
        end else begin
            if (push) wr <= wr + 2'd1;
            if (pop)  rd <= rd + 2'd1;
            count <= count + {2'b00, push} - {2'b00, pop};
            if (we_status && wdata[3]) overrun <= 1'b0;
            if (we_status && wdata[4]) frame   <= 1'b0;
            if (rx_last && now && full) overrun <= 1'b1;    // kejadian baru menang
            if (rx_last && !now)        frame   <= 1'b1;
        end
    end

    always @(*) begin
        case (addr)
            6'd0:    rdata = {24'd0, rx_ready ? head : 8'd0};
            6'd1:    rdata = {27'd0, frame, overrun, tx_left != 4'd0 || tx_full, !tx_full, rx_ready};
            6'd2:    rdata = {16'd0, baud};
            default: rdata = 32'd0;
        endcase
    end

    assign irq = {!tx_full, rx_ready};

endmodule

`default_nettype wire
