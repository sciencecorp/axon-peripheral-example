
module clk_gen #(
    parameter unsigned PLL_CLK_FREQ = 160_000_000
) (
    input  logic clki,
    output logic lock,
    output logic clk0,    // PLL CLKOP (high-rate clock: 160 MHz @ PLL_CLK_FREQ=160M)
    output logic clk1,    // clk0 / 2 via ECLKDIV (SDR-rate edge clock; aliased to clksdr)
    output logic clksdr,
    output logic clkmc
);

    /* If you change this PLL, don't forget to change PLL_CLK_FREQ Frequency parameters in the NeRV512U Wrapper.
Also for the CPU's serial output to work at the set baud rate, you need to set the correct SOC clock frequency in the nucleus_soc's UART module inside Lattice Propel Builder
Update the top.sdc file to use the correct clocks as well.
To generate 160 MHz WCLK bitstream, use the pll_60mhzto320mhz module, and to generate the 80MHz WCLK bitstream, use the pll_60mhzto160mhz module.
*/
    logic lock_main_pll;
    logic lock_serdes_pll;
    generate
        if (PLL_CLK_FREQ == 160_000_000) begin : g_pll160
            pll_48mhzto160mhz pll_48to160mhz_inst0 (
                .clki_i (clki),
                .rstn_i (1'b1),
                .clkop_o(clk0),
                .lock_o (lock_main_pll)
            );
        end else if (PLL_CLK_FREQ == 320_000_000) begin : g_pll320
            pll_48mhzto320mhz pll_48to320mhz_inst0 (
                .clki_i (clki),
                .rstn_i (1'b1),
                .clkop_o(clk0),
                .lock_o (lock_main_pll)
            );
        end
    endgenerate

    // Creates serdes clock with added ppm error to ensure that the clock drift is in one direction
    // pll_txserdes pll_txserdes_inst0 (
    //     .clki_i (clki),
    //     .rstn_i (1'b1),
    //     .clkop_o(clksdr),
    //     .lock_o (lock_serdes_pll)
    // );
    assign clksdr = clk1;
    assign lock   = lock_main_pll;  // && lock_serdes_pll;

    PCLKDIV #(
        .DIV_PCLKDIV("X4")
    ) the_only_pclkdiv_on_the_whole_dang_chip_wtf (
        .CLKIN  (clk0),
        .LSRPDIV(1'h0),
        .CLKOUT (clkmc)
    );

    logic clk_tmp;

    ECLKSYNC #(
        .STOP_EN("DISABLE")
    ) eclksync_inst0 (
        .ECLKIN(clk0),
        .ECLKOUT(clk_tmp),
        .STOP(1'h0)
    );

    ECLKDIV #(
        .ECLK_DIV("2"),
        .GSR("DISABLED")
    ) eclk_div_inst0 (
        .DIVOUT(clk1),
        .DIVRST(1'h0),
        .ECLKIN(clk_tmp),
        .SLIP  (1'h0)
    );

endmodule

