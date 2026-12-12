// Model papan memori: flash 16 KB dan RAM 4 KB lewat SPI mode 0.
// Sengaja galak: pelanggaran aturan SPI dihitung di "errors", dan MISO
// bernilai x di luar waktu ketika data dijamin sah.

`timescale 1ns / 1ps
`default_nettype none

module spi_board (
    input  wire flash_cs_n,
    input  wire ram_cs_n,
    input  wire sck,
    input  wire mosi,
    output reg  miso
);
    reg [7:0] flash [0:16383];
    reg [7:0] ram   [0:4095];
    integer errors = 0, log = 0, transactions = 0;
    integer bits = 0, k;
    reg [7:0]  cmd, in;
    reg [23:0] addr;
    reg        on_ram, started = 0;
    reg [8*8:1] note;
    realtime   cs_rise = 0;

    wire active = !flash_cs_n || !ram_cs_n;
    wire [23:0] at = addr + (bits - 32) / 8;     // alamat byte yang sedang digeser
    wire [7:0]  out = on_ram ? ram[at[11:0]] : flash[at[13:0]];

    task violation(input [8*40:1] what);
        begin
            errors = errors + 1;
            if (errors <= 5) $display("SPI t=%0t: %0s", $time, what);
        end
    endtask

    initial begin
        miso = 1'bx;
        for (k = 0; k < 4096; k = k + 1) ram[k] = 8'h00;
    end

    always @(posedge active) begin
        started = 1; bits = 0; on_ram = !ram_cs_n; miso = 1'bx;
        if (sck !== 1'b0) violation("SCK harus 0 saat CS turun");
        if ($realtime - cs_rise < 30 && transactions > 0) violation("CS terlalu cepat turun lagi");
    end

    always @(flash_cs_n or ram_cs_n)
        if (!flash_cs_n && !ram_cs_n) violation("flash dan RAM aktif bersamaan");

    always @(posedge sck) if (active) begin
        in = {in[6:0], mosi};
        if (mosi === 1'bx) if (bits < 32 || cmd == 8'h02) violation("MOSI tidak menentu");
        if (bits < 8)       cmd  = {cmd[6:0], mosi};
        else if (bits < 32) addr = {addr[22:0], mosi};
        else if (cmd == 8'h02 && on_ram && bits % 8 == 7) begin
            ram[at[11:0]] = in;
            if (log != 0) $fdisplay(log, "W %h %h", at, in);
        end
        bits = bits + 1;
        if (bits == 8 && cmd !== 8'h03 && !(cmd === 8'h02 && on_ram)) violation("perintah tidak dikenal");
        if (bits == 32 && cmd == 8'h03 && log != 0) $fdisplay(log, "%0s %h", on_ram ? "M" : "F", addr);
        if (bits == 32 && addr >= (on_ram ? 4096 : 16384)) violation("alamat di luar memori");
    end

    // Data keluar 8 ns setelah SCK turun.
    always @(negedge sck) begin
        miso = 1'bx;
        if (active && bits >= 32 && cmd == 8'h03) #8 miso = out[7 - bits % 8];
    end

    // Sebelum transaksi pertama, CS berubah dari x ke 1 saat dinyalakan: abaikan.
    always @(negedge active) if (started) begin
        cs_rise = $realtime; miso = 1'bx;
        transactions = transactions + 1;
        if (bits < 40 || bits % 8 != 0) violation("transaksi terpotong");
        if (sck !== 1'b0) violation("SCK harus 0 saat CS naik");
    end
endmodule

`default_nettype wire
