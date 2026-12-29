// sdram.sv with split data pins and its own chip clock (patch 0015, SDRAM_SPLIT_DQ), as the Game Bub
// shell uses it, against the chip model at the end of the pins:
//   - the chip clock is an MMCM output at PHASE degrees
//   - every pin has an output delay (clock to pad and trace) and an input delay (trace and pad)
//   - at the chip, commands, addresses and write data must meet setup 1.5 ns and hold 0.8 ns, and
//     read data is valid only from tAC 5.4 ns to tOH 3.0 ns after the next clock (X outside)
// Runs a fast and a slow corner. The delays are round figures around Vivado's for this part; the
// real check of the pins is the board timing in synth/gamebub.xdc.
`timescale 1ns/1ps

module pins_corner #(parameter real T_OUT = 2.0, T_IN = 0.5, PHASE = 212.73, parameter string NAME = "") (output bit finished, output int errors);

localparam real T_SYS = 18.624, T_RAM = T_SYS / 2;
reg clk_sys = 0, clk_ram = 0, clk_sdram = 0;
always #(T_SYS/2) clk_sys = ~clk_sys;
always #(T_RAM/2) clk_ram = ~clk_ram;
initial begin #(T_RAM * PHASE / 360.0 + T_RAM/2); forever begin clk_sdram = 1; #(T_RAM/2); clk_sdram = 0; #(T_RAM/2); end end
reg init = 1;

reg sys_tog = 0, ram_tog_n = 0, ram_tog_p = 0;
always @(posedge clk_sys) sys_tog <= ~sys_tog;
always @(negedge clk_ram) ram_tog_n <= sys_tog;
always @(posedge clk_ram) ram_tog_p <= ram_tog_n;
wire ram_mid = ram_tog_n ^ ram_tog_p;

`include "../common/sdram_traffic.svh"

wire [15:0] dq_o; wire dq_oe; reg [15:0] dq_i;
wire [12:0] a; wire [1:0] ba; wire dqml, dqmh, nwe, nras, ncas, ck, cke;
sdram dut (
	.clk_sdram(clk_sdram), .SDRAM_DQ_I(dq_i), .SDRAM_DQ_O(dq_o), .SDRAM_DQ_OE(dq_oe),
	.SDRAM_A(a), .SDRAM_DQML(dqml), .SDRAM_DQMH(dqmh), .SDRAM_BA(ba), .SDRAM_nCS(), .SDRAM_nWE(nwe),
	.SDRAM_nRAS(nras), .SDRAM_nCAS(ncas), .SDRAM_CLK(ck), .SDRAM_CKE(cke),
	.init(init), .clk(clk_ram), .mid(ram_mid), .line0(line0), .dout0_line(dline),
	.addr0(addr[0]), .rd0(rd[0]), .wr0(wr[0]), .din0(din[0]), .dout0(dout[0]), .busy0(busy[0]),
	.addr1(addr[1]), .rd1(rd[1]), .wr1(wr[1]), .din1(din[1]), .dout1(dout[1]), .busy1(busy[1]),
	.addr2(addr[2]), .rd2(rd[2]), .wr2(wr[2]), .din2(din[2]), .dout2(dout[2]), .busy2(busy[2]),
	.addr3(addr[3]), .rd3(rd[3]), .wr3(wr[3]), .din3(din[3]), .dout3(dout[3]), .busy3(busy[3])
);

// Output pins at the chip
reg        c_ck = 0;
reg [19:0] c_cmd = '1;         // {a, ba, dqm, ras, cas, we}
reg [15:0] c_dq = 0; reg c_oe = 0;
always @(ck) c_ck <= #(T_OUT) ck;
always @(a, ba, dqmh, dqml, nras, ncas, nwe) c_cmd <= #(T_OUT) {a, ba, dqmh, dqml, nras, ncas, nwe};
always @(dq_o) c_dq <= #(T_OUT) dq_o;
always @(dq_oe) c_oe <= #(T_OUT) dq_oe;
wire [15:0] chip_dq = c_oe ? c_dq : 16'hZZZZ;
sdram_model chip (.clk(c_ck), .cke(cke), .a(c_cmd[19:7]), .ba(c_cmd[6:5]), .dq(chip_dq), .dqm(c_cmd[4:3]),
	.ras_n(c_cmd[2]), .cas_n(c_cmd[1]), .we_n(c_cmd[0]));

// Setup and hold at the chip
int viol = 0, contention = 0;
realtime t_ck = 0, t_cmd = 0, t_dq = 0;
always @(posedge c_ck) begin
	t_ck = $realtime;
	if (!init && $realtime - t_cmd < 1.5) begin viol++; if (viol < 5) $display("%s %t setup %0.2f", NAME, $realtime, $realtime - t_cmd); end
	if (c_oe && $realtime - t_dq < 1.5) viol++;
end
always @(c_cmd) begin t_cmd = $realtime; if (!init && $realtime - t_ck < 0.8) begin viol++; if (viol < 5) $display("%s %t hold %0.2f", NAME, $realtime, $realtime - t_ck); end end
always @(c_dq, c_oe) begin t_dq = $realtime; if (!init && $realtime - t_ck < 0.8 && c_cmd[2:0] == 3'b100) viol++; end

// Read data at the FPGA: the model changes it tAC after a clock edge; it is unknown from tOH on
reg [15:0] dq_chip;
initial forever begin
	@(posedge c_ck);
	fork begin #3.0 dq_chip = 'x; #2.5 dq_chip = (chip.dq_oe) ? chip.dq_out : 'x; end join_none
end
always @(dq_chip) dq_i <= #(T_IN) dq_chip;
always @(posedge c_ck) if (c_oe && chip.dq_oe) contention++;

initial begin
	repeat (20) @(posedge clk_ram); init = 0;
	repeat (400) @(posedge clk_ram); go = 1;
	wait (&port_done);
	errors = bad + viol + contention + chip.errors;
	$display("%s: %0d reads, %0d lines, %0d writes; bad %0d, setup/hold %0d, contention %0d, chip %0d; best read %0.1f MCLK",
		NAME, n_rd, n_line, n_wr, bad, viol, contention, chip.errors, lat_min / T_SYS);
	if (n_line < 100) errors++;
	finished = 1;
end
endmodule

module tb_sdram_pins;
bit f0, f1; int e0, e1;
pins_corner #(.T_OUT(1.6), .T_IN(0.4), .NAME("fast")) fast (f0, e0);
pins_corner #(.T_OUT(4.5), .T_IN(2.0), .NAME("slow")) slow (f1, e1);
initial begin
	fork wait (f0 && f1); #50ms; join_any
	if (f0 && f1 && e0 + e1 == 0) $display("PASS"); else $display("FAIL");
	$finish;
end
endmodule
