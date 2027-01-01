// The whole shell (gb_s32x_shell), from the framework's side of its ports: the files go in through the host
// port the way the firmware does it, the SDRAM and SRAM chip models hang on the pins, and a model of the
// framework's framebuffer writer collects the video. With GENESIS_ONLY there is no 32X, SRAM, or BIOS;
// without it, +bios=<dir> has the three BIOS files.
//
// Meant for sim/system/roms/make_padtest.py's ROM, whose backdrop shows pad 1's state.
// Plusargs: +rom=<file>  +btn=<name> (a button of slot 0, held)  +set=<hex> settings
//   +want=<hex>  the 15-bit color the whole picture must have  +corrupt (flip a bit in the SDRAM)
//   +frames=<n>  frames to wait for (default 2: the first whole one from the console)
//   +save=<sram|eeprom|jam>  make_savetest.py's ROM: its save file through the whole life of a save
// With the 32X: +sram_bad (a data line of the SRAM stuck)  +stop_ms=<n> end then, with a picture of every frame
//   +host_bytes=<n> load only that much of the ROM through the host port and put the rest into the SDRAM model
//   (a 3 MB game takes too long)  +want_fb (the 32X must write its framebuffers)  +sig=<n> print the BIOS read signatures, the 68K's over n reads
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

`ifndef GENESIS_ONLY
wire [17:0] sa; wire [15:0] sdo, sdi; wire s_ce, s_we, s_oe, s_dir; wire [1:0] s_mask;
bit sram_bad; initial sram_bad = $test$plusargs("sram_bad");
gb_sram_model sram (.address(sa), .ceN(s_ce), .weN(s_we), .oeN(s_oe), .writeMaskN(s_mask), .dataOut(sdo), .dataDir(s_dir), .dataIn(sdi));
// The bench tests few words in the power-up check; sim/sram_check runs all of them
gb_s32x_shell #(.SRAM_CHECK_BITS(10)) dut (
	.sram_ceN(s_ce), .sram_weN(s_we), .sram_oeN(s_oe), .sram_writeMaskN(s_mask), .sram_address(sa),
	.sram_dataIn(sdi & ~(16'(sram_bad) << 3)), .sram_dataOut(sdo), .sram_dataDir(s_dir),
`else
gb_s32x_shell dut (
`endif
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
int stop_ms = 0; initial void'($value$plusargs("stop_ms=%d", stop_ms));
task automatic dump(input string path);
	int f = $fopen(path, "wb");
	$fwrite(f, "P6\n320 224\n255\n");
	foreach (fb[i]) $fwrite(f, "%c%c%c", {fb[i][14:10], 3'd0}, {fb[i][9:5], 3'd0}, {fb[i][4:0], 3'd0});
	$fclose(f);
endtask
int X = 0, Y = 0, n_px = 0, px_frame = 0, frames = 0, outside = 0;
reg vbl_d = 1, hbl_d = 0;
always @(posedge clk) begin
	vbl_d <= vblank; hbl_d <= hblank;
	if (de) begin n_px++; if (Y > 223 || X > 319 || vblank || hblank) outside++; else fb[Y*320 + X] = {vr, vg, vb}; end
	if (vblank) begin X = 0; Y = 0; end else if (hblank) begin if (!hbl_d) begin X = 0; Y++; end end else if (de) X++;
	if (vblank && !vbl_d) begin frames++; px_frame = n_px; n_px = 0; if (stop_ms != 0) dump($sformatf("frame_%0d.ppm", frames)); end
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
task automatic command(input [31:0] c, a1, a2, output [31:0] res, input bit err = 0);
	wr(32'hF000_0000, c); wr(32'hF000_0004, a1); wr(32'hF000_0008, a2);
	req <= 1; do @(posedge clk); while (!c_done); `CHECK(c_err == err, $sformatf("command %04h: error=%b", c, c_err))
	access(0, 32'hF000_0000, 0, res); req <= 0; repeat (2) @(posedge clk);
endtask
task automatic cmd(input [31:0] c, a1 = 0, a2 = 0); logic [31:0] q; command(c, a1, a2, q); endtask
task automatic wait_status(input [31:0] want);
	logic [31:0] q; realtime t = $realtime;
	do begin command(0, 0, 0, q); #20us; end while (q != want && $realtime - t < 100ms);
	`CHECK(q == want, $sformatf("status %0d within 100 ms", want))
endtask

// The save file, as the firmware loads (or clears) it and reads it back
reg [7:0] sav [0:65535];
string save_kind = "";
task automatic save_load(input bit blank);
	cmd(32'h300, 4);
	for (int i = 0; i < 65536; i += 4) wr(32'h4000_0000 + i, blank ? '1 : {sav[i+3], sav[i+2], sav[i+1], sav[i]});
	cmd(32'h301, 4, 65536);
endtask
task automatic save_check(input [7:0] first, input string what);     // the file must hold the ROM's pattern
	logic [31:0] q; int k, n_bad = 0; bit [7:0] exp;
	int count = save_kind == "sram" ? 256 : save_kind == "eeprom" ? 16 : 8;
	command(32'h302, 4, 0, q); `CHECK(q == 65536, {what, ": size"})
	for (int i = 0; i < 65536; i += 4) begin access(0, 32'h4000_0000 + i, 0, q); {sav[i+3], sav[i+2], sav[i+1], sav[i]} = q; end
	cmd(32'h303, 4);
	foreach (sav[i]) begin
		k = save_kind != "sram" ? i / 2 : (i / 2) % 127 == 0 ? i / 2 / 127 : 999;
		exp = i % 2 == 1 && k < count ? 8'(first + 37 * k) : 8'hFF;
		if (sav[i] !== exp) n_bad++;
	end
	`CHECK(n_bad == 0, $sformatf("%s: %0d wrong bytes in the file", what, n_bad))
endtask
task automatic picture(input [14:0] color, input string what);       // 20 lines in this color, within two frames
	int n_ok = 0; realtime t = $realtime;
	while (n_ok < 6400 && $realtime - t < 34ms) begin @(posedge clk); if (de) n_ok = ({vr, vg, vb} === color) ? n_ok + 1 : 0; end
	$display("%0.1f ms: %s: color %04h", $realtime / 1e6, what, {vr, vg, vb});
	`CHECK(n_ok >= 6400, $sformatf("%s: the screen is not %04h", what, color))
endtask
task automatic save_wipe();                                // so that only the loaded file can bring it back
	for (int w = 24'hC0_0000; w < 24'hC0_8000; w++) chip.mem[{w[23:22], w[12:0], 1'b0, w[21:13]}] = 16'hDEAD;
	foreach (dut.save.ee[i]) dut.save.ee[i] = 8'hAD;
endtask

`ifndef GENESIS_ONLY
// The console must wait for the SRAM check, which owns fb_sram's ports until then
bit early = 0;
always @(posedge clk) if (!dut.sram_done && !(dut.con_reset && dut.con_off) && !early) begin early = 1; `CHECK(0, "console waits for the SRAM check") end
string bios_dir;
reg [7:0] bios [0:8191];          // the files at their host addresses, minus 0x50000000
task automatic bios_file(input int id, input string file, input [31:0] base, input int size);
	bit [7:0] b[] = new[size];
	int f = $fopen({bios_dir, "/", file}, "rb");
	if (!f) begin $display("can't open %s/%s", bios_dir, file); $display("FAIL"); $finish; end
	`CHECK($fread(b, f) == size, {file, ": size"}) $fclose(f);
	foreach (b[i]) bios[base + i] = b[i];
	cmd(32'h300, id);
	for (int i = 0; i < size; i += 4) wr(32'h5000_0000 + base + i, {b[i+3], b[i+2], b[i+1], b[i]});
	cmd(32'h301, id, size);
endtask

// What the BIOS memories return, on every clock, against the files; signatures of the BIOS reads' order: the
// 68K's as in sim/system/tb_system.sv, and the addresses the master SH-2 reads. (tb_system's SH-2 signature
// covers both SH-2s' bus cycles. Their order changes with the moment the console starts, so it can't be used.)
`define IF32 dut.s32x_system.S32X.s32x_if
int n_sh = 0, n_md = 0, n_fbw = 0, n_wrong = 0, sig = 0; bit [31:0] sig_sh = 0, sig_md = 0;
initial void'($value$plusargs("sig=%d", sig));
reg [10:0] sh_d = 0; reg [6:0] md_d = 0; reg [1:0] fbw_d = 0; reg aden_d = 0, ms_d = 0;
wire       ms_read = !`IF32.SHCS0M_N && `IF32.SHA[17:14] == 0;
always @(posedge clk) begin
	sh_d <= `IF32.shrom.address; md_d <= `IF32.mdrom.address; ms_d <= ms_read;
	if (!dut.con_reset) begin
		if (sh_d < 11'h600 && `IF32.shrom.q !== {bios[{1'b0, sh_d, 1'b0}], bios[{1'b0, sh_d, 1'b1}]}) n_wrong++;
		if (`IF32.mdrom.q !== {bios[{5'h10, md_d, 1'b0}], bios[{5'h10, md_d, 1'b1}]}) n_wrong++;
	end
	if (ms_read && (!ms_d || sh_d != `IF32.shrom.address) && !dut.con_reset && n_sh < 100) begin
		n_sh++; sig_sh = sig_sh * 32'd1000003 ^ `IF32.shrom.address;
		if (n_sh == 100 && sig != 0) $display("%0.1f ms: BIOS read signature: master SH-2 first 100 reads %08h", $realtime / 1e6, sig_sh);
	end
	if (md_d != `IF32.mdrom.address && !dut.con_reset && n_md < sig) begin
		n_md++; sig_md = sig_md * 32'd1000003 ^ {9'd0, `IF32.mdrom.address, `IF32.mdrom.q};
		if (n_md == sig) $display("%0.1f ms: BIOS read signature: 68K first %0d reads %08h", $realtime / 1e6, sig, sig_md);
	end
	fbw_d <= {|dut.s32x_system.FB1_WE, |dut.s32x_system.FB0_WE};
	if (!dut.fbt_on && ((|dut.s32x_system.FB1_WE && !fbw_d[1]) || (|dut.s32x_system.FB0_WE && !fbw_d[0]))) begin
		n_fbw++; if (n_fbw == 1) $display("%0.1f ms: first 32X framebuffer write", $realtime / 1e6);
	end
	aden_d <= dut.s32x_system.s32x_aden;
	if (dut.s32x_system.s32x_aden && !aden_d) $display("%0.1f ms: 32X on", $realtime / 1e6);
end
always begin #10ms; $display("%0.0f ms: frame %0d, 68K at %06h, BIOS reads master SH-2 %0d 68K %0d, framebuffer writes %0d",
	$realtime / 1e6, frames, {dut.s32x_system.gen.M68K_A, 1'b0}, n_sh, n_md, n_fbw); end
`endif

reg [7:0] rom [0:4194303];
int host_n;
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
	host_n = n; void'($value$plusargs("host_bytes=%d", host_n));
	for (int w = host_n / 2; w < n / 2; w++) chip.mem[{w[23:22], w[12:0], 1'b0, w[21:13]}] = {rom[2*w], rom[2*w + 1]};
	cmd(32'h300, 0);
	for (int i = 0; i + 4 <= host_n; i += 4) wr(32'h3000_0000 + i, {rom[i+3], rom[i+2], rom[i+1], rom[i]});
	if ($test$plusargs("corrupt")) chip.mem[{2'd0, 13'h123, 10'd0}] ^= 16'h0010;
	cmd(32'h301, 0, host_n);
	if (host_n != n) force dut.s32x_system.rom_sz = 24'(n);
`ifndef GENESIS_ONLY
	if (!$value$plusargs("bios=%s", bios_dir)) begin $display("no +bios"); $finish; end
	// The order of files.json: after the ROM, while it is being checked
	bios_file(1, "32X_G_BIOS.BIN", 32'h1000, 256);
	bios_file(2, "32X_M_BIOS.BIN", 32'h0000, 2048);
	bios_file(3, "32X_S_BIOS.BIN", 32'h0800, 1024);
`endif
	if ($value$plusargs("save=%s", save_kind)) save_load(1);
	wr(32'h2004, set);
	cmd(32'h102); wait_status(3); cmd(32'h100); cmd(32'h200, 1); wait_status(4);
	if (save_kind != "") begin
		picture(15'h001F, "blank save");
		save_check(8'h5A, "at power-off, without a halt");
		cmd(32'h101); save_wipe(); save_load(0); cmd(32'h100);
		picture(15'h03E0, "save loaded");
		wr(32'h2000, 1);
		picture(15'h03FF, "after a console reset");
		cmd(32'h101); save_check(8'hA5, "after a halt");
	end
	if (stop_ms != 0) #(stop_ms * 1ms - $realtime * 1ns);
	wait (frames >= frames_max); @(posedge clk);
	$display("%0d frames, last one %0d pixels, center color %04h", frames, px_frame, fb[112*320 + 160]);
	`CHECK(dut.host.rom_bad === ($test$plusargs("corrupt") ? 1'b1 : 1'b0), "ROM check result")
	if (save_kind == "") `CHECK(px_frame == 71680 && outside == 0, "320 x 224 pixels in the frame")
	if ($value$plusargs("want=%h", want)) begin
		foreach (fb[i]) if (fb[i] !== 15'(want)) bad++;
		`CHECK(bad == 0, $sformatf("%0d pixels are not %04h", bad, want))
	end
`ifndef GENESIS_ONLY
	`CHECK(dut.sram_done && dut.sram_bad === sram_bad, "SRAM check result")
	`CHECK(n_wrong == 0, $sformatf("%0d clocks with wrong BIOS data", n_wrong))
	`CHECK(sram.errors == 0, "SRAM model errors")
	if ($test$plusargs("want_fb")) `CHECK(n_fbw != 0, "32X framebuffer writes")
	if (n_fbw != 0) $display("%0d framebuffer writes", n_fbw);
`endif
	// A ROM that never touched save memory must not leave a file
	if (save_kind == "" && stop_ms == 0) begin logic [31:0] q; command(32'h302, 4, 0, q, 1); end
	`CHECK(chip.errors == 0, "SDRAM model errors") `CHECK(!core_req, "no core commands")
	dump("frame.ppm");
	if (errors == 0) $display("PASS"); else $display("FAIL");
	$finish;
end
initial begin #400ms; wait (stop_ms == 0); $display("HANG: %0d frames", frames); $display("FAIL"); $finish; end
endmodule
