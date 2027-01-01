//
// 32X framebuffer controller: both 128 KB framebuffers in the Game Bub's 512 KB async SRAM.
// FB0 = SRAM words 0x00000-0x0FFFF, FB1 = 0x10000-0x1FFFF (words 0x20000-0x3FFFF stay free for
// the cart save RAM).
//
// The VDP side (clk_sys) is upstream S32X_VDP with USE_ASYNC_FB=1, which has no wait input, so
// every access must meet a fixed deadline (PORTING.md, "Framebuffer deadlines"):
//   - display buffer: RD held high permanently, address changes at most once per dot
//     (8 MCLK in H40), data used at the next dot
//   - draw buffer: FIFO writes hold A/D/WE for 6 MCLK, SH-2 reads hold RD and sample after
//     6 MCLK, auto-fill holds WE for the whole ~7 MCLK step
//
// Request side and arbitration: unchanged from the Pocket version (armyofgnomes/analogue-pocket-32x).
// The state machine runs on clk_ram (2x clk_sys, same MMCM). The VDP's requests change only on
// clk_sys edges, so of each pair of clk_ram edges only the one in the middle of the clk_sys cycle
// ("mid" edge) sees new values; the other coincides with the clk_sys edge and would only
// re-sample the same values under a zero-margin hold check. Requests are therefore sampled on mid
// edges only (synth/s32x_ooc.xdc relaxes the hold check to match). On a mid edge the incoming
// values are compared against the registered ones and set a one-bit pending flag per channel and
// operation for anything new. The arbiter only looks at the flags (short paths at 107 MHz).
// Priority: an SH-2 read of the draw buffer, then the display read, then draw writes. The SH-2
// read may abort a display read in progress (an async SRAM read can simply be abandoned; it is
// re-issued after); writes never do. The draw buffer comes from the VDP's FS bit (patch 0004).
//
// Pin layer: the Game Bub's, from Florin's board-proven saturn_sram_fb.sv (gamebub-saturn,
// GPL-3.0-or-later), which descends from the framework's sram_tester.sv and the 3DO sram_sec.sv.
// One word every 2 clk_ram cycles (18.6 ns at 107.386 MHz; the Saturn runs the same layer at
// 114.6 MHz, 17.5 ns), and one idle cycle whenever the bus changes direction. Every pin is driven
// from an IOB register behind a one-cycle fabric stage (p_* -> o_*), and the read data is
// captured in an IOB register (i_data):
//   take (edge t)  p_* set by the arbiter
//   t+1            address, OE/byte lanes (and write data) at the pins
//   read:  t+3     i_data samples the bus: the address has been at the pins for 2 cycles
//          t+4     FB*_DI updated (tag pipeline tg_*); the next access may be taken at t+2
//   write: WE from an ODDR, low from the middle of cycle t+1 to the middle of t+2 (one cycle),
//          so address and data are set up half a cycle before WE falls and held half a cycle
//          after it rises; the next access may be taken at t+2
// An SH-2 read that aborts a display read is taken in the display read's second cycle (t+1):
// the display read's tag is dropped and its request re-issued. Measured latencies: sim/fb_sram.
//

`default_nettype none

module fb_sram
(
	input  wire        clk_ram,
	input  wire        reset,          // clk_ram domain, active high

	// VDP framebuffer ports (clk_sys domain)
	input  wire [15:0] FB0_A,
	input  wire [15:0] FB0_DO,         // write data from the VDP
	input  wire  [1:0] FB0_WE,         // [1] = upper byte, [0] = lower byte
	input  wire        FB0_RD,
	output reg  [15:0] FB0_DI = '0,    // read data to the VDP
	input  wire [15:0] FB1_A,
	input  wire [15:0] FB1_DO,
	input  wire  [1:0] FB1_WE,
	input  wire        FB1_RD,
	output reg  [15:0] FB1_DI = '0,
	input  wire        bank,           // upper half of the SRAM instead; only for the power-up test
	input  wire        FB_FS,          // 1: FB0 is the draw buffer, FB1 is displayed
	input  wire        sys_tog,        // clk_sys-domain register that toggles every clk_sys cycle

	// Game Bub SRAM (framework SramV0, 256K x 16)
	output wire        sram_ceN,
	output wire        sram_weN,
	output wire        sram_oeN,
	output wire  [1:0] sram_writeMaskN, // [1] = upper byte, active low
	output wire [17:0] sram_address,
	input  wire [15:0] sram_dataIn,
	output wire [15:0] sram_dataOut,
	output wire        sram_dataDir     // 1: the FPGA drives the data bus
);

///////////////////////////////////////////////////////////////////////////////
// Requests from the clk_sys domain, registered on clk_ram. New-request events compare the
// incoming values with the registered ones, so a request's flag is set on the same edge that
// registers it. A held write (VDP FIFO: 6 MCLK, fill: whole step) is one request until its
// address, data or byte enables change; a held read is one request until its address changes.
wire [15:0] in_a [2];
wire [15:0] in_d [2];
wire  [1:0] in_we[2];
wire        in_rd[2];
assign in_a[0]  = FB0_A;  assign in_a[1]  = FB1_A;
assign in_d[0]  = FB0_DO; assign in_d[1]  = FB1_DO;
assign in_we[0] = FB0_WE; assign in_we[1] = FB1_WE;
assign in_rd[0] = FB0_RD; assign in_rd[1] = FB1_RD;

reg [15:0] ch_a [2];
reg [15:0] ch_d [2];
reg  [1:0] ch_we[2];
reg        ch_rd[2];
reg        fs_r;
reg        ch_bank = 0;

// Mid-edge detection: sys_tog sampled on the falling clk_ram edges (a quarter clk_sys cycle
// after each clk_sys edge, and a quarter before the next: 4.65 ns margin both ways) has changed
// since the previous rising edge exactly on the mid edges.
reg tog_n = 0, tog_p = 0;
always @(negedge clk_ram) tog_n <= sys_tog;
always @(posedge clk_ram) tog_p <= tog_n;
// Mid edges alternate, so the next edge's mid is the inverse of this one's (tog_n ^ tog_p):
// registered one edge ahead, only this flop sees the half-cycle path from tog_n.
reg mid = 0;
always @(posedge clk_ram) mid <= ~(tog_n ^ tog_p);

wire wr_evt[2], rd_evt[2];
genvar c;
generate for (c = 0; c < 2; c++) begin : evt
	assign wr_evt[c] = mid && (in_we[c] != 2'b00) &&
	                   (ch_we[c] == 2'b00 || in_we[c] != ch_we[c] || in_a[c] != ch_a[c] || in_d[c] != ch_d[c]);
	assign rd_evt[c] = mid && in_rd[c] && (in_we[c] == 2'b00) &&
	                   (!ch_rd[c] || ch_we[c] != 2'b00 || in_a[c] != ch_a[c]);
end endgenerate

always @(posedge clk_ram) if (mid) begin
	for (int i = 0; i < 2; i++) begin
		ch_a[i] <= in_a[i]; ch_d[i] <= in_d[i]; ch_we[i] <= in_we[i]; ch_rd[i] <= in_rd[i];
	end
	fs_r <= FB_FS;
	ch_bank <= bank;
end

wire draw_ch = ~fs_r;

reg wr_pend[2], rd_pend[2];

///////////////////////////////////////////////////////////////////////////////
// Pin layer (saturn_sram_fb.sv): fabric stage p_*, IOB registers o_* / i_data, WE from an ODDR.
reg [17:0] p_addr = '0;
reg [15:0] p_data = '0;
reg  [1:0] p_mask = 2'b11;
reg        p_oe_n = 1'b1, p_dir = 1'b0, p_we1 = 1'b1, p_we2 = 1'b1;
(* IOB = "TRUE" *) reg [17:0] o_addr = '0;
(* IOB = "TRUE" *) reg [15:0] o_data = '0;
(* IOB = "TRUE" *) reg  [1:0] o_mask = 2'b11;
(* IOB = "TRUE" *) reg        o_oe_n = 1'b1;
(* IOB = "TRUE" *) reg [15:0] i_data = '0;
reg o_dir = 1'b0;      // one register for all 16 output enables (not in an IOB)
always @(posedge clk_ram) begin
	o_addr <= p_addr; o_data <= p_data; o_mask <= p_mask;
	o_oe_n <= p_oe_n; o_dir  <= p_dir;  i_data <= sram_dataIn;
end
// SAME_EDGE: D1 drives the pin for the first half of the next cycle, D2 for the second half.
ODDR #(.DDR_CLK_EDGE("SAME_EDGE"), .INIT(1'b1), .SRTYPE("SYNC")) we_oddr (
	.Q(sram_weN), .C(clk_ram), .CE(1'b1), .D1(p_we1), .D2(p_we2), .R(1'b0), .S(1'b0));

assign sram_ceN        = 1'b0;
assign sram_oeN        = o_oe_n;
assign sram_writeMaskN = o_mask;
assign sram_address    = o_addr;
assign sram_dataOut    = o_data;
assign sram_dataDir    = o_dir;

///////////////////////////////////////////////////////////////////////////////
// Scheduler: one access every 2 cycles (ph = its second cycle), turnaround on direction change.
reg        ph      = 1'b0;   // second cycle of the current access
reg        cur_we  = 1'b0;   // the current access is a write
reg        cur_disp = 1'b0;  // the current access is a display read (an SH-2 read may abort it)
reg        last_we = 1'b0;   // direction of the last access
reg        turn_ok = 1'b1;   // an idle cycle has passed since the last access
reg        op_ch   = 1'b0;   // channel (framebuffer) of the current access

// Read tags: tg_*[k] belongs to the read taken k+1 edges ago; at tg_*[3] i_data holds its word.
// tg_a is only for the testbench's latency measurement (unloaded, removed by synthesis).
reg        tg_v [4];
reg        tg_ch[4];
reg [15:0] tg_a [4];
initial for (int k = 0; k < 4; k++) begin tg_v[k] = 1'b0; tg_ch[k] = 1'b0; tg_a[k] = '0; end

// Arbitration from the pending flags only: SH-2 read of the draw buffer (after any write to it
// that is still pending, so it sees the new data), then the display read, then writes.
wire dc = draw_ch;
wire pc = ~draw_ch;
wire draw_rd = rd_pend[dc] && !wr_pend[dc];
wire do_rd   = draw_rd || rd_pend[pc];
wire rd_ch   = draw_rd ? dc : pc;
wire do_wr   = wr_pend[dc] || wr_pend[pc];
wire wr_ch   = wr_pend[dc] ? dc : pc;

// A read may be taken when no access is in progress and the bus is in read direction (or has
// had its turnaround cycle), or in the second cycle of a display read when an SH-2 read aborts it.
// Writes come only after every pending read.
wire rd_abort = ph && cur_disp && (op_ch != dc) && draw_rd;
wire take_rd  = do_rd && ((!ph && (!last_we || turn_ok)) || rd_abort);
wire take_wr  = !do_rd && do_wr && !ph && (last_we || turn_ok);

always @(posedge clk_ram) begin
	// Deliver a read: i_data holds the bus as sampled at the edge after tg_*[2].
	if (tg_v[3]) begin
		if (tg_ch[3]) FB1_DI <= i_data;
		else          FB0_DI <= i_data;
	end
	for (int k = 3; k > 0; k--) begin tg_v[k] <= tg_v[k-1]; tg_ch[k] <= tg_ch[k-1]; tg_a[k] <= tg_a[k-1]; end
	tg_v[0] <= 1'b0;

	if (reset) begin
		ph      <= 1'b0;
		cur_we  <= 1'b0;
		cur_disp <= 1'b0;
		last_we <= 1'b0;
		turn_ok <= 1'b1;
		p_we1   <= 1'b1;
		p_we2   <= 1'b1;
		p_oe_n  <= 1'b1;
		p_dir   <= 1'b0;
		p_mask  <= 2'b11;
		for (int k = 0; k < 4; k++) tg_v[k] <= 1'b0;
		for (int i = 0; i < 2; i++) begin
			wr_pend[i] <= 1'b0;
			rd_pend[i] <= 1'b0;
		end
	end
	else begin
		// New requests set their flag; a withdrawn strobe clears it. Taking an access clears the
		// flag of the request taken, unless a newer request arrives on the same edge.
		for (int i = 0; i < 2; i++) begin
			if (wr_evt[i]) wr_pend[i] <= 1'b1;
			if (rd_evt[i]) rd_pend[i] <= 1'b1;
			if (mid && in_we[i] == 2'b00) wr_pend[i] <= 1'b0;
			if (mid && (!in_rd[i] || in_we[i] != 2'b00)) rd_pend[i] <= 1'b0;
		end

		if (take_rd) begin
			op_ch    <= rd_ch;
			cur_we   <= 1'b0;
			cur_disp <= (rd_ch == pc);
			last_we  <= 1'b0;
			turn_ok  <= 1'b0;
			ph       <= 1'b1;
			p_addr   <= {ch_bank, rd_ch, ch_a[rd_ch]};
			p_oe_n   <= 1'b0;
			p_mask   <= 2'b00;
			p_dir    <= 1'b0;
			p_we1    <= 1'b1;
			p_we2    <= 1'b1;
			tg_v[0]  <= 1'b1;
			tg_ch[0] <= rd_ch;
			tg_a[0]  <= ch_a[rd_ch];
			if (!rd_evt[rd_ch]) rd_pend[rd_ch] <= 1'b0;
			if (rd_abort) begin
				tg_v[1] <= 1'b0;                  // the abandoned display read delivers nothing
				if (!rd_evt[op_ch] && ch_rd[op_ch] && ch_we[op_ch] == 2'b00)
					rd_pend[op_ch] <= 1'b1;       // re-issue it later
			end
		end
		else if (take_wr) begin
			op_ch    <= wr_ch;
			cur_we   <= 1'b1;
			cur_disp <= 1'b0;
			last_we  <= 1'b1;
			turn_ok  <= 1'b0;
			ph       <= 1'b1;
			p_addr   <= {ch_bank, wr_ch, ch_a[wr_ch]};
			p_data   <= ch_d[wr_ch];
			p_mask   <= ~ch_we[wr_ch];
			p_dir    <= 1'b1;
			p_oe_n   <= 1'b1;
			p_we1    <= 1'b1;                     // WE falls in the middle of the next cycle
			p_we2    <= 1'b0;
			if (!wr_evt[wr_ch]) wr_pend[wr_ch] <= 1'b0;
		end
		else if (ph) begin
			ph <= 1'b0;
			if (cur_we) begin
				p_we1 <= 1'b0;                    // ... and rises in the middle of the one after
				p_we2 <= 1'b1;
				// A channel that reads what it just wrote must re-read.
				if (ch_rd[op_ch] && ch_we[op_ch] == 2'b00) rd_pend[op_ch] <= 1'b1;
			end
		end
		else begin
			// Idle or turnaround: nobody drives the bus, the address is held.
			p_we1   <= 1'b1;
			p_we2   <= 1'b1;
			p_oe_n  <= 1'b1;
			p_dir   <= 1'b0;
			p_mask  <= 2'b11;
			turn_ok <= 1'b1;
		end
	end
end

endmodule

`default_nettype wire
