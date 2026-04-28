set workspace_root [file normalize "C:/Users/xch14/Documents/New project"]
set direct_validation_project_path "C:/Users/xch14/Documents/New project/vivado_validation/film_sim/film_sim.xpr"
set validation_candidates {}
set project_path "C:/Vivado/project/film_sim/film_sim.xpr"

if {[file exists $direct_validation_project_path]} {
    set project_path $direct_validation_project_path
} else {
    set candidate_dirs [concat \
        [glob -nocomplain -types d [file join $workspace_root *]] \
        [glob -nocomplain -types d [file join $workspace_root ".*"]]]
    foreach candidate $candidate_dirs {
        if {[string match ".vivado_validation*" [file tail $candidate]]} {
            lappend validation_candidates $candidate
        }
    }
    set validation_candidates [lsort -decreasing $validation_candidates]
    foreach candidate $validation_candidates {
        set candidate_xpr [file join $candidate "film_sim" "film_sim.xpr"]
        if {[file exists $candidate_xpr]} {
            set project_path $candidate_xpr
            break
        }
    }
}

puts "DEBUG_VALIDATION_CANDIDATES=$validation_candidates"
puts "DEBUG_PROJECT_PATH=$project_path"
open_project $project_path
puts "DEBUG_CURRENT_PROJECT=[current_project]"
puts "DEBUG_PROJECT_DIR=[get_property DIRECTORY [current_project]]"
if {![catch {get_property IS_READONLY [current_project]} is_readonly]} {
    puts "DEBUG_IS_READONLY=$is_readonly"
}
set ai_core_pll [get_cells -hierarchical \
    U0_ps_ai_wrap_demo/U0_ps_ai_peripheral/ZGolo/u_AI_Mate_top/clkrst_wrapper_u0/AI_CORE_CLK/inst/plle2_adv_inst]
puts "DEBUG_AI_CORE_PLL_COUNT=[llength $ai_core_pll]"
report_property [current_project]
close_project
exit 0
