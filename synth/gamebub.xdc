# Timing constraints of the core in the Game Bub's board top (top_handheld), both variants. The board's
# own constraints (pins, clk_50mhz, HDMI) come from the framework. bitstream.tcl fails when one of the
# cell or port patterns here matches nothing (exception_checks.tcl lists them).

# clk_sys -> mid-edge sampling registers in sdram.sv: clk_ram loads them only on the edge in mid clk_sys
# cycle, so the clk_ram edge aligned with the launch never captures. Setup stays at the default half
# clk_sys cycle; hold moves back one clk_ram cycle. (As in s32x_ooc.xdc.)
set_multicycle_path -hold 1 -end \
    -from [get_clocks -of_objects [get_pins -hier -filter {NAME =~ */clocks/mmcm/CLKOUT0}]] \
    -to [get_cells -hier -filter {NAME =~ */s32x_system/sdram/a_q_reg* || NAME =~ */s32x_system/sdram/d_q_reg* || NAME =~ */s32x_system/sdram/w_q_reg* || NAME =~ */s32x_system/sdram/rd_q_reg* || NAME =~ */s32x_system/sdram/wr_q_reg*}]

########################################
# SDRAM pins: W9825G6KH-6 (chip 0) at CL3
########################################
# The chip's clock: the third MMCM output, forwarded by an ODDR next to the pin.
create_generated_clock -name sdram_ck -divide_by 1 \
    -source [get_pins -hier -filter {NAME =~ */s32x_system/sdram/sdramclk_ddr/*/C}] [get_ports sdram_clk]

# Data sheet (rev. A04, section 9.5), -6 grade: inputs need 1.5 ns setup and 0.8 ns hold; read data at CL3 is valid from tAC =
# 5.0 ns to tOH = 3.0 ns after the clock edge. The rev 4 traces have not been measured: the allowances are
# the Saturn port's (gamebub-saturn, saturn.xdc), 0.2 ns of skew on the way out, and 0.2 to 0.8 ns for the
# round trip of clock and data.
set_output_delay -clock sdram_ck -max  1.7 [get_ports {sdram_ras_n sdram_cas_n sdram_we_n sdram_ldqm sdram_udqm sdram_bs[*] sdram_a[*] sdram_dq[*]}]
set_output_delay -clock sdram_ck -min -1.0 [get_ports {sdram_ras_n sdram_cas_n sdram_we_n sdram_ldqm sdram_udqm sdram_bs[*] sdram_a[*] sdram_dq[*]}]
set_input_delay  -clock sdram_ck -max  5.8 [get_ports {sdram_dq[*]}]
set_input_delay  -clock sdram_ck -min  3.2 [get_ports {sdram_dq[*]}]

# dq_i takes the word on the second clk_ram edge after the chip clock's edge that sent it (STATE_READY in
# sdram.sv, 4 clocks after the READ left). Line reads return a new word every clock, so the hold check stays
# on the edge in between.
set_multicycle_path -setup 2 -from [get_ports {sdram_dq[*]}] -to [get_cells -hier -filter {NAME =~ */s32x_system/sdram/dq_i_reg*}]
