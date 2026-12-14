/*
 * SiroC: mikrokontroler RISC-V RV32E dengan GPIO, PWM 4 kanal, UART, 2 timer, keluaran terjadwal, dan aksi otomatis
 * SPDX-License-Identifier: Apache-2.0
 *
 * Modul teratas dengan susunan pin Tiny Tapeout.
 *   ui_in   masukan GPIO 0..7 (pin 0 dan 1 juga langkah timer 0 dan 1,
 *           pin 2 pencatat timer 1, pin 3 UART RX)
 *   uo_out  keluaran GPIO 0..7 (pin 0..3 bisa menjadi PWM, pin 4 UART TX)
 *   uio     flash dan PSRAM, sesuai papan QSPI Pmod
 * Pin Tiny Tapeout searah, jadi register DIR tidak berpengaruh di chip ini.
 */

`default_nettype none

module tt_um_mikrodb_siroc (
    input  wire [7:0] ui_in,
    output wire [7:0] uo_out,
    input  wire [7:0] uio_in,
    output wire [7:0] uio_out,
    output wire [7:0] uio_oe,
    input  wire       ena,
    input  wire       clk,
    input  wire       rst_n
);

    // Reset dari luar bisa dilepas kapan saja; selaraskan dulu dengan clk.
    reg [1:0] rst_sync;
    always @(posedge clk) rst_sync <= {rst_sync[0], rst_n};
    wire rst = rst_sync[1];

    wire        imem_ready, stall, halted, dmem_re;
    wire [31:0] imem_addr, imem_rdata, dmem_addr, dmem_wdata, dmem_rdata;
    wire [3:0]  dmem_wmask;
    wire        flash_cs_n, ram_cs_n, sck, mosi;

    siroc_soc u_soc (
        .clk(clk), .rst_n(rst), .imem_ready(imem_ready), .stall(stall), .retire(),
        .imem_addr(imem_addr), .imem_rdata(imem_rdata),
        .dmem_addr(dmem_addr), .dmem_re(dmem_re), .dmem_wmask(dmem_wmask),
        .dmem_wdata(dmem_wdata), .dmem_rdata(dmem_rdata),
        .pin_in(ui_in), .pin_out(uo_out), .pin_oe(),
        .halted(halted), .trap()
    );

    siroc_spimem u_spimem (
        .clk(clk), .rst_n(rst), .halted(halted),
        .imem_addr(imem_addr), .imem_rdata(imem_rdata), .imem_ready(imem_ready),
        .dmem_addr(dmem_addr), .dmem_re(dmem_re), .dmem_wmask(dmem_wmask),
        .dmem_wdata(dmem_wdata), .dmem_rdata(dmem_rdata), .stall(stall),
        .flash_cs_n(flash_cs_n), .ram_cs_n(ram_cs_n),
        .sck(sck), .mosi(mosi), .miso(uio_in[2])
    );

    assign uio_out[0] = flash_cs_n;
    assign uio_out[1] = mosi;        // SD0
    assign uio_out[2] = 1'b0;        // SD1 = MISO, masukan
    assign uio_out[3] = sck;
    assign uio_out[4] = 1'b1;        // SD2: WP#, tidak aktif
    assign uio_out[5] = 1'b1;        // SD3: HOLD#, tidak aktif
    assign uio_out[6] = ram_cs_n;
    assign uio_out[7] = 1'b1;        // RAM kedua tidak dipakai
    assign uio_oe     = 8'b1111_1011;

    wire _unused = &{ena, uio_in[7:3], uio_in[1:0], 1'b0};

endmodule

`default_nettype wire
