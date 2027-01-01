// Console video to the framework's VideoV0: always 320 x 224, without a line memory.
//
// The framework writes one pixel per data_enable clock, at any rate. It goes to the next line on the
// rising edge of hblank, and to the first pixel of a new frame while vblank is high (whose rising edge
// also shows the finished frame). So this block makes its own hblank and vblank, and fills narrower
// lines with black, one pixel per clock, during the console's horizontal blanking:
//
//   console line    _____256 dots_____/------ hblank -----------------\____
//   data_enable     | | | | | | | | |  ||||32      ||||32 (next line)   | | |
//   hblank out      ______________________/-\______________________________
//
// The console's vblank changes 16 dots before the end of a line, so it is looked at only once per
// line, in the middle of horizontal blanking, for the line that follows. The width of the previous line
// decides the left border. After a change of width in mid-frame the first line can be off center, but
// it still has 320 pixels.
//
// With the 32X on, hblank comes from its VDP, which holds it high through the whole vertical blanking: there is
// no edge before the first visible line. There the end of vblank, still inside hblank, takes its place.
//
// While the console is off, frames of one color take the place of its picture: black, red for a bad ROM, or
// magenta for a bad SRAM.
module gb_video (
	input            clk,

	input            ce_pix,
	input            hblank,
	input            vblank,
	input            v30,           // 240-line mode: show the middle 224
	input      [7:0] r, g, b,

	input            console_off,
	input            red, blue,     // with console_off: the color

	output reg [4:0] vid_r, vid_g, vid_b,
	output reg       vid_de,
	output reg       vid_hblank,
	output reg       vid_vblank
);

localparam [8:0] WIDTH = 320;
localparam [7:0] HEIGHT = 224;

// Stand-in timing with NTSC's rates: 262 lines of 3420 clocks, 320 dots of 8 clocks
reg [11:0] hc = 0;
reg  [8:0] vc = 0;
always @(posedge clk) begin
	hc <= hc + 1'd1;
	if (hc == 12'd3419) hc <= 0;
	if (hc == 12'd2559) vc <= (vc == 9'd261) ? 9'd0 : vc + 1'd1;   // with the start of hblank
end

reg       s_ce, s_hb = 1, s_vb = 1, s_v30;
reg [4:0] s_r, s_g, s_b;
always @(posedge clk) begin
	if (console_off) begin
		s_ce  <= (hc[2:0] == 3'd0);
		s_hb  <= (hc >= 12'd2560);
		s_vb  <= (vc >= 9'd224);
		s_v30 <= 0;
		{s_r, s_g, s_b} <= {{5{red}}, 5'd0, {5{blue}}};
	end
	else begin
		s_ce  <= ce_pix;
		s_hb  <= hblank;
		s_vb  <= vblank;
		s_v30 <= v30;
		{s_r, s_g, s_b} <= {r[7:3], g[7:3], b[7:3]};
	end
end

typedef enum logic [2:0] {LINE, FILL, SYNC, NEXT, LEFT} state_t;
state_t   state = NEXT;
reg [8:0] x = 0;            // pixels written in this line
reg [8:0] dots = 0;         // the console's, in this line
reg       narrow = 0;       // the last line was 256 dots or fewer
reg [7:0] skip = 0;         // lines still to skip at the top (240-line mode)
reg [7:0] y = 0;            // lines written
reg       line_on = 0;
reg [5:0] cnt = 0;
reg       hb_d = 1, vb_d = 1;

always @(posedge clk) begin
	vid_de <= 0;
	{vid_r, vid_g, vid_b} <= '0;
	if (vid_de) x <= x + 1'd1;
	cnt <= cnt + 1'd1;
	hb_d <= s_hb;
	vb_d <= s_vb;

	case (state)
	LINE: begin
		if (s_ce && !s_hb) begin
			if (!(&dots)) dots <= dots + 1'd1;
			if (line_on && x + 9'(vid_de) < WIDTH) begin
				vid_de <= 1;
				{vid_r, vid_g, vid_b} <= {s_r, s_g, s_b};
			end
		end
		if (s_hb && (!hb_d || (vb_d && !s_vb))) state <= FILL;
	end
	FILL: begin                                     // black up to 320
		if (line_on && x + 9'(vid_de) < WIDTH) vid_de <= 1;
		else if (!vid_de) begin
			if (dots != 0) narrow <= (dots <= 9'd256);     // keep it through a vertical blanking without dots
			if (line_on) y <= y + 1'd1;
			vid_hblank <= line_on;
			cnt <= 0;
			state <= SYNC;
		end
	end
	SYNC: if (cnt[5]) begin                          // hblank for 32 clocks
		vid_hblank <= 0;
		x <= 0;
		dots <= 0;
		state <= NEXT;
	end
	NEXT: begin                                     // what is the next line?
		cnt <= 0;
		if (s_vb) begin
			vid_vblank <= 1;
			line_on <= 0;
			y <= 0;
			skip <= 8'd8;
			state <= LINE;
		end
		else if (y == 0 && s_v30 && skip != 0) begin
			skip <= skip - 1'd1;
			state <= LINE;
		end
		else if (y == HEIGHT) begin                 // end of the picture
			vid_vblank <= 1;
			line_on <= 0;
			state <= LINE;
		end
		else begin
			vid_vblank <= 0;
			line_on <= 1;
			state <= narrow ? LEFT : LINE;
		end
	end
	LEFT: begin
		vid_de <= (cnt < 6'd32);
		if (cnt == 6'd33) state <= LINE;
	end
	default: state <= NEXT;
	endcase
end

initial {vid_de, vid_hblank, vid_vblank, vid_r, vid_g, vid_b} = {3'b001, 15'd0};

endmodule
