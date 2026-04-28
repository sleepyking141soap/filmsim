# Optional Vivado integration helper.
#
# Usage in Vivado Tcl Console:
#   source {C:/Users/xch14/Documents/New project/scripts/vivado_integrate_filmsim.tcl}
#
# This script removes the vendor adder_top.v from the opened project sources
# and adds the FilmSim CustomOp wrapper files. It does not delete any file
# from disk.

set project_path {C:/Vivado/project/film_sim/film_sim.xpr}
set vendor_adder_top {C:/Vivado/fpai_demo_src_vivado/rtl/adder_op/adder_top.v}
set filmsim_core {C:/Users/xch14/Documents/New project/rtl/film_sim_core.v}
set filmsim_customop {C:/Users/xch14/Documents/New project/rtl/film_sim_customop_top.v}

if {[string equal [current_project -quiet] ""]} {
    open_project $project_path
}

if {[llength [get_files -quiet $vendor_adder_top]] != 0} {
    remove_files [get_files $vendor_adder_top]
}

if {[llength [get_files -quiet $filmsim_core]] == 0} {
    add_files -fileset sources_1 $filmsim_core
}

if {[llength [get_files -quiet $filmsim_customop]] == 0} {
    add_files -fileset sources_1 $filmsim_customop
}

update_compile_order -fileset sources_1
set_property top ai7030_edif_top [current_fileset]

puts "FilmSim CustomOp files are integrated. Run synthesis next."
