// gb_save.sv with gb_host.sv, the real sdram.sv (its ports wired as in s32x_system), and the SDRAM chip model:
// the game reads and writes its save memory with the 32X interface's and the Genesis's handshakes, while random
// 32X SDRAM and cart ROM traffic runs on the other ports. Each round ends with the firmware reading the
// file back at a random moment, without a halt, as at power-off. Every byte must be the model's: a write is in the
// file when its handshake was over, and whole or absent when it was cut off.
// Rounds alternate between SRAM and EEPROM carts.
`timescale 1ns/1ps

module tb_gb_save;

localparam real T_SYS = 18.624;
reg clk = 0, clk_ram = 0;
always #(T_SYS/2) clk = ~clk;
always #(T_SYS/4) clk_ram = ~clk_ram;
reg reset = 1, init = 1, sdram_ready = 0;
reg sys_tog = 0, ram_tog_n = 0, ram_tog_p = 0;
always @(posedge clk) sys_tog <= ~sys_tog;
always @(negedge clk_ram) ram_tog_n <= sys_tog;
always @(posedge clk_ram) ram_tog_p <= ram_tog_n;

reg         en = 0, we = 0, req = 0; reg [31:0] ad = 0, wd = 0;
wire [31:0] rd; wire dn, c_done, c_err, con_reset;
wire        s_en, s_we, s_done, s_open, s_dirty, s_quiet; wire [15:2] s_a; wire [31:0] s_d, s_q;
gb_host host (
	.clk(clk), .reset(reset), .sdram_ready(sdram_ready),
	.mem_enable(en), .mem_write(we), .mem_done(dn), .mem_address(ad), .mem_data_read(rd), .mem_data_write(wd),
	.cmd_request(req), .cmd_busy(), .cmd_done(c_done), .cmd_error(c_err),
	.rom_loading(), .rom_wr(), .rom_rd(), .rom_addr(), .rom_wr_data(), .rom_rd_data(16'd0), .rom_busy(1'b0),
	.bios_wr(), .bios_wr_addr(), .bios_wr_data(),
	.save_en(s_en), .save_we(s_we), .save_a(s_a), .save_d(s_d), .save_q(s_q), .save_done(s_done),
	.save_open(s_open), .save_dirty(s_dirty), .save_quiet(s_quiet),
	.console_reset(con_reset), .console_off(), .rom_bad(), .settings()
);
reg con_reset_d = 1; always @(posedge clk) con_reset_d <= con_reset;

reg         sram_rd = 0, sram_wr = 0, eep_sel = 0, eep_we = 0;
reg  [14:0] sram_a = 0; reg [7:0] sram_d = 0, eep_d = 0; reg [9:0] eep_a = 0;
wire  [7:0] sram_q, eep_q; wire sram_busy;
wire [15:1] p2_a; wire p2_rd, p2_wr, p2_busy; wire [15:0] p2_d, p2_q;
gb_save dut (
	.clk(clk), .reset(reset), .con_reset(con_reset_d),
	.host_en(s_en), .host_we(s_we), .host_a(s_a), .host_d(s_d), .host_q(s_q), .host_done(s_done),
	.open(s_open), .dirty(s_dirty), .quiet(s_quiet),
	.sram_a(sram_a), .sram_d(sram_d), .sram_rd(sram_rd), .sram_wr(sram_wr), .sram_q(sram_q), .sram_busy(sram_busy),
	.eeprom_sel(eep_sel), .eeprom_a(eep_a), .eeprom_d(eep_d), .eeprom_we(eep_we), .eeprom_q(eep_q),
	.mem_a(p2_a), .mem_rd(p2_rd), .mem_wr(p2_wr), .mem_d(p2_d), .mem_q(p2_q), .mem_busy(p2_busy)
);

// Other traffic: 32X SDRAM words and line reads (port 0) and cart ROM reads (port 1), stopped with the console
reg  [24:1] a0 = 0, a1 = 0; reg r0 = 0, l0 = 0, r1 = 0; reg [1:0] w0 = 0; wire b0, b1;
reg   [1:0] w0_age = 0;
always @(posedge clk) begin
	if (!(r0 | |w0)) begin
		if (!con_reset_d && $urandom_range(0, 7) == 0) begin
			a0 <= {7'b1000000, 17'($urandom)}; l0 <= $urandom; w0_age <= 0;
			if ($urandom_range(0, 2) == 0) w0 <= 2'b11; else r0 <= 1;
		end
	end
	else begin if (!(&w0_age)) w0_age <= w0_age + 1'd1; if (w0_age >= 2 && !b0) {r0, w0} <= '0; end
	if (!r1) begin if (!con_reset_d && $urandom_range(0, 9) == 0) begin a1 <= {1'b0, 23'($urandom)}; r1 <= 1; end end
	else if (!b1 && $urandom_range(0, 3) == 0) r1 <= 0;
end

wire [15:0] DQ; wire [12:0] A; wire [1:0] BA; wire DQML, DQMH, nWE, nRAS, nCAS, CK, CKE;
sdram sdram (
	.SDRAM_DQ(DQ), .SDRAM_A(A), .SDRAM_DQML(DQML), .SDRAM_DQMH(DQMH), .SDRAM_BA(BA), .SDRAM_nCS(),
	.SDRAM_nWE(nWE), .SDRAM_nRAS(nRAS), .SDRAM_nCAS(nCAS), .SDRAM_CLK(CK), .SDRAM_CKE(CKE),
	.init(init), .clk(clk_ram), .mid(ram_tog_n ^ ram_tog_p), .line0(l0), .dout0_line(),
	.addr0(a0), .rd0(r0), .wr0(w0), .din0(16'hBAD0), .dout0(), .busy0(b0),
	.addr1(a1), .rd1(r1), .wr1(2'b00), .din1(16'd0), .dout1(), .busy1(b1),
	.addr2({9'b110000000, p2_a}), .rd2(p2_rd), .wr2({2{p2_wr}}), .din2(p2_d), .dout2(p2_q), .busy2(p2_busy),
	.addr3(24'd0), .rd3(1'b0), .wr3(2'b00), .din3(16'd0), .dout3(), .busy3()
);
sdram_model chip (.clk(CK), .cke(CKE), .a(A), .ba(BA), .dq(DQ), .dqm({DQMH, DQML}), .ras_n(nRAS), .cas_n(nCAS), .we_n(nWE));

int errors = 0;
`define CHECK(c, msg) if (!(c)) begin errors++; if (errors < 20) $display("%t FAILED: %s", $realtime, msg); end

// Host
task automatic access(input bit w, input [31:0] a, input [31:0] d, output [31:0] q);
	int n = 0;
	en <= 1; we <= w; ad <= a; wd <= d;
	@(posedge clk);
	do begin @(posedge clk); n++; if (n > 5000) begin $display("HANG at %08h", a); $display("FAIL"); $finish; end end while (!dn);
	q = rd; en <= 0; we <= 0;
endtask
task automatic cmd(input [31:0] c, a1, output [31:0] res, output bit err);
	logic [31:0] q;
	access(1, 32'hF000_0000, c, q); access(1, 32'hF000_0004, a1, q);
	req <= 1; do @(posedge clk); while (!c_done); err = c_err;
	access(0, 32'hF000_0000, 0, res); req <= 0; repeat (2) @(posedge clk);
endtask

// Game. A cut-off access (the console stops in the middle) leaves its byte either way
reg [7:0] model [0:32767]; bit [7:0] alt; int alt_a = -1, n_acc = 0, n_cut = 0;
reg wait_sync = 0; always @(posedge clk) wait_sync <= sram_busy;             // IF.sv's ROM_WAIT_SYNC
reg [2:0] ph = 0; always @(posedge clk) ph <= (ph == 6) ? 3'd0 : ph + 1'd1;  // SH-2 clock enables, 3 of 7
wire ce_f = (ph == 0) || (ph == 2) || (ph == 4);
int n_first = 0;
task automatic game_sram(input bit w, sh2, input [14:0] a, input [7:0] d);
	int g = 0; bit cut = 0;
	sram_a <= a; sram_d <= d; if (w) sram_wr <= 1; else sram_rd <= 1;
	if (w) begin alt = model[a]; alt_a = a; model[a] = d; end
	if (sh2) begin
		do begin @(posedge clk); g++; cut |= con_reset_d; end while (!(wait_sync && ce_f) && !cut && g < 400);
		do begin @(posedge clk); g++; cut |= con_reset_d; end while (!(!wait_sync && ce_f) && !cut && g < 400);
	end
	else begin
		repeat (2) begin @(posedge clk); cut |= con_reset_d; end
		while (sram_busy && !cut && g < 400) begin @(posedge clk); g++; cut |= con_reset_d; end
	end
	`CHECK(g < 400, "busy rises and falls")
	if (!cut) begin
		if (!w) `CHECK(sram_q === model[a], $sformatf("SRAM read %04h: %02h, expected %02h", a, sram_q, model[a]))
		if (w) alt_a = -1;
		n_acc++;
	end
	else n_cut += w;
	sram_rd <= 0; sram_wr <= 0;
	repeat ($urandom_range(1, 6)) @(posedge clk);
endtask
task automatic game_eeprom(input bit w, input [7:0] a, input [7:0] d);
	eep_a <= a; eep_d <= d; eep_we <= w;
	@(posedge clk); eep_we <= 0;
	if (w) begin if (con_reset_d) alt_a = -1; else model[a] = d; end
	else begin @(posedge clk); @(posedge clk) if (!con_reset_d) `CHECK(eep_q === model[a], $sformatf("EEPROM read %02h", a)) end
	n_acc++;
	repeat ($urandom_range(1, 6)) @(posedge clk);
endtask

logic [31:0] q; bit err, stop;
int want_bad;
initial begin
	repeat (20) @(posedge clk); reset = 0; init = 0; repeat (1000) @(posedge clk); sdram_ready = 1;
	cmd(32'h102, 0, q, err);
	for (int round = 0; round < 24; round++) begin
		cmd(32'h101, 0, q, err);
		eep_sel = round % 4 == 3;
		cmd(32'h300, 4, q, err); `CHECK(!err, "load opens")
		foreach (model[i]) model[i] = $urandom;
		for (int i = 0; i < 32768; i += 2) access(1, 32'h4000_0000 + 2*i, {model[i+1], 8'hFF, model[i], 8'hFF}, q);
		cmd(32'h301, 4, q, err);
		if (eep_sel) for (int i = 256; i < 32768; i++) model[i] = 8'hFF;
		cmd(32'h100, 0, q, err); repeat (4200) @(posedge clk); `CHECK(!con_reset_d, "running")
		stop = 0; alt_a = -1;
		fork
			while (!stop) begin
				if (eep_sel) game_eeprom($urandom, $urandom, $urandom);
				else game_sram($urandom, $urandom, round % 2 ? 15'($urandom_range(0, 63)) : 15'($urandom), $urandom);
				if (con_reset_d) stop = 1;
			end
			begin
				repeat (20000 + $urandom_range(0, 200)) @(posedge clk);
				cmd(32'h302, 4, q, err);
				`CHECK(!err && q == 65536, "read opens")
			end
		join
		for (int i = 0; i < 32768; i += 2) begin
			access(0, 32'h4000_0000 + 2*i, 0, q);
			`CHECK(q[7:0] === 8'hFF && q[23:16] === 8'hFF, "even bytes are FF")
			for (int k = 0; k < 2; k++) `CHECK(q[8 + 16*k +: 8] === model[i+k] || (alt_a == i+k && q[8 + 16*k +: 8] === alt),
				$sformatf("round %0d: file byte %04h: %02h, expected %02h", round, i+k, q[8 + 16*k +: 8], model[i+k]))
		end
		cmd(32'h303, 4, q, err);
	end
	$display("%0d game accesses, %0d writes cut off, %0d errors, %0d SDRAM model errors", n_acc, n_cut, errors, chip.errors);
	if (errors == 0 && chip.errors == 0 && n_cut > 0) $display("PASS"); else $display("FAIL");
	$finish;
end
initial begin #2s; $display("HANG"); $display("FAIL"); $finish; end
endmodule
