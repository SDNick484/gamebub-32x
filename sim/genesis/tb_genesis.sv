// The whole Genesis-only shell (gb_s32x_shell with GENESIS_ONLY), from the framework's side of its
// ports: a cartridge image goes in through the host port the way the firmware does it, the SDRAM chip
// model hangs on the split pins, and a model of the framework's framebuffer writer collects the video.
// No BIOS files are needed: the 32X is not in this build.
//
// Meant for sim/system/roms/make_padtest.py's ROM, whose backdrop shows pad 1's state.
// Plusargs: +rom=<file>  +btn=<name> (a button of slot 0, held)  +set=<hex> settings
//   +want=<hex>  the 15-bit color the whole picture must have  +corrupt (flip a bit in the SDRAM)
//   +frames=<n>  frames to wait for (default 2: the first whole one from the console)
`timescale 1ns/1ps

module tb_genesis;
reg clk50 = 0; always #10 clk50 = ~clk50;
wire clk, locked;
reg [3:0] rst_sr = '1;
always @(posedge clk or negedge locked) if (!locked) rst_sr <= '1; else rst_sr <= {rst_sr[2:0], 1'b0};
wire reset = rst_sr[3];

wire [4:0] vr, vg, vb; wire de, vblank, hblank; wire signed [15:0] al, ar;
reg         en = 0, we = 0, req = 0; reg [31:0] ad = 0, wd = 0;
wire [31:0] rd; wire dn, c_busy, c_done, c_err, core_req;
wire        ck, cke, cs, ras, cas, nwe, dir; wire [1:0] dqm, ba; wire [12:0] a; wire [15:0] dq_o;
reg  [15:0] dq_i;
bit  [11:0] btn = 0;          // a b x y up down left right l1 r1 start select
bit  [11:0] btn1 = '1;        // slot 1: empty, but with garbage on its buttons

`define SLOT(n, on, bt) \
	.input_slots_``n``_active(on), .input_slots_``n``_deviceType(4'd1), \
	.input_slots_``n``_buttons_a(bt[0]), .input_slots_``n``_buttons_b(bt[1]), .input_slots_``n``_buttons_x(bt[2]), \
	.input_slots_``n``_buttons_y(bt[3]), .input_slots_``n``_buttons_up(bt[4]), .input_slots_``n``_buttons_down(bt[5]), \
	.input_slots_``n``_buttons_left(bt[6]), .input_slots_``n``_buttons_right(bt[7]), .input_slots_``n``_buttons_l1(bt[8]), \
	.input_slots_``n``_buttons_r1(bt[9]), .input_slots_``n``_buttons_l2(1'b0), .input_slots_``n``_buttons_r2(1'b0), \
	.input_slots_``n``_buttons_l3(1'b0), .input_slots_``n``_buttons_r3(1'b0), .input_slots_``n``_buttons_start(bt[10]), \
	.input_slots_``n``_buttons_select(bt[11]), .input_slots_``n``_analog_leftX(8'd0), .input_slots_``n``_analog_leftY(8'd0), \
	.input_slots_``n``_analog_rightX(8'd0), .input_slots_``n``_analog_rightY(8'd0), \
	.input_slots_``n``_analog_leftTrigger(8'd0), .input_slots_``n``_analog_rightTrigger(8'd0),

gb_s32x_shell dut (
	.clock(clk), .reset(reset), .clocks_clockIn50M(clk50), .clocks_clockOutSystem(clk),
	.clocks_clockOutDisplay(), .clocks_clockOutSpi(), .clocks_locked(locked),
	.video_data_r(vr), .video_data_g(vg), .video_data_b(vb), .video_dataEnable(de), .video_vblank(vblank), .video_hblank(hblank),
	.audio_left(al), .audio_right(ar),
	.host_mem_enable(en), .host_mem_write(we), .host_mem_done(dn), .host_mem_address(ad), .host_mem_dataRead(rd), .host_mem_dataWrite(wd),
	.host_commandHost_request(req), .host_commandHost_busy(c_busy), .host_commandHost_done(c_done), .host_commandHost_error(c_err),
	.host_commandCore_request(core_req), .host_commandCore_busy(1'b0), .host_commandCore_done(1'b0), .host_commandCore_error(1'b0),
	`SLOT(0, 1'b1, btn)
	`SLOT(1, 1'b0, btn1)
	.sdram_clock(ck), .sdram_cke(cke), .sdram_cs(cs), .sdram_ras(ras), .sdram_cas(cas), .sdram_we(nwe), .sdram_dqm(dqm),
	.sdram_bank(ba), .sdram_address(a), .sdram_dataIn(dq_i), .sdram_dataOut(dq_o), .sdram_dataDir(dir)
);

// SDRAM behind pins with 3 ns out and 1 ns back in
wire [15:0] dq;
reg c_ck; reg [19:0] c_cmd; reg [15:0] c_dq; reg c_dir;
always @(ck) c_ck <= #3 ck;
always @(*) c_cmd <= #3 {a, ba, dqm, ras, cas, nwe};
always @(dq_o) c_dq <= #3 dq_o;
always @(dir) c_dir <= #3 dir;
assign dq = c_dir ? c_dq : 16'hZZZZ;
always @(dq) dq_i <= #1 dq;
sdram_model chip (.clk(c_ck), .cke(cke & ~cs), .a(c_cmd[19:7]), .ba(c_cmd[6:5]), .dq(dq), .dqm(c_cmd[4:3]),
	.ras_n(c_cmd[2]), .cas_n(c_cmd[1]), .we_n(c_cmd[0]));

int errors = 0;
`define CHECK(c, msg) if (!(c)) begin errors++; $display("%t FAILED: %s", $realtime, msg); end

// SDRAM power-up: 200 us without a command, then precharge all, 8 refreshes, and the mode set before use
int n_ref = 0; bit seen_cmd = 0, seen_pre = 0, seen_mrs = 0, seen_act = 0;
always @(posedge c_ck) if (!seen_cmd && $realtime > 10000.0 && c_cmd[2:0] == 3'b111 && c_cmd[4:3] != 2'b11 && $realtime < 200000.0 && errors == 0)
	`CHECK(0, "DQM high in the power-up wait")
always @(posedge c_ck) if (c_cmd[2:0] != 3'b111) begin
	if (!seen_cmd) begin seen_cmd = 1; $display("first SDRAM command at %0.1f us", $realtime / 1000.0); `CHECK($realtime > 201000.0, "200 us power-up wait") end
	case (c_cmd[2:0])
		3'b010: seen_pre = 1;
		3'b000: begin seen_mrs = 1; `CHECK(seen_pre, "precharge before mode set") `CHECK(c_cmd[13:11] == 3, "CAS latency 3") end
		3'b001: n_ref++;
		3'b011: if (!seen_act) begin seen_act = 1; $display("first use after %0d refreshes", n_ref); `CHECK(n_ref >= 8 && seen_mrs, "8 refreshes before use") end
		default: ;
	endcase
end

// Framework: framebuffer writer
reg [14:0] fb [0:71679];
int X = 0, Y = 0, n_px = 0, px_frame = 0, frames = 0, outside = 0;
reg vbl_d = 1, hbl_d = 0;
always @(posedge clk) begin
	vbl_d <= vblank; hbl_d <= hblank;
	if (de) begin n_px++; if (Y > 223 || X > 319 || vblank || hblank) outside++; else fb[Y*320 + X] = {vr, vg, vb}; end
	if (vblank) begin X = 0; Y = 0; end else if (hblank) begin if (!hbl_d) begin X = 0; Y++; end end else if (de) X++;
	if (vblank && !vbl_d) begin frames++; px_frame = n_px; n_px = 0; end
end

// Firmware
task automatic access(input bit w, input [31:0] addr, input [31:0] d, output [31:0] q);
	int n = 0;
	en <= 1; we <= w; ad <= addr; wd <= d;
	@(posedge clk);
	do begin @(posedge clk); n++; if (n > 5000) begin $display("HANG at %08h", addr); $display("FAIL"); $finish; end end while (!dn);
	q = rd; en <= 0; we <= 0;
endtask
task automatic wr(input [31:0] addr, input [31:0] d); logic [31:0] q; access(1, addr, d, q); endtask
task automatic command(input [31:0] c, a1, a2, output [31:0] res);
	wr(32'hF000_0000, c); wr(32'hF000_0004, a1); wr(32'hF000_0008, a2);
	req <= 1; do @(posedge clk); while (!c_done); `CHECK(!c_err, $sformatf("command %04h", c))
	access(0, 32'hF000_0000, 0, res); req <= 0; repeat (2) @(posedge clk);
endtask
task automatic cmd(input [31:0] c, a1 = 0, a2 = 0); logic [31:0] q; command(c, a1, a2, q); endtask
task automatic wait_status(input [31:0] want);
	logic [31:0] q; realtime t = $realtime;
	do begin command(0, 0, 0, q); #20us; end while (q != want && $realtime - t < 100ms);
	`CHECK(q == want, $sformatf("status %0d within 100 ms", want))
endtask

reg [7:0] rom [0:4194303];
int n, fd, want, frames_max = 2, bad = 0, set = 0;
string path, name;
string names[12] = '{"a", "b", "x", "y", "up", "down", "left", "right", "l1", "r1", "start", "select"};
initial begin
	if (!$value$plusargs("rom=%s", path)) begin $display("no +rom"); $finish; end
	if ($value$plusargs("btn=%s", name)) foreach (names[i]) if (names[i] == name) btn[i] = 1;
	void'($value$plusargs("frames=%d", frames_max)); void'($value$plusargs("set=%h", set));
	fd = $fopen(path, "rb"); if (!fd) begin $display("can't open %s", path); $finish; end
	n = $fread(rom, fd); $fclose(fd);
	wait (locked); @(negedge reset); @(posedge clk);
	wait_status(2); $display("ready for setup at %0.1f us", $realtime / 1000.0);
	cmd(32'h300, 0);
	for (int i = 0; i + 4 <= n; i += 4) wr(32'h3000_0000 + i, {rom[i+3], rom[i+2], rom[i+1], rom[i]});
	if ($test$plusargs("corrupt")) chip.mem[{2'd0, 13'h123, 10'd0}] ^= 16'h0010;
	cmd(32'h301, 0, n);
	wr(32'h2004, set);
	cmd(32'h102); wait_status(3); cmd(32'h100); cmd(32'h200, 1); wait_status(4);
	wait (frames >= frames_max); @(posedge clk);
	$display("%0d frames, last one %0d pixels, center color %04h", frames, px_frame, fb[112*320 + 160]);
	`CHECK(dut.host.rom_bad === ($test$plusargs("corrupt") ? 1'b1 : 1'b0), "ROM check result")
	`CHECK(px_frame == 71680 && outside == 0, "320 x 224 pixels in the frame")
	if ($value$plusargs("want=%h", want)) begin
		foreach (fb[i]) if (fb[i] !== 15'(want)) bad++;
		`CHECK(bad == 0, $sformatf("%0d pixels are not %04h", bad, want))
	end
	`CHECK(chip.errors == 0, "SDRAM model errors") `CHECK(!core_req, "no core commands")
	fd = $fopen("frame.ppm", "wb"); $fwrite(fd, "P6\n320 224\n255\n");
	foreach (fb[i]) $fwrite(fd, "%c%c%c", {fb[i][14:10], 3'd0}, {fb[i][9:5], 3'd0}, {fb[i][4:0], 3'd0}); $fclose(fd);
	if (errors == 0) $display("PASS"); else $display("FAIL");
	$finish;
end
initial begin #400ms; $display("HANG: %0d frames", frames); $display("FAIL"); $finish; end
endmodule
