// AUTO-GENERATED — checksum: 9583a6721d94cb57ee6a8503932cb983464cba5a74c9a13056a85d4127bed2ef
/*
 * Science Corporation — Axon Peripheral SDK
 * via_top.sv — Generated from peripheral.yaml by axon-peripheral-sdk codegen.
 *
 * You can hand-edit this file. The `// AUTO-GENERATED — checksum: <sha>` line
 * at the top is the file's fingerprint: it lets `axon-peripheral-sdk generate`
 * notice that you've modified the file and refuse to overwrite your edits.
 * If you want a fresh re-emit (discarding your hand-edits), pass
 * `--force` to acknowledge the loss.
 *
 * The body wires the board pins and 1 user peripheral into the SDK
 * transport and drives the AC power H-bridge. Other FPGA pins are free for
 * `peripheral.yaml fpga.io[]` claims.
 */

`resetall `default_nettype none `timescale 1ns / 1ps
module via_top #(
    parameter int unsigned ENCAP_FIFO_DEPTH_axon_test_source = 1024,
    parameter int unsigned DECAP_FIFO_DEPTH_axon_test_source = 128
) (
    input  wire        ext_xo_i,            // 48 MHz input clock

    output logic       ir_txa_o,

    input  wire        nrf_sclk_i,
    input  wire        nrf_csn_i,
    input  wire        nrf_mosi_i,
    output wire        nrf_miso_o,
    input  wire        nrf_irq_o,           // scIR nRF INT: enables the AC power PWM

    // AC power H-bridge drive: F9 = ac_pwm_p_o, G9 = ac_pwm_n_o. These pins
    // drive the two legs of the implant's AC power H-bridge with a 192 kHz
    // complementary PWM that runs only while the scIR nRF holds INT
    // (nrf_irq_o) high. Both pins are low in reset and within two ext_xo_i
    // edges of INT falling. The AC firmware on the nRF turns AC_EN on, holds,
    // then raises INT; it lowers INT at least 10 us before it turns AC_EN off.
    // The nRF owns AC power on/off: your peripheral must not drive these pins
    // or bypass the INT gate.
    output logic       ac_pwm_p_o,
    output logic       ac_pwm_n_o,

    // AC data pins: E7 = mux01_sclk_o, F6 = mux01_csn_o, E9 = mux01_mosi_o,
    // E8 = mux01_rstb_o (E7/F6 and E9/E8 are differential pairs). While the
    // scIR nRF holds AC_EN high the board routes these pins to the
    // implant-side AC data lines; otherwise they reach the implant's
    // multiplexer ASIC. The generated top, and the example axon test source,
    // leave them idle: driven low below. If your AC data path needs them, add
    // output ports to your peripheral module, connect them on its instance in
    // this file, and replace the matching `assign mux01_*_o = 1'b0;` lines.
    // Then build with `--keep src/via_top.sv` so your edits are kept
    // (`generate --force` would discard them). The framework region of
    // scir_sdk.pdc already constrains these four pins, so do not claim them
    // in peripheral.yaml fpga.io[].
    output logic       mux01_sclk_o,
    output logic       mux01_csn_o,
    output logic       mux01_mosi_o,
    output logic       mux01_rstb_o);

    // ------------------------------------------------------------------------
    // Configuration constants — N user peripherals, zero built-ins. The
    // transport bundle's AXI-Stream switch scales 1:1 with N_USER (the
    // transport handles its own host-side wiring internally).
    // ------------------------------------------------------------------------
    localparam unsigned N_USER          = 1;
    localparam unsigned S_COUNT         = 1;  // S_COUNT         = N_USER
    localparam unsigned M_COUNT         = 1;  // M_COUNT         = N_USER
    localparam unsigned DATA_WIDTH      = 32;
    localparam unsigned ID_ENABLE       = 1;
    localparam unsigned ID_WIDTH        = 8;
    localparam unsigned DEST_WIDTH      = 1;
    localparam unsigned USER_ENABLE     = 1;
    localparam unsigned USER_WIDTH      = 1;
    // Advertised packet ceiling and endpoint FIFO bound (the profile's).
    localparam int unsigned MAX_PACKET_WORDS = 2048;
    // Transport TX frame FIFO depth in words: build.transport_max_packet_words,
    // else above two of the largest packets on a link profile, else two
    // ceiling-size packets. Buffering headroom only, never a larger packet.
    localparam int unsigned TX_BUFFER_WORDS = 4096;

    // localparam GIT_HASH; generated into this project's src/ at build time and
    // forwarded to the transport so READ_DEVICE_INFO reports the user repo's HEAD.
    `include "git_hash.sv"

    // User peripheral IDs (pinned in peripheral.yaml, must lie in 0xF001..0xFFFE)
    localparam unsigned USER_axon_test_source_ID = 16'hF001;

    // ------------------------------------------------------------------------
    // Clocks, reset, PLL — board clocks, reset, PLL.
    // ------------------------------------------------------------------------
    localparam unsigned INPUT_CLK_FREQ = 48_000_000;   // ext_xo_i board oscillator
    localparam unsigned CLK0_FREQ      = 160_000_000;  // clk_gen PLL output (clk0)
    localparam unsigned SDR_CLK_FREQ   = 80_000_000;   // clksdr (serdes TX)
    localparam unsigned CLKMC_FREQ     = CLK0_FREQ / 4;  // clkmc (SoC + peripherals, 40 MHz)

    logic clkmc, clksdr, pll_locked;
    logic rst, clear_counter;
    logic [4:0] reset_count;
    logic [1:0] rst_sync;

    // clkmc clocks the user peripherals; clksdr clocks the transport link.
    clk_gen #(.PLL_CLK_FREQ(CLK0_FREQ)) u_clk_gen (
        .clki  (ext_xo_i),
        .lock  (pll_locked),
        .clk0  (),
        .clk1  (),
        .clksdr(clksdr),
        .clkmc (clkmc)
    );

    always @(posedge ext_xo_i) begin
        clear_counter <= !pll_locked;
        rst <= (reset_count != 31);
        if (clear_counter)             reset_count <= 0;
        else if (reset_count != 31)    reset_count <= reset_count + 1;
    end
    always_ff @(posedge clkmc) rst_sync <= {rst_sync[0], rst};

    // ------------------------------------------------------------------------
    // AC power H-bridge PWM, ext_xo_i (48 MHz) domain. INT high runs the
    // complementary drive; INT low forces both legs low. Do not edit.
    //
    // Period 2 * AC_HALF_PERIOD_CYCLES = 250 cycles (192 kHz). Count c of each
    // period drives, one cycle later (registered decode):
    //   [0, D)        both low      [D, H)      ac_pwm_p_o high (121 cycles)
    //   [H, H + D)    both low      [H + D, 2H) ac_pwm_n_o high (121 cycles)
    // so every enable starts with dead time and each commutation has D low cycles.
    // ------------------------------------------------------------------------
    localparam int unsigned AC_DEAD_CYCLES = 4;
    // 48 MHz / (2 * 125) = 192 kHz H-bridge drive.
    localparam int unsigned AC_HALF_PERIOD_CYCLES = 125;
    localparam int unsigned AC_PERIOD_CYCLES = 2 * AC_HALF_PERIOD_CYCLES;
    localparam int unsigned AC_COUNT_WIDTH = $clog2(AC_PERIOD_CYCLES);
    localparam logic [AC_COUNT_WIDTH-1:0] AC_COUNT_LAST = AC_COUNT_WIDTH'(AC_PERIOD_CYCLES - 1);
    localparam logic [AC_COUNT_WIDTH-1:0] AC_P_START = AC_COUNT_WIDTH'(AC_DEAD_CYCLES);
    localparam logic [AC_COUNT_WIDTH-1:0] AC_N_START =
        AC_COUNT_WIDTH'(AC_HALF_PERIOD_CYCLES + AC_DEAD_CYCLES);
    localparam logic [AC_COUNT_WIDTH-1:0] AC_HALF = AC_COUNT_WIDTH'(AC_HALF_PERIOD_CYCLES);

    // INT is asynchronous to ext_xo_i: two-flop synchronizer.
    (* async_reg = "true", syn_preserve = 1 *) logic [1:0] ac_pwm_enable_sync;
    logic                      ac_pwm_enable;
    logic [AC_COUNT_WIDTH-1:0] ac_pwm_count;
    logic                      ac_pwm_p_q;
    logic                      ac_pwm_n_q;

    always_ff @(posedge ext_xo_i) begin
        if (rst) begin
            ac_pwm_enable_sync <= 2'b00;
        end else begin
            ac_pwm_enable_sync <= {ac_pwm_enable_sync[0], nrf_irq_o};
        end
    end
    assign ac_pwm_enable = ac_pwm_enable_sync[1];

    always_ff @(posedge ext_xo_i) begin
        if (rst || !ac_pwm_enable) begin
            ac_pwm_count <= '0;
            ac_pwm_p_q   <= 1'b0;
            ac_pwm_n_q   <= 1'b0;
        end else begin
            if (ac_pwm_count == AC_COUNT_LAST) begin
                ac_pwm_count <= '0;
            end else begin
                ac_pwm_count <= ac_pwm_count + 1'b1;
            end
            ac_pwm_p_q <= (ac_pwm_count >= AC_P_START) && (ac_pwm_count < AC_HALF);
            ac_pwm_n_q <= (ac_pwm_count >= AC_N_START);
        end
    end

    // Masking with the synchronized enable takes both legs low on the second XO
    // edge after INT falls, without waiting a third edge for the registers. A leg
    // can only rise after D cycles with the other leg low, so a coincident rise
    // and mask can never overlap the legs.
    assign ac_pwm_p_o = ac_pwm_p_q && ac_pwm_enable;
    assign ac_pwm_n_o = ac_pwm_n_q && ac_pwm_enable;

    // AC data pins, idle low. Replace a tie-off with your peripheral's output
    // to use the pin (see the port list).
    assign mux01_sclk_o = 1'b0;
    assign mux01_csn_o  = 1'b0;
    assign mux01_mosi_o = 1'b0;
    assign mux01_rstb_o = 1'b0;

    logic [31:0] central_address;

    // ------------------------------------------------------------------------
    // User peripherals: one block per peripheral.yaml entry, in order. This is
    // where your peripheral replaces the example axon test source: point that
    // entry's fpga.module and fpga.sources at your module (or replace the
    // entry) and re-run generate; the block below then instantiates yours.
    // ------------------------------------------------------------------------
    // ------------------------------------------------------------------------
    // User peripheral — axon_test_source (module=axon_test_source_peripheral_top, id=16'hF001)
    // ------------------------------------------------------------------------
    initial begin : check_fifo_depth_axon_test_source
        if ((ENCAP_FIFO_DEPTH_axon_test_source < 8) ||
            (ENCAP_FIFO_DEPTH_axon_test_source > MAX_PACKET_WORDS) ||
            ((ENCAP_FIFO_DEPTH_axon_test_source & (ENCAP_FIFO_DEPTH_axon_test_source - 1)) != 0)) begin
            $fatal(1, "ENCAP_FIFO_DEPTH_axon_test_source must be a power of two in [8, %0d]", MAX_PACKET_WORDS);
        end
        if ((DECAP_FIFO_DEPTH_axon_test_source < 16) ||
            (DECAP_FIFO_DEPTH_axon_test_source > MAX_PACKET_WORDS) ||
            ((DECAP_FIFO_DEPTH_axon_test_source & (DECAP_FIFO_DEPTH_axon_test_source - 1)) != 0)) begin
            $fatal(1, "DECAP_FIFO_DEPTH_axon_test_source must be a power of two in [16, %0d]", MAX_PACKET_WORDS);
        end
    end

    // Transport-side interfaces — wider tdest/tid carry the axis_switch
    // routing index across the SDK transport bundle.
    axi4_stream_interface #(
        .DATA_WIDTH(DATA_WIDTH),
        .ID_WIDTH  (ID_WIDTH),
        .DEST_WIDTH(DEST_WIDTH + $clog2(M_COUNT + 1)),
        .USER_WIDTH(USER_WIDTH)
    ) axon_test_source_transport_s_if ();

    axi4_stream_interface #(
        .DATA_WIDTH(DATA_WIDTH),
        .ID_WIDTH  (ID_WIDTH + $clog2(S_COUNT + 1)),
        .DEST_WIDTH(DEST_WIDTH),
        .USER_WIDTH(USER_WIDTH)
    ) axon_test_source_transport_m_if ();

    // Peripheral-side interfaces — the user peripheral sees these directly
    // on its rx_axis / tx_axis ports (tid=8, tdest=1, tuser=1).
    axi4_stream_interface #(
        .DATA_WIDTH(DATA_WIDTH),
        .ID_WIDTH  (ID_WIDTH),
        .DEST_WIDTH(DEST_WIDTH),
        .USER_WIDTH(USER_WIDTH)
    ) axon_test_source_src_axis_if ();

    axi4_stream_interface #(
        .DATA_WIDTH(DATA_WIDTH),
        .ID_WIDTH  (ID_WIDTH),
        .DEST_WIDTH(DEST_WIDTH),
        .USER_WIDTH(USER_WIDTH)
    ) axon_test_source_sink_axis_if ();

    decap #(
        .DEPTH(DECAP_FIFO_DEPTH_axon_test_source)
    ) u_decap_axon_test_source (
        .clk         (clkmc),
        .rstn        (~rst_sync[1]),
        .sink_axis_if(axon_test_source_transport_m_if),
        .src_axis_if (axon_test_source_sink_axis_if)
    );

    // Encap commits only complete wire frames; oversize frames are dropped whole.
    encap #(
        .DEPTH(ENCAP_FIFO_DEPTH_axon_test_source)
    ) u_encap_axon_test_source (
        .clk         (clkmc),
        .rstn        (~rst_sync[1]),
        // Source address = controller base | this peripheral's 1-based
        // connection index (switch-port order; index in the low 8 bits, <=255).
        // USER_*_ID is the enumeration id (see .peripheral_ids below), NOT the
        // address — ORing the full dev id (0xF001..) here corrupts bits [15:8].
        .periph_addr (central_address | 32'd1),
        .dest_addr   (32'h0000_0000),
        .sink_axis_if(axon_test_source_src_axis_if),
        .src_axis_if (axon_test_source_transport_s_if)
    );

    axon_test_source_peripheral_top #(
        .MAX_TX_PAYLOAD_WORDS(1017)
    ) u_user_axon_test_source (
        .clk         (clkmc),
        .rst         (rst_sync[1]),
        // This peripheral's own address (matches the encap source stamp above).
        .periph_addr (central_address | 32'd1),
        .rx_axis     (axon_test_source_sink_axis_if),
        .tx_axis     (axon_test_source_src_axis_if)
    );

    // ------------------------------------------------------------------------
    // Transport — the SDK-shipped bundle: the board link and the AXI-Stream
    // switch. Switch ports get the user peripherals in the order they appear
    // in peripheral.yaml.
    // ------------------------------------------------------------------------
    logic serial_data_out;
    logic [31:0] debug_data_serdes_tx;
    logic        debug_data_serdes_tx_valid;
    logic [31:0] debug_data_packet_crc;
    logic [31:0] debug_data_mc;

    transport #(
        .MAX_PACKET_WORDS(MAX_PACKET_WORDS),
        .TX_BUFFER_WORDS (TX_BUFFER_WORDS),
        .IS_SUB_AXON  (1),
        .S_COUNT      (S_COUNT),
        .M_COUNT      (M_COUNT),
        .DATA_WIDTH   (DATA_WIDTH),
        .ID_ENABLE    (ID_ENABLE),
        .S_ID_WIDTH   (ID_WIDTH),
        .M_DEST_WIDTH (DEST_WIDTH),
        .USER_ENABLE  (USER_ENABLE),
        .USER_WIDTH   (USER_WIDTH),
        .SDR_CLK_FREQ (SDR_CLK_FREQ),
        .REF_CLK_FREQ (CLKMC_FREQ),
        .GIT_HASH     (GIT_HASH)
    ) u_transport (
        .clk_mc       (clkmc),
        .clk_sdr      (clksdr),
        .rst          (rst_sync[1]),
        .nrf_sclk_i   (nrf_sclk_i),
        .nrf_csn_i    (nrf_csn_i),
        .nrf_mosi_i   (nrf_mosi_i),
        .nrf_miso_o   (nrf_miso_o),
        .serial_data_o(serial_data_out),

        .s_axis_tdata ({ axon_test_source_transport_s_if.tdata }),
        .s_axis_tvalid({ axon_test_source_transport_s_if.tvalid }),
        .s_axis_tready({ axon_test_source_transport_s_if.tready }),
        .s_axis_tlast ({ axon_test_source_transport_s_if.tlast }),
        .s_axis_tid   ({ axon_test_source_transport_s_if.tid }),
        .s_axis_tdest ({ axon_test_source_transport_s_if.tdest }),
        .s_axis_tuser ({ axon_test_source_transport_s_if.tuser }),

        .m_axis_tdata ({ axon_test_source_transport_m_if.tdata }),
        .m_axis_tvalid({ axon_test_source_transport_m_if.tvalid }),
        .m_axis_tready({ axon_test_source_transport_m_if.tready }),
        .m_axis_tlast ({ axon_test_source_transport_m_if.tlast }),
        .m_axis_tid   ({ axon_test_source_transport_m_if.tid }),
        .m_axis_tdest ({ axon_test_source_transport_m_if.tdest }),
        .m_axis_tuser ({ axon_test_source_transport_m_if.tuser }),

        .peripheral_ids({ USER_axon_test_source_ID }),
        .central_address(central_address),

        .debug_data_serdes_tx_o      (debug_data_serdes_tx),
        .debug_data_serdes_tx_valid_o(debug_data_serdes_tx_valid),
        .debug_data_packet_crc_o     (debug_data_packet_crc),
        .debug_data_mc_o             (debug_data_mc)
    );

    assign ir_txa_o = serial_data_out;

endmodule
`default_nettype wire
