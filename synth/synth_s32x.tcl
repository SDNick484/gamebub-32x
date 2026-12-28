# Out-of-context Vivado synthesis of the 32X core (s32x_system) for the Game Bub rev4 part, for
# fit and timing estimates before the board integration. Modeled on Florin's gamebub-saturn
# synth_saturn.tcl. Run from the repo root in the container:
#   tools/container/run.sh vivado -mode batch -source synth/synth_s32x.tcl
# With place and route (timing_routed.rpt, util_hier_routed.rpt):
#   tools/container/run.sh env S32X_IMPL=1 vivado -mode batch -source synth/synth_s32x.tcl
# Outputs in build/synth: util.rpt, util_hier.rpt, ram.rpt, timing.rpt, synth.dcp.
set synth_dir [file dirname [file normalize [info script]]]
set repo_dir  [file normalize [file join $synth_dir ..]]
set out_dir   [file join $repo_dir build synth]
set part xc7a100tcsg324-1
file mkdir $out_dir
set_param general.maxThreads 4

# Apply the patch series to a clean upstream checkout.
exec [file join $repo_dir tools prepare_upstream.sh] >@ stdout 2>@ stderr

# FX68K reads its microcode ROMs by relative name: resolve them in the run directory.
foreach name {microrom.mem nanorom.mem} {
    file copy -force [file join $repo_dir rtl S32X_MiSTer rtl FX68K $name] [file join $out_dir $name]
}
cd $out_dir

set fp [open [file join $synth_dir files.f] r]
set manifest [read $fp]
close $fp
foreach line [split $manifest "\n"] {
    set line [string trim $line]
    if {$line eq "" || [string match "#*" $line]} {continue}
    set path [file normalize [file join $synth_dir $line]]
    if {![file exists $path]} {error "Missing source: $path"}
    switch -- [file extension $path] {
        .vhd {read_vhdl -vhdl2008 $path}
        .sv - .v {read_verilog -sv $path}
        default {error "Unexpected HDL extension: $path"}
    }
}
read_xdc -mode out_of_context [file join $synth_dir s32x_ooc.xdc]

synth_design -top s32x_system -part $part -mode out_of_context -flatten_hierarchy rebuilt \
    -verilog_define {SYNTHESIS=1}

# A report with unresolved cells must never be read as fit data.
set blackboxes [get_cells -hierarchical -quiet -filter {IS_BLACKBOX == 1}]
if {[llength $blackboxes]} {error "Unresolved black boxes: $blackboxes"}

report_utilization -file util.rpt
report_utilization -hierarchical -hierarchical_depth 4 -file util_hier.rpt
report_ram_utilization -file ram.rpt
report_timing_summary -max_paths 20 -report_unconstrained -file timing.rpt
report_clock_interaction -file clock_interaction.rpt
report_methodology -file methodology.rpt
write_checkpoint -force synth.dcp

# Optional: place and route the OOC netlist for post-route timing (S32X_IMPL=1).
if {[info exists ::env(S32X_IMPL)] && $::env(S32X_IMPL)} {
    opt_design
    place_design
    phys_opt_design
    route_design
    report_timing_summary -max_paths 20 -file timing_routed.rpt
    report_utilization -hierarchical -hierarchical_depth 4 -file util_hier_routed.rpt
    write_checkpoint -force routed.dcp
}
