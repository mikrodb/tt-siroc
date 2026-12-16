// Mikrokontroler SiroC: CPU + GPIO + PWM + UART + 2 timer + keluaran terjadwal
// + aksi otomatis + pengaman (batas nyala pin, kunci aturan).
//
// Peta alamat:
//   0x00000000  memori program (di luar modul ini)
//   0x20000000  RAM            (di luar modul ini)
//   0x40000000  GPIO
//   0x40000100  PWM
//   0x40000200  UART (RX di pin 3, TX di pin 4)
//   0x40000300  timer 0, 8 bit  (langkah luar di pin 0)
//   0x40000400  timer 1, 16 bit (langkah luar di pin 1, pencatat di pin 2)
//   0x40000500  keluaran terjadwal (mengubah OUT milik GPIO)
//   0x40000600  aksi otomatis (kejadian satu blok menggerakkan blok lain)
//   0x40000700  pengaman (batas nyala pin dan kunci aturan)
//
// Interupsi (nomor i -> mcause 0x80000000 + 16 + i, izin di mie bit 16 + i):
//   0 timer 0 OVF     1 timer 0 MATCH    2 timer 1 OVF     3 timer 1 MATCH
//   4 timer 1 CAPTURED                   5 PWM satu putaran
//   6 UART RX_READY   7 UART TX_READY    8 slot jadwal 0 kosong  9 slot jadwal 1 kosong
//   10 aturan aksi 0 bekerja             11 aturan aksi 1 bekerja
// Permintaan bertahan selama benderanya menyala; penanganannya mematikan bendera itu
// di periferalnya (atau mematikan izinnya di mie).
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
    wire [11:0] irq;

    siroc_core u_core (
        .clk(clk), .rst_n(rst_n), .imem_ready(imem_ready), .stall(stall), .retire(retire),
        .imem_addr(imem_addr), .imem_rdata(imem_rdata),
        .dmem_addr(dmem_addr), .dmem_re(re), .dmem_wmask(wmask),
        .dmem_wdata(dmem_wdata), .dmem_rdata(rdata), .irq(irq),
        .halted(halted), .trap(trap)
    );

    // Alamat menentukan siapa yang diajak bicara.
    wire is_periph = (dmem_addr[31:28] == 4'h4);
    wire sel_gpio  = (dmem_addr[31:8] == 24'h400000);
    wire sel_pwm   = (dmem_addr[31:8] == 24'h400001);
    wire sel_uart  = (dmem_addr[31:8] == 24'h400002);
    wire sel_tim0  = (dmem_addr[31:8] == 24'h400003);
    wire sel_tim1  = (dmem_addr[31:8] == 24'h400004);
    wire sel_jad   = (dmem_addr[31:8] == 24'h400005);
    wire sel_aksi  = (dmem_addr[31:8] == 24'h400006);
    wire sel_aman  = (dmem_addr[31:8] == 24'h400007);

    // Memori luar tidak melihat akses ke periferal.
    assign dmem_re    = re && !is_periph;
    assign dmem_wmask = is_periph ? 4'b0000 : wmask;

    // Saat stall, tulisan ditunda supaya terjadi tepat satu kali
    // (penting untuk TGL: menulis dua kali berarti tidak berubah).
    wire [3:0]  pmask = stall ? 4'b0000 : wmask;
    wire [31:0] gpio_rdata, pwm_rdata, uart_rdata, tim0_rdata, tim1_rdata, jad_rdata, aksi_rdata, aman_rdata;
    wire [7:0]  pin_req, pin_cut;
    wire        tick_fast, tick_slow, lock_aksi, lock_tim0;
    wire [7:0]  pin_sync;
    wire [7:0]  jad_set, jad_clr, jad_tgl, aksi_set, aksi_clr, aksi_tgl;
    wire [6:0]  kejadian;
    wire [1:0]  tim_restart;
    wire        pwm_stop;
    wire [3:0]  pwm;
    wire        uart_tx;
    wire [2:0]  tim0_irq;       // timer 0 tidak punya CAPTURED
    assign irq[1:0] = tim0_irq[1:0];

    siroc_gpio u_gpio (
        .clk(clk), .rst_n(rst_n), .sel(sel_gpio), .addr(dmem_addr[7:2]),
        .wmask(pmask), .wdata(dmem_wdata), .rdata(gpio_rdata),
        .hw_set(jad_set | aksi_set), .hw_clr(jad_clr | aksi_clr), .hw_tgl(jad_tgl ^ aksi_tgl),
        .alt({uart_tx, pwm}), .pin_in(pin_in), .pin_sync(pin_sync),
        .pin_out(pin_req), .pin_oe(pin_oe)
    );

    siroc_pwm u_pwm (
        .clk(clk), .rst_n(rst_n), .sel(sel_pwm), .addr(dmem_addr[7:2]),
        .wmask(pmask), .wdata(dmem_wdata), .rdata(pwm_rdata),
        .hw_stop(pwm_stop), .ev_wrap(kejadian[5]), .pwm(pwm), .irq(irq[5])
    );

    // Membaca DATA mengambil satu byte dari antrean, jadi "re" juga hanya boleh
    // satu detak per instruksi.
    siroc_uart u_uart (
        .clk(clk), .rst_n(rst_n), .sel(sel_uart), .re(re && !stall), .addr(dmem_addr[7:2]),
        .wmask(pmask), .wdata(dmem_wdata), .rdata(uart_rdata),
        .ev_rx(kejadian[6]), .rx(pin_in[3]), .tx(uart_tx), .irq(irq[7:6])
    );

    siroc_timer #(.WIDTH(8), .CAPTURE(0)) u_timer0 (
        .clk(clk), .rst_n(rst_n), .sel(sel_tim0), .addr(dmem_addr[7:2]),
        .wmask(pmask), .wdata(dmem_wdata), .rdata(tim0_rdata), .lock(lock_tim0),
        .ext(pin_sync[0]), .cap(1'b0), .hw_restart(tim_restart[0]),
        .ev_wrap(kejadian[0]), .ev_match(kejadian[1]), .ev_cap(), .irq(tim0_irq)
    );

    siroc_timer #(.WIDTH(16), .CAPTURE(1)) u_timer1 (
        .clk(clk), .rst_n(rst_n), .sel(sel_tim1), .addr(dmem_addr[7:2]),
        .wmask(pmask), .wdata(dmem_wdata), .rdata(tim1_rdata), .lock(1'b0),
        .ext(pin_sync[1]), .cap(pin_sync[2]), .hw_restart(tim_restart[1]),
        .ev_wrap(kejadian[2]), .ev_match(kejadian[3]), .ev_cap(kejadian[4]), .irq(irq[4:2])
    );

    siroc_jadwal #(.SLOTS(2)) u_jadwal (
        .clk(clk), .rst_n(rst_n), .sel(sel_jad), .addr(dmem_addr[7:2]),
        .wmask(pmask), .wdata(dmem_wdata), .rdata(jad_rdata),
        .pin_set(jad_set), .pin_clr(jad_clr), .pin_tgl(jad_tgl), .irq(irq[9:8]),
        .tick_fast(tick_fast), .tick_slow(tick_slow)
    );

    siroc_aksi #(.RULES(2)) u_aksi (
        .clk(clk), .rst_n(rst_n), .sel(sel_aksi), .addr(dmem_addr[7:2]),
        .wmask(pmask), .wdata(dmem_wdata), .rdata(aksi_rdata), .lock(lock_aksi),
        .pin_sync(pin_sync), .event_in(kejadian),
        .pin_set(aksi_set), .pin_clr(aksi_clr), .pin_tgl(aksi_tgl),
        .pwm_stop(pwm_stop), .tim_restart(tim_restart), .irq(irq[11:10])
    );

    // Pengaman berada paling ujung: pin yang diputus mati, siapa pun yang memintanya.
    siroc_pengaman #(.CHANNELS(2)) u_pengaman (
        .clk(clk), .rst_n(rst_n), .sel(sel_aman), .addr(dmem_addr[7:2]),
        .wmask(pmask), .wdata(dmem_wdata), .rdata(aman_rdata),
        .tick_fast(tick_fast), .tick_slow(tick_slow), .pin_req(pin_req), .pin_cut(pin_cut),
        .lock_aksi(lock_aksi), .lock_tim0(lock_tim0)
    );
    assign pin_out = pin_req & ~pin_cut;

    assign rdata = sel_gpio  ? gpio_rdata :
                   sel_pwm   ? pwm_rdata  :
                   sel_uart  ? uart_rdata :
                   sel_tim0  ? tim0_rdata :
                   sel_tim1  ? tim1_rdata :
                   sel_jad   ? jad_rdata  :
                   sel_aksi  ? aksi_rdata :
                   sel_aman  ? aman_rdata :
                   is_periph ? 32'd0      : dmem_rdata;

endmodule

`default_nettype wire
