open_checkpoint {C:/Users/xch14/Documents/New project/vivado_validation/film_sim/film_sim.runs/impl_1/ai7030_edif_top_postroute_physopt.dcp}

set ai_core_pll [get_cells -hierarchical -filter {REF_NAME == PLLE2_ADV && NAME =~ *AI_CORE_CLK*}]
puts "BEFORE_DIVIDE=[get_property CLKOUT0_DIVIDE $ai_core_pll]"
puts "BEFORE_PERIOD=[get_property PERIOD [get_clocks -of_objects [get_pins ${ai_core_pll}/CLKOUT0]]]"

set_property CLKOUT0_DIVIDE 2 $ai_core_pll
update_timing

puts "AFTER_DIVIDE=[get_property CLKOUT0_DIVIDE $ai_core_pll]"
puts "AFTER_PERIOD=[get_property PERIOD [get_clocks -of_objects [get_pins ${ai_core_pll}/CLKOUT0]]]"

close_design
exit 0
