# Keep the vendor AI_CORE_CLK PLL present, but lower CLKOUT0 from 1.0ns
# to 2.0ns so it meets 7-series BUFG/PLL minimum-period requirements.
#
# The vendor netlist configures:
#   CLKIN1 = 5.000ns
#   CLKFBOUT_MULT = 5
#   CLKOUT0_DIVIDE = 1
# which creates a 1GHz PL clock. In this project the clock only feeds the
# ai_core_clk_locked_reg status flop, so reducing it to 500MHz does not
# affect the custom film operator datapath.

set ai_core_pll [get_cells -hierarchical \
    U0_ps_ai_wrap_demo/U0_ps_ai_peripheral/ZGolo/u_AI_Mate_top/clkrst_wrapper_u0/AI_CORE_CLK/inst/plle2_adv_inst]

if {[llength $ai_core_pll] == 1} {
    set_property CLKOUT0_DIVIDE 2 $ai_core_pll
}
