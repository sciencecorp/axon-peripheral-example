/*
 * Science Corporation — Axon Peripheral SDK (NeRV512U devkit)
 * clk_gen.sv — devkit clock tree.
 *
 * Derived from prj/axonprobes/nerv512u/src/clk_gen.sv, trimmed for the SDK
 * devkit: it emits only the three clocks the bare SoC + transport needs —
 *   clkmc  : 40 MHz  (160 MHz PLL clkop / 4 via PCLKDIV) — MainController + SoC MC domain
 *   clksoc : 80 MHz  (PLL clkos)
 *   clkusb : 60 MHz  USB clock (PLL clkos2)
 *
 * The production clk_gen also drives clk320/clk160 for the ASIC01 DDR
 * deserializer (iddrx4 / edge clock). The devkit has no on-chip neural
 * peripheral, so those outputs are dropped — clk320 is kept internal only as
 * the PCLKDIV source for clkmc.
 */

`default_nettype none
module clk_gen #(
    parameter int unsigned PLL_CLK_FREQ = 160_000_000
) (
    input  logic clki,    // 60 MHz board oscillator
    output logic lock,
    output logic clkmc,   // 40 MHz — SoC + peripherals + MainController
    output logic clksoc,  // SoC clock
    output logic clkusb   // 60 MHz USB clock
);

    // clk320 is internal only — it feeds the PCLKDIV that derives clkmc.
    logic clk320;

    generate
        if (PLL_CLK_FREQ == 160_000_000) begin : g_pll160
            pll_60mhzto160mhz pll_60to160mhz_inst0 (
                .clki_i  (clki),
                .rstn_i  (1'b1),
                .clkop_o (clk320),
                .clkos_o (clksoc),
                .clkos2_o(clkusb),
                .lock_o  (lock)
            );
        end
    endgenerate

    PCLKDIV #(
        .DIV_PCLKDIV("X4")
    ) u_pclkdiv (
        .CLKIN  (clk320),
        .LSRPDIV(1'h0),
        .CLKOUT (clkmc)
    );

endmodule

`default_nettype wire
