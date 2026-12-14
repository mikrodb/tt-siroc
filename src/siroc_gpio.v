// GPIO SiroC: 8 pin serbaguna.
//
//   alamat  nama    fungsi
//   0x00    OUT     nilai yang dikeluarkan pin
//   0x04    DIR     arah tiap pin: 1 = keluaran, 0 = masukan
//   0x08    IN      nilai pin saat ini (hanya baca)
//   0x0C    SET     tulis 1 = nyalakan bit OUT itu, yang lain tidak berubah
//   0x10    CLR     tulis 1 = matikan bit OUT itu
//   0x14    TGL     tulis 1 = balik bit OUT itu
//   0x18    FUNC    1 = pin dikendalikan periferal lain, bukan OUT:
//                   pin 0..3 = PWM kanal 0..3, pin 4 = UART TX

`default_nettype none

module siroc_gpio (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        sel,        // CPU mengakses blok ini
    input  wire [5:0]  addr,       // nomor kata: alamat byte dibagi 4
    input  wire [3:0]  wmask,      // byte yang ditulis, 0 = tidak menulis
    input  wire [31:0] wdata,
    output reg  [31:0] rdata,

    // Perintah dari keluaran terjadwal dan aksi otomatis, untuk register OUT
    input  wire [7:0]  hw_set,
    input  wire [7:0]  hw_clr,
    input  wire [7:0]  hw_tgl,

    input  wire [4:0]  alt,        // sinyal periferal untuk pin 0..4
    input  wire [7:0]  pin_in,
    output wire [7:0]  pin_sync,   // pin_in yang sudah selaras dengan clk
    output wire [7:0]  pin_out,
    output wire [7:0]  pin_oe
);

    reg [7:0] out, dir;
    reg [4:0] func;

    // Sinyal luar bisa berubah kapan saja, termasuk tepat saat clk naik.
    // Dua flip-flop berurutan memberi waktu agar nilainya menjadi stabil.
    reg [7:0] sync1, sync2;
    always @(posedge clk) begin
        sync1 <= pin_in;
        sync2 <= sync1;
    end
    assign pin_sync = sync2;

    // Semua register di sini muat dalam byte terbawah.
    wire       we = sel && wmask[0];
    wire [7:0] w  = wdata[7:0];

    // Tulisan CPU ke OUT
    reg [7:0] cpu_out;
    always @(*) begin
        cpu_out = out;
        if (we)
            case (addr)
                6'd0: cpu_out = w;
                6'd3: cpu_out = out | w;
                6'd4: cpu_out = out & ~w;
                6'd5: cpu_out = out ^ w;
                default: ;
            endcase
    end

    always @(posedge clk) begin
        if (!rst_n) begin
            out  <= 8'd0;
            dir  <= 8'd0;          // setelah reset semua pin menjadi masukan (aman)
            func <= 5'd0;
        end else begin
            // Di detak yang sama: CPU dulu, lalu perangkat keras (nyala, mati, balik).
            out <= ((cpu_out | hw_set) & ~hw_clr) ^ hw_tgl;
            if (we && addr == 6'd1) dir  <= w;
            if (we && addr == 6'd6) func <= w[4:0];
        end
    end

    always @(*) begin
        case (addr)
            6'd0:    rdata = {24'd0, out};
            6'd1:    rdata = {24'd0, dir};
            6'd2:    rdata = {24'd0, sync2};
            6'd6:    rdata = {27'd0, func};
            default: rdata = 32'd0;
        endcase
    end

    assign pin_out = {out[7:5], (out[4:0] & ~func) | (alt & func)};
    assign pin_oe  = dir | {3'd0, func};

endmodule

`default_nettype wire
