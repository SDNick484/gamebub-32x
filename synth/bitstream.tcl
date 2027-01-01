# Full build of the core in the framework's board top; called by build_bitstream.py, which writes
# sources.tcl into the current directory:
#   variant (genesis or s32x), part, top, defines, vhdl_files, verilog_files, mem_files, xdc_files, synth_only
# Reports, checkpoints, and core.bit go to the current directory.
source sources.tcl
set synth_dir [file dirname [file normalize [info script]]]
set_param general.maxThreads 4

create_project -in_memory -part $part
# The framework uses XPM memories, FIFOs, and clock crossings; this also applies their timing constraints.
set_property XPM_LIBRARIES {XPM_CDC XPM_FIFO XPM_MEMORY} [current_project]
foreach f $mem_files { file copy -force $f [file tail $f] }     ;# FX68K reads its microcode by relative name
foreach f $vhdl_files { read_vhdl -vhdl2008 $f }
foreach f $verilog_files { read_verilog -sv $f }
foreach f $xdc_files { read_xdc $f }

synth_design -top $top -part $part -flatten_hierarchy rebuilt -verilog_define $defines
write_checkpoint -force synth.dcp

set blackboxes [get_cells -hierarchical -quiet -filter {IS_BLACKBOX == 1}]
if {[llength $blackboxes]} { error "Unresolved black boxes: $blackboxes" }
set latches [all_latches]
if {[llength $latches]} { error "Latches: $latches" }
source [file join $synth_dir exception_checks.tcl]

proc resources {} {
    set b36 [llength [get_cells -hier -quiet -filter {REF_NAME =~ RAMB36*}]]
    set b18 [llength [get_cells -hier -quiet -filter {REF_NAME =~ RAMB18*}]]
    set total [expr {$b36 + $b18 / 2.0}]
    puts "RESULT block RAM: $b36 RAMB36 + $b18 RAMB18 = $total of 135 RAMB36"
    if {$total > 135} { error "Over the block RAM budget: $total" }
}
resources
report_utilization -file util_synth.rpt
report_utilization -hierarchical -hierarchical_depth 6 -file util_hier.rpt
report_ram_utilization -file ram.rpt
report_timing_summary -max_paths 10 -report_unconstrained -file timing_synth.rpt
if {$synth_only} { puts "RESULT synthesis only"; exit 0 }

opt_design
place_design
phys_opt_design
route_design
if {[get_property SLACK [get_timing_paths]] < 0} { phys_opt_design }
write_checkpoint -force routed.dcp

report_utilization -file util.rpt
report_utilization -hierarchical -hierarchical_depth 6 -file util_hier.rpt
report_timing_summary -max_paths 20 -report_unconstrained -check_timing_verbose -file timing.rpt
report_clock_interaction -file clock_interaction.rpt
report_exceptions -file exceptions.rpt
report_cdc -file cdc.rpt
report_methodology -file methodology.rpt
report_drc -file drc.rpt
report_io -file io.rpt
report_timing -to [get_ports sdram_*] -delay_type max -max_paths 40 -file sdram_out_setup.rpt
report_timing -to [get_ports sdram_*] -delay_type min -max_paths 40 -file sdram_out_hold.rpt
report_timing -from [get_ports sdram_dq*] -delay_type max -max_paths 16 -file sdram_in_setup.rpt
report_timing -from [get_ports sdram_dq*] -delay_type min -max_paths 16 -file sdram_in_hold.rpt

# Worst slack per capture clock, and on the SDRAM pins
proc slack {args} {
    set p [get_timing_paths -quiet {*}$args]
    if {![llength $p]} { return "none" }
    return [get_property SLACK [lindex $p 0]]
}
# The same for paths that must exist: no path means that a constraint is missing
proc pin_slack {args} {
    set s [slack {*}$args]
    if {$s eq "none"} { error "No timed path for: $args" }
    return $s
}
foreach c [get_clocks] {
    puts "RESULT clock $c: period [get_property PERIOD $c], setup [slack -to $c -delay_type max], hold [slack -to $c -delay_type min]"
}
foreach p [get_ports {sdram_ras_n sdram_cas_n sdram_we_n sdram_ldqm sdram_udqm sdram_bs[*] sdram_a[*] sdram_dq[*]}] { pin_slack -to $p }
foreach p [get_ports {sdram_dq[*]}] { pin_slack -from $p }
puts "RESULT SDRAM pins out: setup [pin_slack -to [get_ports sdram_*] -delay_type max], hold [pin_slack -to [get_ports sdram_*] -delay_type min]"
set oe [cells "*/s32x_system/sdram/sdram_dq_oe_reg*"]
puts "RESULT SDRAM data direction (the one output that is a fabric register): setup [pin_slack -from $oe -to [get_ports sdram_dq*] -delay_type max], hold [pin_slack -from $oe -to [get_ports sdram_dq*] -delay_type min]"
puts "RESULT SDRAM pins in: setup [pin_slack -from [get_ports sdram_dq*] -delay_type max], hold [pin_slack -from [get_ports sdram_dq*] -delay_type min]"

# The same for the SRAM: every pin against clk_ram (reads) and against WE at its pin (writes)
if {$variant eq "s32x"} {
    set ram [get_clocks -of_objects [get_pins -hier -filter {NAME =~ */clocks/mmcm/CLKOUT1}]]
    foreach p [get_ports {sram_a[*] sram_oe_n sram_ub_n sram_lb_n}] { pin_slack -to $p -group $ram }
    foreach p [get_ports {sram_a[*] sram_ub_n sram_lb_n sram_io[*]}] { pin_slack -to $p -group [get_clocks sram_we] }
    foreach p [get_ports {sram_io[*]}] { pin_slack -from $p }
    foreach {what ports group} [list \
            "pins out for reads"  {sram_a[*] sram_oe_n sram_ub_n sram_lb_n} $ram \
            "pins out for writes" {sram_a[*] sram_ub_n sram_lb_n sram_io[*]} [get_clocks sram_we]] {
        puts "RESULT SRAM $what: setup [pin_slack -to [get_ports $ports] -group $group -delay_type max], hold [pin_slack -to [get_ports $ports] -group $group -delay_type min]"
    }
    puts "RESULT SRAM pins in: setup [pin_slack -from [get_ports sram_io[*]] -delay_type max], hold [pin_slack -from [get_ports sram_io[*]] -delay_type min]"
    report_timing -to [get_ports sram_*] -delay_type max -max_paths 80 -file sram_out_setup.rpt
    report_timing -to [get_ports sram_*] -delay_type min -max_paths 80 -file sram_out_hold.rpt
    report_timing -from [get_ports sram_io*] -delay_type max -max_paths 16 -file sram_in_setup.rpt
    report_timing -from [get_ports sram_io*] -delay_type min -max_paths 16 -file sram_in_hold.rpt
}

# The pin registers of both memories must be in the I/O cells, or the pin timing changes with every build.
# (Each data direction is one fabric register; its paths are timed like the others.)
proc pin_registers {what path regs} {
    set loose {}
    foreach {r count} $regs {
        need "$what pin register $r" [cells "$path/${r}_reg*"] $count
        foreach c [cells "$path/${r}_reg*"] {
            if {![string match "*LOGIC*" [get_property LOC $c]]} { lappend loose "$c ([get_property LOC $c])" }
        }
    }
    if {[llength $loose]} { error "$what pin registers outside the I/O cells: $loose" }
    puts "RESULT $what pin registers: all in I/O cells"
}
pin_registers SDRAM "*/s32x_system/sdram" {SDRAM_A 13 SDRAM_DQML 1 SDRAM_DQMH 1 SDRAM_BA 2 SDRAM_nWE 1 SDRAM_nRAS 1 SDRAM_nCAS 1 sdram_dq_d 16 dq_i 16}
if {$variant eq "s32x"} { pin_registers SRAM "*/fb_sram" {o_addr 18 o_data 16 o_mask 2 o_oe_n 1 i_data 16} }

set wns [slack -delay_type max]
set whs [slack -delay_type min]
puts "RESULT worst setup $wns, worst hold $whs"
if {$wns < 0 || $whs < 0} { error "Timing not met: setup $wns, hold $whs" }
# Also covers what the slacks above don't: pulse widths
if {![string match "*All user specified timing constraints are met.*" [report_timing_summary -no_header -return_string]]} { error "Timing not met: see timing.rpt" }
write_bitstream -force core.bit
