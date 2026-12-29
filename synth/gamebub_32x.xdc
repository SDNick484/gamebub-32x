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
