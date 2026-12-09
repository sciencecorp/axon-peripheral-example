# >>> AXON PERIPHERAL SDK FRAMEWORK CONSTRAINTS (generated; do not edit) >>>
# SDK NeRV512U Devkit timing constraints.
#
# This is the FRAMEWORK region of <project>/src/nerv512u_sdk.sdc:
# `axon-peripheral-sdk generate` re-emits it on every run. Do not edit here — add
# your own timing constraints in the user-append region below the framework end
# marker, which `generate` preserves verbatim.

create_clock -name {clk_i} -period 16.66667 [get_ports clki]

create_clock -name {clkmc} -period 25 [get_nets clkmc]
create_clock -name {clksoc} -period 12.5 [get_nets clksoc]
create_clock -name {clkusb} -period 16.6667 [get_nets clkusb]

set_clock_groups -asynchronous \
    -group [get_clocks clkmc] \
    -group [get_clocks clksoc] \
    -group [get_clocks clkusb] \
    -group [get_clocks clk_i]
# <<< AXON PERIPHERAL SDK FRAMEWORK CONSTRAINTS <<<

# ---------------------------------------------------------------------------
# Add your peripheral pin/timing constraints below. Everything below the
# framework block above is yours and is preserved across
# `axon-peripheral-sdk generate`.
# ---------------------------------------------------------------------------
