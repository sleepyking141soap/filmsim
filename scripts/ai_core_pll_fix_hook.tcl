# Force the vendor AI core PLL onto a timing-clean frequency before opt_design.
# The original demo netlist instantiates this PLL at 1 GHz, which violates
# pulse-width/min-period timing on xc7z030ffg676-2. We override only the
# targeted PLLE2_ADV instance and leave the rest of the design untouched.

set ai_core_pll [get_cells -hierarchical -filter {REF_NAME == PLLE2_ADV && NAME =~ *AI_CORE_CLK*}]

if {[llength $ai_core_pll] != 1} {
  puts "WARNING: ai_core_pll_fix_hook: expected 1 AI core PLL, found [llength $ai_core_pll]. No override applied."
  return
}

set current_divide [get_property CLKOUT0_DIVIDE $ai_core_pll]
if {$current_divide != 2} {
  puts "INFO: ai_core_pll_fix_hook: override CLKOUT0_DIVIDE from $current_divide to 2 on $ai_core_pll"
  set_property CLKOUT0_DIVIDE 2 $ai_core_pll
} else {
  puts "INFO: ai_core_pll_fix_hook: CLKOUT0_DIVIDE already 2 on $ai_core_pll"
}

update_timing
puts "INFO: ai_core_pll_fix_hook: AI core clock period is now [get_property PERIOD [get_clocks clk_out1_AI_CORE_CLK_ST]] ns"
