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
