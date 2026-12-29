// Game Bub async SRAM (256K x 16) as the framework's SramV0 pins see it, with the board and I/O
// delays the RTL does not show (simulation only).
//
// Every FPGA output reaches the SRAM T_OUT after the clock edge that launched it (IOB register
// clock-to-pad plus trace); read data reaches the IOB capture register T_IN after leaving the
// SRAM (trace plus input setup), folded into the access time. Read data is X from T_OH after any
// address/OE/WE change until T_AA + T_IN after it. Defaults are a 10 ns part (the Saturn core runs
// the same pin layer at 114.6 MHz, 2 cycles = 17.5 ns, on the board).
//
// Checks, counted in `errors` (each also printed): WE pulse width, address setup to WE fall and
// to WE rise, address hold after WE rise, write data setup and hold, bus contention (FPGA
// driving while the SRAM drives), output-enable turnaround (FPGA drives too soon after OE rises).

`timescale 1ns/1ps

module gb_sram_model #(
	parameter real T_OUT  = 5.0,   // FPGA clock edge to SRAM pin
	parameter real T_IN   = 1.5,   // SRAM pin to FPGA capture register setup
	parameter real T_AA   = 10.0,  // address access time
	parameter real T_OH   = 2.5,   // output hold after address change
	parameter real T_WP   = 8.0,   // WE pulse width
	parameter real T_AW   = 8.0,   // address setup to WE rise
	parameter real T_DW   = 6.0,   // data setup to WE rise
	parameter real T_DH   = 0.5,   // data hold after WE rise (we require some margin)
	parameter real T_AH   = 0.5,   // address hold after WE rise (datasheet 0; margin)
	parameter real T_HZOE = 4.0,   // OE high to SRAM output released
	parameter bit  VERBOSE = 1
) (
	input  [17:0] address,
	input         ceN,
	input         weN,
	input         oeN,
	input   [1:0] writeMaskN,
	input  [15:0] dataOut,         // from the FPGA
	input         dataDir,         // 1: the FPGA drives
	output [15:0] dataIn           // to the FPGA
);

reg [15:0] mem [0:262143];
int errors = 0;

// Pins as the SRAM sees them
wire [17:0] a;   assign #(T_OUT) a   = address;
wire        ce;  assign #(T_OUT) ce  = ceN;
wire        we;  assign #(T_OUT) we  = weN;
wire        oe;  assign #(T_OUT) oe  = oeN;
wire  [1:0] bm;  assign #(T_OUT) bm  = writeMaskN;
wire [15:0] d;   assign #(T_OUT) d   = dataOut;
wire        dir; assign #(T_OUT) dir = dataDir;

task automatic fail(input string msg);
	errors++;
	if (VERBOSE && errors <= 30) $display("%t SRAM ERROR: %s", $realtime, msg);
endtask

///////////////////////////////////////////////////////////////////////////////
// Reads

wire sram_drives = !ce && !oe && we;
reg [15:0] rd_q = 16'hxxxx;
int ver = 0;
always @(a or oe or we or ce or bm) begin
	automatic int v;
	ver++;
	v = ver;
	fork
		begin #(T_OH) rd_q = 16'hxxxx; end
		begin
			#(T_AA + T_IN);
			if (v == ver && sram_drives)
				rd_q = {bm[1] ? 8'hxx : mem[a][15:8], bm[0] ? 8'hxx : mem[a][7:0]};
		end
	join_none
end
assign dataIn = rd_q;

///////////////////////////////////////////////////////////////////////////////
// Writes, latched on WE rising (CE low)

realtime t_a = 0, t_d = 0, t_we_fall = -1, t_we_rise = -1, t_oe_rise = -1;
always @(a)   t_a = $realtime;
always @(d or dir) t_d = $realtime;
always @(posedge oe) t_oe_rise = $realtime;

always @(negedge we) begin
	t_we_fall = $realtime;
	if ($realtime - t_a < 0.5) fail($sformatf("address setup to WE fall %0.2f ns < 0.5", $realtime - t_a));
end

always @(posedge we) if (t_we_fall >= 0) begin
	t_we_rise = $realtime;
	if ($realtime - t_we_fall < T_WP) fail($sformatf("WE pulse %0.2f ns < %0.2f", $realtime - t_we_fall, T_WP));
	if (t_a > t_we_fall) fail($sformatf("address changed %0.2f ns into the WE pulse", t_a - t_we_fall));
	if ($realtime - t_a < T_AW) fail($sformatf("address setup to WE rise %0.2f ns < %0.2f", $realtime - t_a, T_AW));
	if ($realtime - t_d < T_DW) fail($sformatf("data setup to WE rise %0.2f ns < %0.2f", $realtime - t_d, T_DW));
	if (!dir) fail("write with the FPGA not driving the bus");
	if (!ce) begin
		if (!bm[1]) mem[a][15:8] = d[15:8];
		if (!bm[0]) mem[a][7:0]  = d[7:0];
	end
end

// Hold after WE rise: address and data must stay T_AH / T_DH
always @(a) if (t_we_rise >= 0 && $realtime - t_we_rise < T_AH)
	fail($sformatf("address hold %0.2f ns after WE rise", $realtime - t_we_rise));
always @(d or dir) if (t_we_rise >= 0 && $realtime - t_we_rise < T_DH)
	fail($sformatf("data hold %0.2f ns after WE rise", $realtime - t_we_rise));

// Bus contention and turnaround
always @(dir or sram_drives) if (dir && sram_drives) fail("bus contention: FPGA and SRAM both driving");
always @(posedge dir) if (t_oe_rise >= 0 && $realtime - t_oe_rise < T_HZOE && $realtime - t_oe_rise >= 0)
	fail($sformatf("FPGA drives %0.2f ns after OE rise (< %0.2f)", $realtime - t_oe_rise, T_HZOE));

endmodule
