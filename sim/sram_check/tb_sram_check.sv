// gb_sram_check through fb_sram on the SRAM chip model: a good chip must pass with every word visited, and
// each kind of fault on the pins must be found. One small system per fault, side by side; each stops when it
// is done. Address faults need the real size (two words that share a place must both be tested); the others
// run with 2^BITS words. ONLY_ADDRESS and ONLY_DATA run one of the two groups.
// VLOG_DEFS="+define+GOOD_ONLY +define+BITS=18" runs a good chip at the real size (slow).
`timescale 1ns/1ps
`ifndef BITS
`define BITS 12
`endif

module sram_case #(parameter FAULT = "none", parameter N = `BITS) (input clk_i, input clk_ram_i, input sys_tog, input reset);
bit finished = 0;
wire clk = clk_i & ~finished, clk_ram = clk_ram_i & ~finished;

wire        on, done, bad, rd;
wire [17:0] a;
wire [15:0] d, q, q0, q1;
wire  [1:0] we;
gb_sram_check #(.BITS(N)) dut (.clk(clk), .start(!reset), .on(on), .done(done), .bad(bad),
	.a(a), .d(d), .we(we), .rd(rd), .q(q));
assign q = a[16] ? q1 : q0;

wire [17:0] sa; wire [15:0] sdi, sdo; wire [1:0] mask; wire ce, wen, oe, dir;
fb_sram fb (
	.clk_ram(clk_ram), .reset(reset),
	.FB0_A(a[15:0]), .FB0_DO(d), .FB0_WE(we & {2{~a[16]}}), .FB0_RD(rd & ~a[16]), .FB0_DI(q0),
	.FB1_A(a[15:0]), .FB1_DO(d), .FB1_WE(we & {2{a[16]}}),  .FB1_RD(rd & a[16]),  .FB1_DI(q1),
	.bank(a[17]), .FB_FS(1'b0), .sys_tog(sys_tog),
	.sram_ceN(ce), .sram_weN(wen), .sram_oeN(oe), .sram_writeMaskN(mask), .sram_address(sa),
	.sram_dataIn(sdi), .sram_dataOut(sdo), .sram_dataDir(dir)
);

// Faults between the FPGA and the chip
logic [17:0] fa; logic [15:0] fdo, fdi; logic [1:0] fm;
wire         fwe = wen | (FAULT == "no_write");      // one assignment: no glitch that the chip takes for a write
wire  [15:0] mdi;
bit          in_last = 0;
always @(posedge clk) in_last <= (dut.pass == 5) && (&dut.n);
always_comb begin
	fa = sa; fdo = sdo; fdi = mdi; fm = mask;
	case (FAULT)
		"a0_stuck":  fa[0] = 1'b0;
		"a9_stuck":  fa[9] = 1'b1;
		"a16_stuck": fa[16] = 1'b0;
		"a17_stuck": fa[17] = 1'b0;
		"a_short":   fa[3:2] = {2{sa[3] & sa[2]}};
		"d0_stuck":  fdi[0] = 1'b0;
		"d15_stuck": fdo[15] = 1'b1;
		"d_short":   fdi[6:5] = {2{mdi[6] & mdi[5]}};
		"lb_low":    fm[0] = 1'b0;                       // low byte always written
		"ub_low":    fm[1] = 1'b0;
		"lb_high":   fm[0] = 1'b1;                       // low byte never written
		"lanes":     fm = {mask[0], mask[1]};
		"last_word": if (in_last) fdi[7] = ~mdi[7];
		default: ;
	endcase
end
assign sdi = fdi;
// The good case has the chip model with its timing checks; the faults a plain one that starts with garbage
generate if (FAULT == "none") begin : g
	gb_sram_model chip (.address(fa), .ceN(ce), .weN(fwe), .oeN(oe), .writeMaskN(fm),
		.dataOut(fdo), .dataDir(dir), .dataIn(mdi));
end else begin : g
	reg [15:0] mem [0:262143];
	initial foreach (mem[i]) mem[i] = $urandom;
	always @(posedge fwe) if (!ce && dir) begin
		if (!fm[1]) mem[fa][15:8] = fdo[15:8];
		if (!fm[0]) mem[fa][7:0]  = fdo[7:0];
	end
	assign mdi = oe ? 16'hxxxx : mem[fa];
end endgenerate

int errors = 0;
bit bad_at_done = 0, done_d = 0;
always @(posedge clk) begin
	done_d <= done;
	if (done && !done_d) bad_at_done <= bad;             // valid from the first clock of done
end
int words = 0, wrong = 0;
initial begin
	wait (done); repeat (3) @(posedge clk);
	if (on) begin errors++; $display("%s: still on the SRAM", FAULT); end
	if (!bad_at_done && FAULT != "none") begin errors++; $display("%s: NOT FOUND (pass %0d, word %0d, bad %b, read %h, want %h)", FAULT, dut.pass, dut.n, bad, dut.q_r, dut.want); end
	else if (FAULT != "none") $display("%s: found in pass %0d", FAULT, dut.pass);
	finished = 1;
end
generate if (FAULT == "none") begin : good
	initial begin
		wait (done); repeat (2) @(posedge clk);
		if (bad) begin errors++; $display("none: a good chip failed"); end
		if (g.chip.errors != 0) begin errors++; $display("none: %0d SRAM timing errors", g.chip.errors); end
		for (int i = 0; i < 262144; i++) if (!$isunknown(g.chip.mem[i])) begin
			words++;
			if (g.chip.mem[i] !== ~(16'(i) ^ {8{2'(i >> 16)}})) wrong++;
		end
		if (words != 2**N || wrong != 0) begin errors++; $display("none: %0d words written, %0d wrong", words, wrong); end
		$display("none: good chip passes, %0d words, %0.1f ms", words, $realtime / 1e6);
	end
end endgenerate
endmodule

module tb_sram_check;
localparam real T_SYS = 18.624;
reg clk = 0, clk_ram = 0;
always #(T_SYS/2) clk = ~clk;
always #(T_SYS/4) clk_ram = ~clk_ram;
reg sys_tog = 0; always @(posedge clk) sys_tog <= ~sys_tog;
reg reset = 1;
initial begin repeat (20) @(posedge clk); reset = 0; end

`define A(f) sram_case #(.FAULT(`"f`"), .N(18)) c_``f (.clk_i(clk), .clk_ram_i(clk_ram), .sys_tog(sys_tog), .reset(reset));
`define C(f) sram_case #(.FAULT(`"f`")) c_``f (.clk_i(clk), .clk_ram_i(clk_ram), .sys_tog(sys_tog), .reset(reset));
`ifdef GOOD_ONLY
`C(none)
wire all = c_none.finished;
wire [31:0] errors = c_none.errors;
`else
`define F(f) c_``f.finished
`define E(f) c_``f.errors
`ifndef ONLY_DATA
`A(a0_stuck) `A(a9_stuck) `A(a16_stuck) `A(a17_stuck) `A(a_short)
wire all_a = `F(a0_stuck) && `F(a9_stuck) && `F(a16_stuck) && `F(a17_stuck) && `F(a_short);
wire [31:0] errors_a = `E(a0_stuck) + `E(a9_stuck) + `E(a16_stuck) + `E(a17_stuck) + `E(a_short);
`else
wire all_a = 1; wire [31:0] errors_a = 0;
`endif
`ifndef ONLY_ADDRESS
`C(none) `C(d0_stuck) `C(d15_stuck) `C(d_short) `C(lb_low) `C(ub_low) `C(lb_high) `C(lanes) `C(no_write) `C(last_word)
wire all_d = `F(none) && `F(d0_stuck) && `F(d15_stuck) && `F(d_short) && `F(lb_low) && `F(ub_low) && `F(lb_high)
	&& `F(lanes) && `F(no_write) && `F(last_word);
wire [31:0] errors_d = `E(none) + `E(d0_stuck) + `E(d15_stuck) + `E(d_short) + `E(lb_low) + `E(ub_low) + `E(lb_high)
	+ `E(lanes) + `E(no_write) + `E(last_word);
`else
wire all_d = 1; wire [31:0] errors_d = 0;
`endif
wire all = all_a && all_d;
wire [31:0] errors = errors_a + errors_d;
`endif
initial begin
	wait (all); #1;
	$display("%0d errors", errors);
	if (errors == 0) $display("PASS"); else $display("FAIL");
	$finish;
end
initial begin #400ms; $display("HANG"); $display("FAIL"); $finish; end
endmodule
