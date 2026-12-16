// Aksi otomatis SiroC: kejadian di satu blok langsung menggerakkan blok lain, tanpa
// CPU. Program cukup menulis aturannya sekali: "kalau INI terjadi, lakukan ITU".
//
//   alamat      nama    fungsi
//   0x00        STATUS  bit i = aturan i pernah bekerja. Tulis 1 = hapus.
//   0x10 + 4*i  ATURAN  aturan i, ditulis utuh 32 bit (sw), terbaca 0:
//     Kejadian
//       bit 2:0   N      nomor pin, atau nomor kejadian dalam
//       bit 4:3   KAPAN  untuk pin: 0 = saat naik       1 = saat turun
//                                   2 = selama bernilai 1  3 = selama bernilai 0
//       bit 5     DALAM  0 = pin masukan N, 1 = kejadian dalam nomor N:
//                        0 timer 0 satu putaran   1 timer 0 langkah CMP
//                        2 timer 1 satu putaran   3 timer 1 langkah CMP
//                        4 timer 1 mencatat       5 PWM satu putaran
//                        6 UART menerima byte     7 tidak pernah
//       bit 7     AKTIF  1 = aturan dipakai
//     Aksi, boleh beberapa sekaligus
//       bit 15:8  pin keluaran mana saja
//       bit 17:16 0 = biarkan, 1 = nyalakan, 2 = matikan, 3 = balik
//       bit 18    hentikan PWM (CTRL-nya menjadi 0, keempat kanal mati)
//       bit 19    timer 0 mulai lagi dari 0
//       bit 20    timer 1 mulai lagi dari 0
//
// Pin luar butuh 2 detak untuk diselaraskan dengan clk, lalu aksinya berlaku di akhir
// detak berikutnya: paling lama 3 detak (75 ns pada 40 MHz) sejak pin berubah.
//
// Aturan tetap bekerja walaupun CPU sibuk, macet, atau berhenti. Selama kejadian
// "selama bernilai 1/0" masih berlangsung, program pun tidak bisa menyalakan PWM lagi.

`default_nettype none

module siroc_aksi #(
    parameter RULES = 2             // 1 sampai 8
) (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        sel,
    input  wire [5:0]  addr,        // nomor kata: alamat byte dibagi 4
    input  wire [3:0]  wmask,
    input  wire [31:0] wdata,
    output reg  [31:0] rdata,
    input  wire        lock,        // 1 = aturan tidak bisa ditulis lagi (pengaman)

    // Kejadian
    input  wire [7:0]  pin_sync,    // pin masukan yang sudah selaras dengan clk
    input  wire [6:0]  event_in,    // kejadian dalam, masing-masing 1 selama satu detak

    // Aksi, berlaku di akhir detak ini
    output reg  [7:0]  pin_set,
    output reg  [7:0]  pin_clr,
    output reg  [7:0]  pin_tgl,
    output reg         pwm_stop,
    output reg  [1:0]  tim_restart,
    output wire [RULES-1:0] irq    // permintaan interupsi: aturan i pernah bekerja (STATUS)
);

    reg [4:0]       src    [0:RULES-1];
    reg [12:0]      act    [0:RULES-1];
    reg             dalam  [0:RULES-1];
    reg [RULES-1:0] en, old, ready, fired;
    reg [RULES-1:0] we_rule, level, fire;
    integer i, k, n;                // satu penghitung untuk tiap blok always

    wire we_word   = sel && (&wmask);
    wire we_status = sel && addr == 6'd0 && wmask[0];

    // --- Apakah kejadiannya terjadi sekarang ---
    // "ready" 0 selama satu detak setelah aturan ditulis, supaya pindah ke pin lain
    // tidak dikira pinnya berubah.
    always @(*) begin
        for (i = 0; i < RULES; i = i + 1) begin
            we_rule[i] = we_word && addr == 4 + i && !lock;
            // Bit 3 membalik pin, jadi "turun" dan "bernilai 0" ikut tercakup.
            level[i]   = pin_sync[src[i][2:0]] ^ src[i][3];
            fire[i]    = en[i] && ready[i] &&
                         (dalam[i] ? (src[i][2:0] != 3'd7) && event_in[src[i][2:0]]
                                    : level[i] && (src[i][4] || !old[i]));
        end
    end

    // --- Aksi semua aturan digabung ---
    always @(*) begin
        pin_set     = 8'd0;
        pin_clr     = 8'd0;
        pin_tgl     = 8'd0;
        pwm_stop    = 1'b0;
        tim_restart = 2'b00;
        for (k = 0; k < RULES; k = k + 1)
            if (fire[k]) begin
                case (act[k][9:8])
                    2'd1:    pin_set = pin_set | act[k][7:0];
                    2'd2:    pin_clr = pin_clr | act[k][7:0];
                    2'd3:    pin_tgl = pin_tgl ^ act[k][7:0];
                    default: ;
                endcase
                pwm_stop    = pwm_stop    | act[k][10];
                tim_restart = tim_restart | act[k][12:11];
            end
    end

    always @(posedge clk) begin
        for (n = 0; n < RULES; n = n + 1)
            if (we_rule[n]) begin
                src[n]    <= wdata[4:0];
                dalam[n]  <= wdata[5];
                act[n]    <= wdata[20:8];
            end
        if (!rst_n) begin
            en    <= {RULES{1'b0}};
            old   <= {RULES{1'b0}};
            ready <= {RULES{1'b0}};
            fired <= {RULES{1'b0}};
        end else begin
            for (n = 0; n < RULES; n = n + 1)
                if (we_rule[n]) en[n] <= wdata[7];
            old   <= level;
            ready <= ~we_rule;
            // Kejadian baru menang atas penghapusan.
            fired <= fire | (fired & ~(we_status ? wdata[RULES-1:0] : {RULES{1'b0}}));
        end
    end

    always @(*) begin
        rdata = 32'd0;
        if (addr == 6'd0) rdata[RULES-1:0] = fired;
    end

    assign irq = fired;

endmodule

`default_nettype wire
