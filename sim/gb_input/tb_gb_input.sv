// gb_input.sv: each button alone, in both layouts, on two pads, against a table written out by hand;
// and nothing stays held when a pad goes away or the framework releases the buttons.
`timescale 1ns/1ps
module tb_gb_input;
reg clk = 0; always #5 clk = ~clk;
localparam int R = 0, L = 1, D = 2, U = 3, A = 4, B = 5, C = 6, START = 7, MODE = 8, X = 9, Y = 10, Z = 11;
// btn bit: 0 a, 1 b, 2 x, 3 y, 4 up, 5 down, 6 left, 7 right, 8 l1, 9 r1, 10 start, 11 select
int want [2][12] = '{'{C, B, Y, A, U, D, L, R, X, Z, START, MODE},
                     '{B, A, Y, X, U, D, L, R, Z, C, START, MODE}};
reg layout = 0; reg [1:0] active = 0; reg [11:0] btn [2] = '{0, 0}; wire [11:0] joy [2];
for (genvar i = 0; i < 2; i++) begin : pad
	gb_input dut (.clk(clk), .layout(layout), .active(active[i]), .a(btn[i][0]), .b(btn[i][1]), .x(btn[i][2]), .y(btn[i][3]),
		.up(btn[i][4]), .down(btn[i][5]), .left(btn[i][6]), .right(btn[i][7]), .l1(btn[i][8]), .r1(btn[i][9]),
		.start(btn[i][10]), .select(btn[i][11]), .joy(joy[i]));
end
int errors = 0;
task automatic expect_joy(input int p, input [11:0] w, input string s);
	repeat (2) @(posedge clk); #1;
	if (joy[p] !== w) begin errors++; $display("pad %0d %s: %b, expected %b", p, s, joy[p], w); end
endtask
initial begin
	active = 2'b11;
	for (int l = 0; l < 2; l++) for (int p = 0; p < 2; p++) for (int i = 0; i < 12; i++) begin
		layout = l; btn[p] = 1 << i; btn[1-p] = 0;
		expect_joy(p, 1 << want[l][i], $sformatf("layout %0d button %0d", l, i));
		expect_joy(1-p, 0, "other pad");
	end
	btn = '{12'hFFF, 12'hFFF}; expect_joy(0, 12'hFFF, "all"); expect_joy(1, 12'hFFF, "all");
	active = 2'b01; expect_joy(1, 0, "unplugged"); expect_joy(0, 12'hFFF, "still there");
	btn[0] = 0; expect_joy(0, 0, "menu open (released by the framework)");
	if (errors == 0) $display("PASS"); else $display("FAIL");
	$finish;
end
endmodule
