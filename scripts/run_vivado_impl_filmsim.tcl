set default_project_path "C:/Vivado/project/film_sim/film_sim.xpr"
set workspace_root [file normalize "C:/Users/xch14/Documents/New project"]
set validation_project_path ""
set direct_validation_project_path "C:/Users/xch14/Documents/New project/vivado_validation/film_sim/film_sim.xpr"
set validation_candidates {}

proc normalize_project_path_tag {project_path} {
    if {![file exists $project_path]} {
        return
    }

    set fh [open $project_path r]
    set data [read $fh]
    close $fh

    set normalized_project_path [string map {\\ /} [file normalize $project_path]]
    set updated_data [regsub {Path="[^"]+"} $data "Path=\"$normalized_project_path\""]

    if {$updated_data ne $data} {
        set fh [open $project_path w]
        puts -nonewline $fh $updated_data
        close $fh
    }
}

if {[file exists $direct_validation_project_path]} {
    set validation_project_path $direct_validation_project_path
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
            set validation_project_path $candidate_xpr
            break
        }
    }
}

if {$validation_project_path ne ""} {
    set project_path $validation_project_path
    normalize_project_path_tag $project_path
} else {
    set project_path $default_project_path
}

set project_dir [file dirname $project_path]
set project_name [file rootname [file tail $project_path]]
set timing_report [file join $project_dir "${project_name}.runs" "impl_1" "filmsim_timing_summary_after_pipeline.rpt"]
set ai_core_clk_fix_xdc [file normalize "C:/Users/xch14/Documents/New project/constraints/ai_core_clk_fix.xdc"]

open_project $project_path
update_compile_order -fileset sources_1

if {[file exists $ai_core_clk_fix_xdc]} {
    if {[llength [get_files -quiet $ai_core_clk_fix_xdc]] == 0} {
        add_files -fileset constrs_1 $ai_core_clk_fix_xdc
    }
    set_property PROCESSING_ORDER LATE [get_files $ai_core_clk_fix_xdc]
}

if {[catch {set_property strategy Performance_ExplorePostRoutePhysOpt [get_runs impl_1]} strategy_err]} {
    puts "WARN: Could not set impl strategy: $strategy_err"
}
if {[catch {set_property STEPS.PHYS_OPT_DESIGN.IS_ENABLED true [get_runs impl_1]} phys_en_err]} {
    puts "WARN: Could not enable phys_opt_design: $phys_en_err"
}
if {[catch {set_property STEPS.PHYS_OPT_DESIGN.ARGS.DIRECTIVE AggressiveExplore [get_runs impl_1]} phys_dir_err]} {
    puts "WARN: Could not set phys_opt_design directive: $phys_dir_err"
}
if {[catch {set_property STEPS.ROUTE_DESIGN.ARGS.DIRECTIVE Explore [get_runs impl_1]} route_dir_err]} {
    puts "WARN: Could not set route_design directive: $route_dir_err"
}

reset_run synth_1
launch_runs impl_1 -to_step write_bitstream -jobs 8
wait_on_run impl_1

open_run impl_1
report_timing_summary \
    -delay_type max \
    -report_unconstrained \
    -check_timing_verbose \
    -max_paths 10 \
    -file $timing_report

set worst_path [get_timing_paths -setup -max_paths 1]
if {[llength $worst_path] == 0} {
    puts "FILMSIM_TIMING_WNS=NO_PATH"
    close_project
    exit 1
}

set wns [get_property SLACK [lindex $worst_path 0]]
puts "FILMSIM_TIMING_WNS=$wns"
puts "FILMSIM_TIMING_REPORT=$timing_report"

close_project
if {$wns < 0} {
    exit 2
}
exit 0
