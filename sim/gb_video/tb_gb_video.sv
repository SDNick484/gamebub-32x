// gb_video.sv between a model of the console's video timing (its vblank changes 16 dots before the
// end of a line, as GEN/vdp.sv does) and a model of the framework's framebuffer writer
// (HandheldTop.scala, "Framebuffer writes"). Each frame is compared with what should be on screen.
`timescale 1ns/1ps

module tb_gb_video;
reg clk = 0; always #9.312 clk = ~clk;

// Console: every dot's color encodes its position
reg ce = 0, hb = 1, vb = 1; reg [7:0] r = 0, g = 0, b = 0;
bit held = 0;      // hblank stays high through the vertical blanking, as the 32X VDP's does
bit h40 = 1, v30 = 0; bit [1:0] mix = 0; bit off = 0, red = 0, blue = 0;
int line = 0, frame_in = 0;
function automatic bit [14:0] color(input int x, y); color = {5'(x), 5'(x >> 5) ^ 5'(y >> 5), 5'(y)}; endfunction

task automatic do_line();
	int act, total, div, lines;
	bit wide;
	lines = v30 ? 240 : 224;
	wide = h40;
	if (mix == 1 && line >= 100) wide = !h40;                 // changes once
	if (mix == 2 && line >= 100 && line[0]) wide = !h40;      // changes on every line
	act = wide ? 320 : 256; div = wide ? 8 : 10; total = wide ? 420 : 342;
	for (int d = 0; d < total; d++) begin
		hb <= (d >= act) || (held && line >= lines);
		if (d == act - 16) vb <= (line + 1 >= lines && line + 1 < 262);
		{r, g, b} <= {color(d, line)[14:10], 3'd5, color(d, line)[9:5], 3'd2, color(d, line)[4:0], 3'd7};
		ce <= 1; @(posedge clk); ce <= 0;
		repeat (div - 1) @(posedge clk);
	end
	line = (line == 261) ? 0 : line + 1;
	if (line == 0) frame_in++;
endtask
initial forever do_line();

wire [4:0] vr, vg, vb_; wire de, ohb, ovb;
gb_video dut (.clk(clk), .ce_pix(ce), .hblank(hb), .vblank(vb), .v30(v30), .r(r), .g(g), .b(b),
	.console_off(off), .red(red), .blue(blue), .vid_r(vr), .vid_g(vg), .vid_b(vb_), .vid_de(de), .vid_hblank(ohb), .vid_vblank(ovb));

// Framework
reg [14:0] fb [0:71679];
int X = 0, Y = 0, n_px = 0, out_of_range = 0, short_lines = 0, line_px = 0;
reg ovb_d = 0, ohb_d = 0;
int frames = 0;
always @(posedge clk) begin
	ovb_d <= ovb; ohb_d <= ohb;
	if (de) begin
		n_px++; line_px++;
		if (Y > 223 || X > 319 || ovb || ohb) out_of_range++; else fb[Y*320 + X] = {vr, vg, vb_};
	end
	if (ovb) begin X = 0; Y = 0; end
	else if (ohb) begin if (!ohb_d) begin X = 0; Y++; if (line_px != 320) short_lines++; line_px = 0; end end
	else if (de) X++;
	if (ovb && !ovb_d) frames++;
end

int errors = 0;
// kind 0: console picture, 1: only the pixel count, 2: solid color c
task automatic check_frame(input string name, input int kind, input bit [14:0] c = 0);
	int bad = 0, want, dx, dy;
	@(posedge clk iff (ovb && !ovb_d));      // skip the frame in progress
	n_px = 0; out_of_range = 0; short_lines = 0;
	@(posedge clk iff (ovb && !ovb_d));
	dx = h40 ? 0 : 32; dy = v30 ? 8 : 0;
	for (int y = 0; y < 224; y++) for (int x = 0; x < 320; x++) begin
		want = (kind == 2) ? c : (x < dx || x >= 320 - dx) ? 0 : color(x - dx, y + dy);
		if (kind != 1 && fb[y*320 + x] !== 15'(want)) begin
			bad++; if (bad < 4) $display("  %s (%0d,%0d): %04h, expected %04h", name, x, y, fb[y*320 + x], want);
		end
	end
	if (bad || n_px != 71680 || out_of_range || short_lines) errors++;
	$display("%-34s pixels %0d, wrong %0d, outside %0d, short lines %0d", name, n_px, bad, out_of_range, short_lines);
endtask

initial begin
	@(posedge clk iff (ovb && !ovb_d)); @(posedge clk iff (ovb && !ovb_d));      // power-up frame
	check_frame("320 x 224", 0);
	h40 = 0; check_frame("256 x 224", 0);
	v30 = 1; check_frame("256 x 240", 0);
	h40 = 1; check_frame("320 x 240", 0);
	held = 1; check_frame("320 x 240, 32X blanking", 0);
	h40 = 0; check_frame("256 x 240, 32X blanking", 0);
	v30 = 0; check_frame("256 x 224, 32X blanking", 0);
	h40 = 1; check_frame("320 x 224, 32X blanking", 0);
	held = 0; mix = 1; check_frame("320, then 256 from line 100", 1);
	h40 = 0; check_frame("256, then 320 from line 100", 1);
	mix = 2; check_frame("256 and 320 on alternate lines", 1);
	mix = 0; h40 = 1; off = 1; red = 1; check_frame("red screen", 2, 15'h7C00);
	blue = 1; check_frame("magenta screen", 2, 15'h7C1F);
	blue = 0; red = 0; check_frame("console off", 2, 15'h0000);
	off = 0; check_frame("console on again", 0);
	// switching at any moment never writes outside the picture
	out_of_range = 0;
	repeat (20) begin repeat ($urandom_range(1000, 150000)) @(posedge clk); off = ~off; end
	off = 0; if (out_of_range) errors++;
	$display("random switching: outside %0d", out_of_range);
	check_frame("after random switching", 0);
	if (errors == 0) $display("PASS"); else $display("FAIL");
	$finish;
end
initial begin #2s; $display("HANG"); $display("FAIL"); $finish; end
endmodule
