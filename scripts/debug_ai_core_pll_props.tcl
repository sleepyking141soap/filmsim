open_checkpoint {C:/Users/xch14/Documents/New project/vivado_validation/film_sim/film_sim.runs/impl_1/ai7030_edif_top_postroute_physopt.dcp}

set ai_core_matches [get_cells -hierarchical -filter {NAME =~ *AI_CORE_CLK* || NAME =~ *ai_core* || NAME =~ *plle2_adv_inst*}]
puts "DEBUG_AI_CORE_MATCHES_COUNT=[llength $ai_core_matches]"
foreach match [lrange $ai_core_matches 0 50] {
    puts "DEBUG_MATCH=$match"
}

set ai_core_pll [get_cells -hierarchical -filter {REF_NAME == PLLE2_ADV && NAME =~ *AI_CORE_CLK*}]
puts "DEBUG_AI_CORE_PLL_COUNT=[llength $ai_core_pll]"

if {[llength $ai_core_pll] == 1} {
    puts "DEBUG_AI_CORE_PLL_CELL=$ai_core_pll"
    foreach prop {REF_NAME PRIMITIVE_GROUP CLKOUT0_DIVIDE DIVCLK_DIVIDE CLKFBOUT_MULT CONFIG.CLKOUT0_DIVIDE CONFIG.DIVCLK_DIVIDE CONFIG.CLKFBOUT_MULT} {
        if {![catch {set val [get_property $prop $ai_core_pll]}]} {
            puts "DEBUG_PROP_$prop=$val"
        } else {
            puts "DEBUG_PROP_$prop=<unsupported>"
        }
    }

    set ai_clk_pin [get_pins ${ai_core_pll}/CLKOUT0]
    set ai_clks [get_clocks -quiet -of_objects $ai_clk_pin]
    puts "DEBUG_AI_CORE_CLOCKS=$ai_clks"
    foreach clk $ai_clks {
        puts "DEBUG_CLK_NAME=$clk"
        foreach prop {PERIOD WAVEFORM SOURCE_PINS} {
            if {![catch {set val [get_property $prop $clk]}]} {
                puts "DEBUG_CLK_${prop}=$val"
            } else {
                puts "DEBUG_CLK_${prop}=<unsupported>"
            }
        }
    }
}

close_design
exit 0
