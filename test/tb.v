`default_nettype none
`timescale 1ns / 1ps

/* This testbench just instantiates the module and makes some convenient wires
   that can be driven / tested by the cocotb test.py.
*/
module tb ();

  // Dump the signals to a FST file. You can view it with gtkwave or surfer.
  initial begin
    $dumpfile("tb.fst");
    $dumpvars(0, tb);
    #1;
  end

  // Wire up the inputs and outputs:
  reg clk;
  reg rst_n;
  reg ena;
  reg [7:0] ui_in;
  reg [7:0] uio_in;
  wire [7:0] uo_out;
  wire [7:0] uio_out;
  wire [7:0] uio_oe;
`ifdef GL_TEST
  wire VPWR = 1'b1;
  wire VGND = 1'b0;
`endif

  // Flash and PSRAM on the bidirectional pins (QSPI Pmod pinout, SPI mode).
  wire miso;
  spi_board board (
      .flash_cs_n(uio_out[0] | ~rst_n),
      .ram_cs_n  (uio_out[6] | ~rst_n),
      .sck       (uio_out[3] & rst_n),
      .mosi      (uio_out[1]),
      .miso      (miso)
  );
  // What the flash holds: 0 = demo.s, 1 = uart_halo.s, 2 = ukur_pulsa.s,
  // 3 = jadwal.s, 4 = darurat.s, 5 = interrupt.s, 6 = safety.s
  reg [2:0] program_id;
  always @(program_id)
    case (program_id)
      3'd1:    $readmemh("uart_bytes.hex", board.flash);
      3'd2:    $readmemh("pulse_bytes.hex", board.flash);
      3'd3:    $readmemh("schedule_bytes.hex", board.flash);
      3'd4:    $readmemh("emergency_bytes.hex", board.flash);
      3'd5:    $readmemh("interrupt_bytes.hex", board.flash);
      3'd6:    $readmemh("safety_bytes.hex", board.flash);
      default: $readmemh("demo_bytes.hex", board.flash);
    endcase

  tt_um_mikrodb_siroc user_project (

      // Include power ports for the Gate Level test:
`ifdef GL_TEST
      .VPWR(VPWR),
      .VGND(VGND),
`endif

      .ui_in  (ui_in),    // Dedicated inputs
      .uo_out (uo_out),   // Dedicated outputs
      .uio_in ({uio_in[7:3], miso, uio_in[1:0]}),   // IOs: Input path
      .uio_out(uio_out),  // IOs: Output path
      .uio_oe (uio_oe),   // IOs: Enable path (active high: 0=input, 1=output)
      .ena    (ena),      // enable - goes high when design is selected
      .clk    (clk),      // clock
      .rst_n  (rst_n)     // not reset
  );

endmodule
