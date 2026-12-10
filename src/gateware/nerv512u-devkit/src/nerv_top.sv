// AUTO-GENERATED — checksum: 67c574aac94fa0f5fe12321abec8bd443a4a06d3617b4e2aecab9c73071643a9
/*
 * Science Corporation — Axon Peripheral SDK
 * nerv_top.sv — Generated from peripheral.yaml by axon-peripheral-sdk codegen.
 *
 * You can hand-edit this file. The `// AUTO-GENERATED — checksum: <sha>` line
 * at the top is the file's fingerprint: it lets `axon-peripheral-sdk generate`
 * notice that you've modified the file and refuse to overwrite your edits.
 * If you want a fresh re-emit (discarding your hand-edits), pass
 * `--force` to acknowledge the loss.
 *
 * The body wires the board pins (60 MHz clock, USB 3, debug UART) and
 * 1 user peripheral into the SDK transport. Other FPGA pins are free
 * for `peripheral.yaml fpga.io[]` claims.
 */

`resetall `timescale 1ns / 1ps `default_nettype none
module nerv_top #(
    parameter int unsigned ENCAP_FIFO_DEPTH_axon_test_source = 2048,
    parameter int unsigned DECAP_FIFO_DEPTH_axon_test_source = 128
) (
    input  wire        clki,        // 60 MHz input clock
    output logic       clki_en,     // oscillator enable

    // USB 3 host link
    input  wire        REFINCLKEXTM_i,
    input  wire        REFINCLKEXTP_i,
    inout  wire        RESEXTUSB2,
    input  wire        RXM_i,
    input  wire        RXP_i,
    output logic       TXM_o,
    output logic       TXP_o,
    inout  wire        VBUS_i,
    inout  wire        usb23_DM,
    inout  wire        usb23_DP,

    // UART debug + board power-sequencing trigger
    input  wire        uart_rx,
    output logic       uart_tx,
    input  wire        spiflash_controller_miso_i,
    output logic       spiflash_controller_csn_o,
    output logic       spiflash_controller_sclk_o,
    output logic       spiflash_controller_mosi_o,
    output logic       spiflash_controller_wpj_o,
    output logic       spiflash_controller_hold_o,

    input  wire  [2:0] gpio_trigger_data_i,
    output logic       vbus_trig);

    assign clki_en = 1'b1;

    // Keep the SPI flash out of hold.
    assign spiflash_controller_hold_o = 1'b1;

    // ------------------------------------------------------------------------
    // Configuration constants — N user peripherals, zero built-ins. The
    // transport bundle's AXI-Stream switch scales 1:1 with N_USER (the
    // transport handles its own host-side wiring internally).
    // ------------------------------------------------------------------------
    localparam unsigned N_USER      = 1;
    localparam unsigned S_COUNT     = 1;  // S_COUNT     = N_USER
    localparam unsigned M_COUNT     = 1;  // M_COUNT     = N_USER
    localparam unsigned DATA_WIDTH  = 32;
    localparam unsigned ID_ENABLE   = 1;
    localparam unsigned ID_WIDTH    = 8;
    localparam unsigned DEST_WIDTH  = 1;
    localparam unsigned USER_ENABLE = 1;
    localparam unsigned USER_WIDTH  = 1;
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
    // Clocks, reset, PLL — clk_gen emits clkmc (40 MHz, user peripherals),
    // clkusb (60 MHz USB) and clksoc (SoC).
    // ------------------------------------------------------------------------
    localparam unsigned PLL_CLK_FREQ = 160_000_000;  // clk_gen PLL config

    logic clkmc, clkusb, clksoc, pll_locked;
    logic rst, clear_counter;
    logic [4:0] reset_count;
    logic [1:0] rst_sync;      // synchronized into clkmc
    logic [1:0] rst_sync_soc;  // synchronized into clksoc

    clk_gen #(.PLL_CLK_FREQ(PLL_CLK_FREQ)) u_clk_gen (
        .clki  (clki),
        .lock  (pll_locked),
        .clkmc (clkmc),
        .clksoc(clksoc),
        .clkusb(clkusb)
    );

    always @(posedge clki) begin
        clear_counter <= !pll_locked;
        rst <= (reset_count != 31);
        if (clear_counter)          reset_count <= 0;
        else if (reset_count != 31) reset_count <= reset_count + 1;
    end
    always_ff @(posedge clkmc)  rst_sync     <= {rst_sync[0], rst};
    always_ff @(posedge clksoc) rst_sync_soc <= {rst_sync_soc[0], rst};

    // ------------------------------------------------------------------------
    // VBUS trigger and debug UART. The board is bus-powered, so vbus_trig is
    // asserted at once. uart_tx carries the SoC debug UART.
    // ------------------------------------------------------------------------
    logic soc_uart_tx;

    assign vbus_trig = 1'b1;
    assign uart_tx   = soc_uart_tx;

    // Trigger port count and inversion are profile data; the pads are fixed
    // framework lines in the seed PDC.
    localparam unsigned GPIO_WIDTH = 3;
    logic [GPIO_WIDTH-1:0] gpio_trigger_meta, gpio_trigger_sync;
    logic [31:0] gpio_trigger_data;
    // Undo each board-inverted pad (invert_mask).
    wire [GPIO_WIDTH-1:0] gpio_trigger_board = {gpio_trigger_data_i[2], gpio_trigger_data_i[1], ~gpio_trigger_data_i[0]};
    always_ff @(posedge clkmc) begin
        if (rst_sync[1]) begin
            gpio_trigger_meta <= '0;
            gpio_trigger_sync <= '0;
        end else begin
            gpio_trigger_meta <= gpio_trigger_board;
            gpio_trigger_sync <= gpio_trigger_meta;
        end
    end
    assign gpio_trigger_data = {29'h00000000, gpio_trigger_sync};

    // verilator lint_off UNUSED
    wire _unused_gpio_trigger = &{1'b0, gpio_trigger_data};
    // verilator lint_on UNUSED

    logic [31:0] central_address;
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
        .MAX_TX_PAYLOAD_WORDS(2041)
    ) u_user_axon_test_source (
        .clk         (clkmc),
        .rst         (rst_sync[1]),
        // This peripheral's own address (matches the encap source stamp above).
        .periph_addr (central_address | 32'd1),
        .rx_axis     (axon_test_source_sink_axis_if),
        .tx_axis     (axon_test_source_src_axis_if)
    );

    // ------------------------------------------------------------------------
    // Transport — the SDK-shipped bundle: the USB 3 host link and the
    // AXI-Stream switch. Switch ports get the user peripherals in the order
    // they appear in peripheral.yaml.
    // ------------------------------------------------------------------------
    logic [15:0] lram_fifo_status_depth;
    logic [ 7:0] debug_o;
    logic [31:0] debug_data_mc;

    transport #(
        .MAX_PACKET_WORDS(MAX_PACKET_WORDS),
        .TX_BUFFER_WORDS (TX_BUFFER_WORDS),
        .IS_SUB_AXON  (0),
        .S_COUNT      (S_COUNT),
        .M_COUNT      (M_COUNT),
        .DATA_WIDTH   (DATA_WIDTH),
        .ID_ENABLE    (ID_ENABLE),
        .S_ID_WIDTH   (ID_WIDTH),
        .M_DEST_WIDTH (DEST_WIDTH),
        .USER_ENABLE  (USER_ENABLE),
        .USER_WIDTH   (USER_WIDTH),
        .GIT_HASH     (GIT_HASH)
    ) u_transport (
        .clkusb        (clkusb),
        .clkmc         (clkmc),
        .clksoc        (clksoc),
        .rst_mc        (rst_sync[1]),
        .rst_soc       (rst_sync_soc[1]),

        .REFINCLKEXTM_i(REFINCLKEXTM_i),
        .REFINCLKEXTP_i(REFINCLKEXTP_i),
        .RESEXTUSB2    (RESEXTUSB2),
        .RXM_i         (RXM_i),
        .RXP_i         (RXP_i),
        .TXM_o         (TXM_o),
        .TXP_o         (TXP_o),
        .VBUS_i        (VBUS_i),
        .usb23_DM      (usb23_DM),
        .usb23_DP      (usb23_DP),

        .uart_rxd_i    (uart_rx),
        .uart_txd_o    (soc_uart_tx),
        .debug_o       (debug_o),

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

        .lram_fifo_status_depth(lram_fifo_status_depth),
        .debug_data_mc_o       (debug_data_mc),
        .spiflash_miso_i       (spiflash_controller_miso_i),
        .spiflash_mosi_o       (spiflash_controller_mosi_o),
        .spiflash_sclk_o       (spiflash_controller_sclk_o),
        .spiflash_ss_n_o       (spiflash_controller_csn_o),
        .spiflash_wpj_o        (spiflash_controller_wpj_o)
    );

endmodule
`default_nettype wire
