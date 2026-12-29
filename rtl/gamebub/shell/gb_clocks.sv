// All clocks of the core, from one MMCM: 50 MHz x 23.625 = 1181.25 MHz VCO.
module gb_clocks #(
	parameter real SDRAM_PHASE = 212.727      // degrees of clk_ram, in steps of 360/88 = 4.09
) (
	input  clk_50m,
	output clk_sys,        // 53.6932 MHz (NTSC MCLK, 0.1 ppm off)
	output clk_ram,        // 107.3864 MHz, rising edges aligned with clk_sys
	output clk_sdram,      // clk_ram's frequency, for the SDRAM's clock pin only
	output clk_display,    // 29.53 MHz
	output clk_spi,        // 168.75 MHz (the framework needs more than 160)
	output locked
);

wire fb, sys, ram, sdr;

MMCME2_BASE #(
	.BANDWIDTH("OPTIMIZED"),
	.CLKIN1_PERIOD(20.0),
	.DIVCLK_DIVIDE(1),
	.CLKFBOUT_MULT_F(23.625),
	.CLKOUT0_DIVIDE_F(22.0),
	.CLKOUT1_DIVIDE(11),
	.CLKOUT2_DIVIDE(11),
	.CLKOUT2_PHASE(SDRAM_PHASE),
	.CLKOUT3_DIVIDE(40),
	.CLKOUT4_DIVIDE(7)
) mmcm (
	.CLKIN1(clk_50m), .CLKFBIN(fb), .CLKFBOUT(fb), .CLKFBOUTB(),
	.CLKOUT0(sys), .CLKOUT0B(), .CLKOUT1(ram), .CLKOUT1B(), .CLKOUT2(sdr), .CLKOUT2B(),
	.CLKOUT3(clk_display), .CLKOUT3B(), .CLKOUT4(clk_spi), .CLKOUT5(), .CLKOUT6(),
	.LOCKED(locked), .PWRDWN(1'b0), .RST(1'b0)
);

// The same kind of buffer on all three, so that they stay aligned at the registers
BUFG bufg_sys (.I(sys), .O(clk_sys));
BUFG bufg_ram (.I(ram), .O(clk_ram));
BUFG bufg_sdram (.I(sdr), .O(clk_sdram));

endmodule
