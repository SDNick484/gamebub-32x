// Framework buttons (one InputExtendedV0 slot) to the console's pad format, registered.
//   layout 0:  A B C = Y B A    X Y Z = L X R    (the Genesis pad's lower row on the face buttons)
//   layout 1:  A B C = B A R    X Y Z = Y X L
// Start = Start, Mode = Select. An empty slot has no buttons held.
module gb_input (
	input             clk,
	input             layout,
	input             active,
	input             a, b, x, y, up, down, left, right, l1, r1, start, select,
	output reg [11:0] joy       // [0] right [1] left [2] down [3] up [4] A [5] B [6] C [7] start
	                            // [8] mode [9] X [10] Y [11] Z
);

wire [2:0] cba = layout ? {r1, a, b} : {a, b, y};
wire [2:0] zyx = layout ? {l1, x, y} : {r1, x, l1};

always @(posedge clk) joy <= active ? {zyx, select, start, cba, up, down, left, right} : 12'd0;

endmodule
