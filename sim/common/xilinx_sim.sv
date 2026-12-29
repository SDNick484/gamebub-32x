// Simulation-only behavioral models of the Xilinx primitives that our RTL instantiates directly,
// so the testbenches run on Questa (Intel Starter, no unisim library) and Verilator.
// Vivado uses its own primitives; never add this file to a synthesis file list.

`timescale 1ns/1ps

// ODDR, SAME_EDGE only: D1 and D2 are both sampled on the rising edge; Q shows D1 from that edge
// and D2 from the following falling edge.
module ODDR #(
	parameter DDR_CLK_EDGE = "OPPOSITE_EDGE",
	parameter INIT = 1'b0,
	parameter SRTYPE = "SYNC"
) (
	output reg Q,
	input      C,
	input      CE,
	input      D1,
	input      D2,
	input      R,
	input      S
);
	reg d2_r;
	initial begin
		Q = INIT;
		d2_r = INIT;
		if (DDR_CLK_EDGE != "SAME_EDGE") $error("xilinx_sim ODDR: only SAME_EDGE is modeled");
	end
	always @(posedge C) begin
		if (R)       begin Q <= 1'b0; d2_r <= 1'b0; end
		else if (S)  begin Q <= 1'b1; d2_r <= 1'b1; end
		else if (CE) begin Q <= D1;   d2_r <= D2;   end
	end
	always @(negedge C) if (!R && !S && CE) Q <= d2_r;
endmodule

module BUFG (input I, output O);
	assign O = I;
endmodule

// MMCME2_BASE, enough for one fixed 50 MHz input. CLKOUT0 and CLKOUT1 (phase 0) and CLKOUT2 (its own
// phase, CLKOUT1's frequency) are driven from one loop in steps of half a CLKOUT1 period, so that
// aligned edges are in the same time step; CLKOUT0's divider must be a multiple of CLKOUT1's.
// CLKOUT3 and CLKOUT4 are not modeled (they stay low). The input clock only starts it; LOCKED rises
// after about 1 us.
module MMCME2_BASE #(
	parameter BANDWIDTH = "OPTIMIZED",
	parameter real CLKIN1_PERIOD = 20.0, CLKFBOUT_MULT_F = 5.0, CLKOUT0_DIVIDE_F = 1.0,
	parameter int DIVCLK_DIVIDE = 1, CLKOUT1_DIVIDE = 1, CLKOUT2_DIVIDE = 1, CLKOUT3_DIVIDE = 1,
	parameter int CLKOUT4_DIVIDE = 1,
	parameter real CLKOUT2_PHASE = 0.0
) (
	input  CLKIN1, CLKFBIN, PWRDWN, RST,
	output CLKFBOUT, CLKFBOUTB, CLKOUT0B, CLKOUT1B, CLKOUT2B, CLKOUT3B, CLKOUT5, CLKOUT6,
	output reg CLKOUT0, CLKOUT1, CLKOUT2, CLKOUT3, CLKOUT4, LOCKED
);
	localparam real T_VCO = CLKIN1_PERIOD * DIVCLK_DIVIDE / CLKFBOUT_MULT_F;
	localparam int RATIO = int'(CLKOUT0_DIVIDE_F) / CLKOUT1_DIVIDE;
	int n = 0;                            // half CLKOUT1 periods
	assign CLKFBOUT = CLKIN1;
	initial begin
		if (RATIO * CLKOUT1_DIVIDE != int'(CLKOUT0_DIVIDE_F) || CLKOUT2_DIVIDE != CLKOUT1_DIVIDE)
			$error("xilinx_sim MMCME2_BASE: these dividers are not modeled");
		{CLKOUT0, CLKOUT1, CLKOUT2, CLKOUT3, CLKOUT4, LOCKED} = '0;
		@(posedge CLKIN1);
		forever begin
			CLKOUT0 <= (n % (2 * RATIO)) < RATIO;
			CLKOUT1 <= !n[0];
			CLKOUT2 <= #(T_VCO * CLKOUT1_DIVIDE * CLKOUT2_PHASE / 360.0) !n[0];
			if (n == 220) LOCKED <= 1;
			#(T_VCO * CLKOUT1_DIVIDE / 2) n++;
		end
	end
endmodule
