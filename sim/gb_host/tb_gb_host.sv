// gb_host.sv with the real sdram.sv (wired as s32x_system wires its loader port) and the SDRAM chip
// model. The host side repeats the framework's handshake (SpiReceiverFifo.scala): enable stays high
// over back-to-back accesses, and done is ignored in the first cycle of each. Commands follow the
// order and the arguments the firmware uses.
`timescale 1ns/1ps

module tb_gb_host;

localparam real T_SYS = 18.624;
reg clk = 0, clk_ram = 0;
always #(T_SYS/2) clk = ~clk;
always #(T_SYS/4) clk_ram = ~clk_ram;
reg reset = 1, init = 1, sdram_ready = 0;

reg sys_tog = 0, ram_tog_n = 0, ram_tog_p = 0;
always @(posedge clk) sys_tog <= ~sys_tog;
always @(negedge clk_ram) ram_tog_n <= sys_tog;
always @(posedge clk_ram) ram_tog_p <= ram_tog_n;

reg         en = 0, we = 0, req = 0;
reg  [31:0] ad = 0, wd = 0;
wire [31:0] rd, settings;
wire        dn, c_busy, c_done, c_err, loading, rom_wr, rom_rd, rom_busy, con_reset, con_off, bad;
wire [23:0] rom_addr; wire [15:0] rom_wd, dout3;

gb_host dut (
	.clk(clk), .reset(reset), .sdram_ready(sdram_ready),
	.mem_enable(en), .mem_write(we), .mem_done(dn), .mem_address(ad), .mem_data_read(rd), .mem_data_write(wd),
	.cmd_request(req), .cmd_busy(c_busy), .cmd_done(c_done), .cmd_error(c_err),
	.rom_loading(loading), .rom_wr(rom_wr), .rom_rd(rom_rd), .rom_addr(rom_addr), .rom_wr_data(rom_wd),
	.rom_rd_data({dout3[7:0], dout3[15:8]}), .rom_busy(rom_busy),
	.console_reset(con_reset), .console_off(con_off), .rom_bad(bad), .settings(settings)
);

wire [15:0] DQ; wire [12:0] A; wire [1:0] BA; wire DQML, DQMH, nWE, nRAS, nCAS, CK, CKE;
sdram sdram (
	.SDRAM_DQ(DQ), .SDRAM_A(A), .SDRAM_DQML(DQML), .SDRAM_DQMH(DQMH), .SDRAM_BA(BA), .SDRAM_nCS(),
	.SDRAM_nWE(nWE), .SDRAM_nRAS(nRAS), .SDRAM_nCAS(nCAS), .SDRAM_CLK(CK), .SDRAM_CKE(CKE),
	.init(init), .clk(clk_ram), .mid(ram_tog_n ^ ram_tog_p), .line0(1'b0), .dout0_line(),
	.addr0(24'd0), .rd0(1'b0), .wr0(2'b00), .din0(16'd0), .dout0(), .busy0(),
	.addr1(24'd0), .rd1(1'b0), .wr1(2'b00), .din1(16'd0), .dout1(), .busy1(),
	.addr2(24'd0), .rd2(1'b0), .wr2(2'b00), .din2(16'd0), .dout2(), .busy2(),
	.addr3({1'b0, rom_addr[23:1]}), .rd3(rom_rd), .wr3({2{loading & rom_wr}}),
	.din3({rom_wd[7:0], rom_wd[15:8]}), .dout3(dout3), .busy3(rom_busy)
);
sdram_model chip (.clk(CK), .cke(CKE), .a(A), .ba(BA), .dq(DQ), .dqm({DQMH, DQML}), .ras_n(nRAS), .cas_n(nCAS), .we_n(nWE));

int errors = 0;
`define CHECK(c, msg) if (!(c)) begin errors++; $display("%t FAILED: %s", $realtime, msg); end

int worst = 0;
task automatic access(input bit w, input [31:0] a, input [31:0] d, output [31:0] q);
	int n = 0;
	en <= 1; we <= w; ad <= a; wd <= d;
	@(posedge clk);                                     // first cycle: done is ignored
	do begin @(posedge clk); n++; if (n > 5000) begin $display("HANG at %08h", a); $display("FAIL"); $finish; end end while (!dn);
	q = rd; en <= 0; we <= 0;
	if (n > worst) worst = n;
endtask
task automatic wr(input [31:0] a, input [31:0] d); logic [31:0] q; access(1, a, d, q); endtask
task automatic rdw(input [31:0] a, output [31:0] q); access(0, a, 0, q); endtask

// Firmware: write the words, request, poll for done or error, read the result, end the request
task automatic command(input [31:0] c, a1, a2, input bit want_err, output [31:0] res);
	int n = 0;
	wr(32'hF000_0000, c); wr(32'hF000_0004, a1); wr(32'hF000_0008, a2);
	req <= 1;
	do begin @(posedge clk); n++; end while (!c_done && n < 100000);
	`CHECK(n < 2000, $sformatf("command %04h answered after %0d clocks", c, n))
	`CHECK(c_err == want_err, $sformatf("command %04h error=%b", c, c_err))
	repeat (3) @(posedge clk);
	rdw(32'hF000_0000, res);
	req <= 0;
	repeat (2) @(posedge clk);
	`CHECK(!c_done && !c_busy, "command channel idle again")
endtask
task automatic cmd(input [31:0] c, a1 = 0, a2 = 0, input bit want_err = 0); logic [31:0] q; command(c, a1, a2, want_err, q); endtask
task automatic status(input [31:0] want);
	logic [31:0] q; command(0, 0, 0, 0, q);
	`CHECK(q == want, $sformatf("status %0d, expected %0d", q, want))
endtask

reg [7:0] rom [0:65535];
function automatic bit [24:0] key(input bit [23:0] w); key = {w[23:22], w[12:0], 1'b0, w[21:13]}; endfunction

// Load `size` bytes the way the firmware does: whole words only
task automatic load(input int size, input int skip = -1);
	for (int i = 0; i < size; i++) rom[i] = $urandom;
	cmd(32'h300, 0);
	`CHECK(loading && con_reset, "console in reset while loading")
	for (int i = 0; i + 4 <= size; i += 4)
		if (i != skip) wr(32'h3000_0000 + i, {rom[i+3], rom[i+2], rom[i+1], rom[i]});
endtask
task automatic load_end(input int size); cmd(32'h301, 0, size); endtask
task automatic wait_check(); int n = 0; while (dut.checking && n < 2000000) begin @(posedge clk); n++; end
	`CHECK(!dut.checking, "check finished") endtask
task automatic verify(input int size);
	int n = 0;
	for (int w = 0; w < size / 4 * 2; w++) if (chip.mem[key(w)] !== {rom[2*w], rom[2*w+1]}) n++;
	`CHECK(n == 0, $sformatf("%0d wrong words in the SDRAM", n))
endtask

logic [31:0] q;
int t0;
initial begin
	repeat (20) @(posedge clk); reset = 0;
	status(1);
	cmd(32'h102, 0, 0, 1);                              // setup complete before the SDRAM is ready
	init = 0; repeat (1000) @(posedge clk); sdram_ready = 1;
	status(2);
	cmd(32'h100, 0, 0, 1);                              // run before setup
	cmd(32'h302, 0, 0, 1); cmd(32'h401, 0, 0, 1); cmd(32'h8400, 0, 0, 1); cmd(32'h1234, 0, 0, 1);
	cmd(32'h300, 1, 0, 1);                              // unknown file
	`CHECK(!loading, "no load for an unknown file")

	// Registers
	wr(32'h2004, 32'h0000_005B); `CHECK(settings == 32'h5B, "settings")
	rdw(32'h2004, q); `CHECK(q == 32'h5B, "settings read back")
	rdw(32'h2000, q); `CHECK(q == 0, "reset register reads 0")
	rdw(32'h4000_0010, q); `CHECK(q == 0, "reserved area reads 0")
	wr(32'h5000_0000, 32'hFFFF_FFFF); wr(32'h3000_0000, 32'h12345678);   // both ignored
	`CHECK(chip.mem.num() == 0, "nothing written outside a load")
	for (int i = 1; i < 8; i++) wr(32'hF000_0000 + 4*i, 32'hA0 + i);
	for (int i = 1; i < 8; i++) begin rdw(32'hF000_0000 + 4*i, q); `CHECK(q == 32'hA0 + i, "command buffer") end

	// A load, in the firmware's order. Run arrives while the check is still going.
	worst = 0; load(32768); 
	`CHECK(worst <= 40, $sformatf("ROM word took %0d clocks (5 MB/s needs 42)", worst))
	$display("slowest 32-bit ROM word: %0d clocks", worst);
	load_end(32768);
	cmd(32'h102); status(3); cmd(32'h100); status(4);
	`CHECK(dut.checking && con_reset && con_off, "console waits for the check")
	cmd(32'h200, 1); cmd(32'h200, 0);
	wr(32'h2000, 1);                                    // and so does a reset
	t0 = $realtime / T_SYS; wait_check();
	verify(32768);
	`CHECK(!bad && !con_off, "good ROM runs")
	$display("check: %0.1f clocks per 16-bit word", ($realtime / T_SYS - t0) / 16384.0);
	repeat (5000) @(posedge clk); `CHECK(!con_reset, "out of reset")

	// Reset pulse, halt, run
	wr(32'h2000, 0); @(posedge clk); `CHECK(!con_reset, "writing 0 does nothing")
	wr(32'h2000, 1); repeat (2) @(posedge clk); `CHECK(con_reset && !con_off, "reset pulse")
	repeat (4000) @(posedge clk); `CHECK(con_reset, "reset pulse lasts")
	repeat (200) @(posedge clk); `CHECK(!con_reset, "reset pulse ends")
	cmd(32'h101); status(3); `CHECK(con_reset && con_off, "halted")
	cmd(32'h100); status(4); `CHECK(!con_reset, "running again")

	// Sizes that are not a multiple of 4: the firmware never delivers the last bytes
	for (int s = 4097; s < 4100; s++) begin
		load(s); load_end(s); wait_check(); verify(s);
		`CHECK(!bad && !con_off, $sformatf("size %0d", s))
	end

	// One bad bit in the SDRAM
	load(4096); chip.mem[key(777)] ^= 16'h0400; load_end(4096); wait_check();
	`CHECK(bad && con_reset, "bad bit found")
	// Neighboring words swapped: the plain sum of the words is the same
	load(4096); q = chip.mem[key(100)]; chip.mem[key(100)] = chip.mem[key(101)]; chip.mem[key(101)] = q; load_end(4096); wait_check();
	`CHECK(bad, "swapped words found")
	// The last word bad
	load(4096); chip.mem[key(2047)] ^= 16'h0001; load_end(4096); wait_check();
	`CHECK(bad, "bad last word found")
	// Words that never arrived: in the middle, and at the end
	load(4096, 512); load_end(4096); wait_check(); `CHECK(bad, "gap found")
	load(4000); load_end(4096); wait_check(); `CHECK(bad, "short load found")
	// A good load clears it; no size in the command is fine too
	load(2048); `CHECK(!bad, "red screen ends with a new load")
	load_end(0); wait_check(); verify(2048); `CHECK(!bad && !con_off, "good load after bad ones")

	// A new load while the check of the last one is still going
	load(16384); load_end(16384); `CHECK(dut.checking, "checking")
	load(1024); load_end(1024); wait_check(); verify(1024);
	`CHECK(!bad && !con_off, "load during a check")
	// Nothing loaded at all: must not hang
	cmd(32'h300, 0); load_end(0); wait_check(); `CHECK(!con_off, "empty load")

	`CHECK(chip.errors == 0, "SDRAM model errors")
	$display("%0d errors", errors);
	if (errors == 0) $display("PASS"); else $display("FAIL");
	$finish;
end
endmodule
