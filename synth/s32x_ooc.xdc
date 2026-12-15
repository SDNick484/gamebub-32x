# Out-of-context timing for s32x_system (synth_s32x.tcl). Ported from the Pocket's
# core_constraints.sdc. clk_sys and clk_ram come from one MMCM, rising edges aligned, so they are
# timed as related clocks.
create_clock -name clk_sys -period 18.624 [get_ports clk_sys]
create_clock -name clk_ram -period  9.312 [get_ports clk_ram]

# sdram -> 32X interface: the 32X samples SDRAM results two clk_ram cycles after launch.
set_multicycle_path -setup 2 -start -from [get_cells -hier -filter {NAME =~ sdram/*}] -to [get_cells -hier -filter {NAME =~ S32X/s32x_if/*}]
set_multicycle_path -hold  1 -start -from [get_cells -hier -filter {NAME =~ sdram/*}] -to [get_cells -hier -filter {NAME =~ S32X/s32x_if/*}]

# clk_sys -> mid-edge sampling registers: clk_ram loads them only on the edge in mid clk_sys
# cycle (sys_tog), so the clk_ram edge aligned with the launch never captures. Setup stays at
# the default half clk_sys cycle; hold moves back one clk_ram cycle.
set fb_sram_req [get_cells -hier -filter {NAME =~ fb_sram/ch_* || NAME =~ fb_sram/fs_r* || NAME =~ fb_sram/wr_pend* || NAME =~ fb_sram/rd_pend*}]
set_multicycle_path -hold 1 -end -from [get_clocks clk_sys] -to $fb_sram_req
set sdram_req [get_cells -hier -filter {NAME =~ sdram/a_q* || NAME =~ sdram/d_q* || NAME =~ sdram/w_q* || NAME =~ sdram/rd_q* || NAME =~ sdram/wr_q*}]
set_multicycle_path -hold 1 -end -from [get_clocks clk_sys] -to $sdram_req

# The line buffer copies a completed line read only after the request handshake, never on the
# edge the line is written.
set_false_path -hold -from [get_cells -hier -filter {NAME =~ sdram/dout0_line_reg*}] -to [get_cells -hier -filter {NAME =~ s32x_sdram_front/lb_data_reg*}]

# Pins: the board top (M2) constrains the SDRAM and SRAM interfaces against the parts' data sheets;
# out of context only the internal paths are meaningful.
set_false_path -to   [get_ports -filter {DIRECTION == OUT || DIRECTION == INOUT}]
set_false_path -from [get_ports -filter {(DIRECTION == IN || DIRECTION == INOUT) && NAME !~ clk_*}]
