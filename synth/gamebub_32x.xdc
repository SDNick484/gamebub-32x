# The exceptions of s32x_ooc.xdc that need the 32X, for the full variant (with gamebub.xdc).

# sdram -> 32X interface: the 32X samples SDRAM results two clk_ram cycles after launch.
set_multicycle_path -setup 2 -start -from [get_cells -hier -filter {NAME =~ */s32x_system/sdram/*}] -to [get_cells -hier -filter {NAME =~ */S32X/s32x_if/*}]
set_multicycle_path -hold  1 -start -from [get_cells -hier -filter {NAME =~ */s32x_system/sdram/*}] -to [get_cells -hier -filter {NAME =~ */S32X/s32x_if/*}]

# clk_sys -> fb_sram's mid-edge sampling registers, as sdram.sv's in gamebub.xdc
set_multicycle_path -hold 1 -end \
    -from [get_clocks -of_objects [get_pins -hier -filter {NAME =~ */clocks/mmcm/CLKOUT0}]] \
    -to [get_cells -hier -filter {NAME =~ */fb_sram/ch_* || NAME =~ */fb_sram/fs_r* || NAME =~ */fb_sram/wr_pend* || NAME =~ */fb_sram/rd_pend*}]

# The line buffer copies a completed line read only after the request handshake, never on the edge the
# line is written.
set_false_path -hold -from [get_cells -hier -filter {NAME =~ */s32x_system/sdram/dout0_line_reg*}] -to [get_cells -hier -filter {NAME =~ */s32x_sdram_front/lb_data_reg*}]

########################################
# SRAM pins: IS61WV25616, 10 ns grade (fb_sram.sv)
########################################
# The chip has no clock, so each path is split in two at the pins, with times counted from the clk_ram edge at
# the MMCM: an address or output enable has arrived by 8.5 ns, and not before 2.0 ns.
#   read:  address 8.5 + access time 10 + 0.5 for the traces (not measured) = 19.0 ns. i_data takes the word on
#          the second edge after the one that sent the address, and the old word stays for 2.5 ns (tOHA) after
#          the next address, which leaves no earlier than that same edge. Before an idle cycle the output enable
#          goes high on that edge instead, and the data sheet gives no minimum for the release: 2.0 ns rather
#          than the 4.5 here. The pins' delays at any one corner still leave about 1 ns (estimated from the
#          reports, not checked by a constraint).
#   write: WE is a clock at its pin. It falls and rises in mid-cycle, from the falling clk_ram edge.
set ram_pin [get_pins -hier -filter {NAME =~ */clocks/mmcm/CLKOUT1}]
set_output_delay -clock [get_clocks -of_objects $ram_pin] -max 0.812 [get_ports {sram_a[*] sram_oe_n sram_ub_n sram_lb_n}]
set_output_delay -clock [get_clocks -of_objects $ram_pin] -min -2.0  [get_ports {sram_a[*] sram_oe_n sram_ub_n sram_lb_n}]
set_input_delay  -clock [get_clocks -of_objects $ram_pin] -max 19.0  [get_ports {sram_io[*]}]
set_input_delay  -clock [get_clocks -of_objects $ram_pin] -min 4.5   [get_ports {sram_io[*]}]
set_multicycle_path -setup 2 -from [get_ports {sram_io[*]}] -to [get_cells -hier -filter {NAME =~ */fb_sram/i_data_reg*}]
set_multicycle_path -hold  1 -from [get_ports {sram_io[*]}] -to [get_cells -hier -filter {NAME =~ */fb_sram/i_data_reg*}]

# Address and byte lanes: set up before WE falls, half a cycle after they are sent, and held until half a cycle
# after it has risen (tSA = tHA = 0, 0.2 ns of skew). Data: 6 ns (tSD) before WE rises, which is a cycle later
# than the edge checked here, hence 6.2 - 9.312.
create_generated_clock -name sram_we -divide_by 1 -invert \
    -source [get_pins -hier -filter {NAME =~ */fb_sram/we_oddr/C}] [get_ports sram_we_n]
set_output_delay -clock sram_we -add_delay -max  0.2   [get_ports {sram_a[*] sram_ub_n sram_lb_n}]
set_output_delay -clock sram_we -add_delay -min -0.2   [get_ports {sram_a[*] sram_ub_n sram_lb_n}]
set_output_delay -clock sram_we            -max -3.112 [get_ports {sram_io[*]}]
set_output_delay -clock sram_we            -min -0.2   [get_ports {sram_io[*]}]
