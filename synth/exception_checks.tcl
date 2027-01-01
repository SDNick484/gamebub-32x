# Sourced by bitstream.tcl after synthesis: every pattern in gamebub.xdc (and gamebub_32x.xdc) must match.
# Vivado only warns when a constraint finds nothing, and the path is then timed wrongly or not at all.
proc need {what objects count} {
    set n [llength $objects]
    if {$count > 0 ? $n != $count : $n == 0} {
        error "Constraint check: $what matches $n objects, expected [expr {$count > 0 ? $count : {at least 1}}]"
    }
    puts "Constraint check: $what: $n"
}
proc cells {pattern} {
    return [get_cells -hier -quiet -filter "IS_SEQUENTIAL && NAME =~ $pattern"]
}
# Registers that synthesis may have trimmed (constant or unused address bits) only need to exist.
foreach r {a_q d_q w_q rd_q wr_q} { need "sdram/$r" [cells "*/s32x_system/sdram/${r}_reg*"] 0 }
need "sdram/dq_i" [cells "*/s32x_system/sdram/dq_i_reg*"] 16
need "MMCM clocks" [get_clocks -quiet -of_objects [get_pins -hier -quiet -filter {NAME =~ */clocks/mmcm/CLKOUT?}]] 5
need "clock sdram_ck" [get_clocks -quiet sdram_ck] 1
need "SDRAM output ports" [get_ports -quiet {sdram_ras_n sdram_cas_n sdram_we_n sdram_ldqm sdram_udqm sdram_bs[*] sdram_a[*] sdram_dq[*]}] 36
if {$variant eq "s32x"} {
    need "S32X/s32x_if" [cells "*/S32X/s32x_if/*"] 0
    foreach r {ch_ fs_r wr_pend rd_pend} { need "fb_sram/$r" [cells "*/fb_sram/${r}*"] 0 }
    need "sdram/dout0_line" [cells "*/s32x_system/sdram/dout0_line_reg*"] 128
    need "s32x_sdram_front/lb_data" [cells "*/s32x_sdram_front/lb_data_reg*"] 0
    need "fb_sram/i_data" [cells "*/fb_sram/i_data_reg*"] 16
    need "clock sram_we" [get_clocks -quiet sram_we] 1
    need "SRAM output ports" [get_ports -quiet {sram_a[*] sram_io[*] sram_oe_n sram_ub_n sram_lb_n}] 37
}
