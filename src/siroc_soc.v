// Mikrokontroler SiroC: CPU + GPIO + PWM + UART.
//
// Peta alamat:
//   0x00000000  memori program (di luar modul ini)
//   0x20000000  RAM            (di luar modul ini)
//   0x40000000  GPIO
//   0x40000100  PWM
//   0x40000200  UART (RX di pin 3, TX di pin 4)
// Alamat periferal lain terbaca 0, dan tulisan ke sana diabaikan.

`default_nettype none

module siroc_soc (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        imem_ready,
    input  wire        stall,

    output wire [31:0] imem_addr,
    input  wire [31:0] imem_rdata,

    output wire [31:0] dmem_addr,
    output wire        dmem_re,
    output wire [3:0]  dmem_wmask,
    output wire [31:0] dmem_wdata,
    input  wire [31:0] dmem_rdata,

    input  wire [7:0]  pin_in,
    output wire [7:0]  pin_out,
    output wire [7:0]  pin_oe,

    output wire        retire,
    output wire        halted,
    output wire        trap
);

    wire        re;
    wire [3:0]  wmask;
    wire [31:0] rdata;

    siroc_core u_core (
        .clk(clk), .rst_n(rst_n), .imem_ready(imem_ready), .stall(stall), .retire(retire),
        .imem_addr(imem_addr), .imem_rdata(imem_rdata),
        .dmem_addr(dmem_addr), .dmem_re(re), .dmem_wmask(wmask),
        .dmem_wdata(dmem_wdata), .dmem_rdata(rdata),
        .halted(halted), .trap(trap)
    );

    // Alamat menentukan siapa yang diajak bicara.
    wire is_periph = (dmem_addr[31:28] == 4'h4);
    wire sel_gpio  = (dmem_addr[31:8] == 24'h400000);
    wire sel_pwm   = (dmem_addr[31:8] == 24'h400001);
    wire sel_uart  = (dmem_addr[31:8] == 24'h400002);

    // Memori luar tidak melihat akses ke periferal.
    assign dmem_re    = re && !is_periph;
    assign dmem_wmask = is_periph ? 4'b0000 : wmask;

    // Saat stall, tulisan ditunda supaya terjadi tepat satu kali
    // (penting untuk TGL: menulis dua kali berarti tidak berubah).
    wire [3:0]  pmask = stall ? 4'b0000 : wmask;
    wire [31:0] gpio_rdata, pwm_rdata, uart_rdata;
    wire [3:0]  pwm;
    wire        uart_tx;

    siroc_gpio u_gpio (
        .clk(clk), .rst_n(rst_n), .sel(sel_gpio), .addr(dmem_addr[7:2]),
        .wmask(pmask), .wdata(dmem_wdata), .rdata(gpio_rdata),
        .alt({uart_tx, pwm}), .pin_in(pin_in), .pin_out(pin_out), .pin_oe(pin_oe)
    );

    siroc_pwm u_pwm (
        .clk(clk), .rst_n(rst_n), .sel(sel_pwm), .addr(dmem_addr[7:2]),
        .wmask(pmask), .wdata(dmem_wdata), .rdata(pwm_rdata),
        .pwm(pwm)
    );

    // Membaca DATA mengambil satu byte dari antrean, jadi "re" juga hanya boleh
    // satu detak per instruksi.
    siroc_uart u_uart (
        .clk(clk), .rst_n(rst_n), .sel(sel_uart), .re(re && !stall), .addr(dmem_addr[7:2]),
        .wmask(pmask), .wdata(dmem_wdata), .rdata(uart_rdata),
        .rx(pin_in[3]), .tx(uart_tx)
    );

    assign rdata = sel_gpio  ? gpio_rdata :
                   sel_pwm   ? pwm_rdata  :
                   sel_uart  ? uart_rdata :
                   is_periph ? 32'd0      : dmem_rdata;

endmodule

`default_nettype wire
