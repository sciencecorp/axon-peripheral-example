# >>> AXON PERIPHERAL SDK FRAMEWORK CONSTRAINTS (generated; do not edit) >>>
# SDK Via timing constraints.
#
# This is the FRAMEWORK region of <project>/src/scir_sdk.sdc: `axon-peripheral-sdk
# generate` re-emits it on every run. Do not edit here — add your own timing
# constraints in the user-append region below the framework end marker, which
# `generate` preserves verbatim.

# >>> board lines: new-sdk-profile --generate rewrites this block >>>
create_clock -name {clk_i} -period 20.8333 [get_ports ext_xo_i]
create_clock -name {nrf_sclk} -period 125 [get_ports nrf_sclk_i]
# <<< board lines <<<

create_clock -name {clkmc} -period 25 [get_nets clkmc]
create_clock -name {clksdr} -period 12.5 [get_nets clksdr]

set_clock_groups -asynchronous \
    -group [get_clocks clkmc] \
    -group [get_clocks clksdr] \
    -group [get_clocks clk_i] \
    -group [get_clocks nrf_sclk]

set_false_path -from [get_ports nrf_irq_o] -to [get_cells {ac_pwm_enable_sync[0]}]
# <<< AXON PERIPHERAL SDK FRAMEWORK CONSTRAINTS <<<

# ---------------------------------------------------------------------------
# Add your peripheral pin/timing constraints below. Everything below the
# framework block above is yours and is preserved across
# `axon-peripheral-sdk generate`.
# ---------------------------------------------------------------------------
