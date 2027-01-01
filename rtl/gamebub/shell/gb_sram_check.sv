// Power-up test of the SRAM that holds the 32X framebuffers, through fb_sram's own ports and pins.
//
// It drives fb_sram as the 32X VDP does: address, data, and strobe held for 6 clocks per access, a read
// sampled at the end. Six passes over all words, 8 clocks per word (0.23 s in all):
//   0 write P, both bytes          1 read it back
//   2 write ~P to the low byte     3 read back, the high byte must still be P
//   4 write ~P to the high byte    5 read back ~P
// The byte that is not to be written gets wrong data, so a byte lane that is written anyway shows.
// P depends on the address, and addresses come in steps of a large odd number (every word once): a stuck or
// shorted address or data line shows, and most pins switch on every access.
//
// It makes one access at a time with idle cycles between: back-to-back accesses, bus turnarounds, and aborted
// reads, as in a game, are not tested, so a pass doesn't rule out a marginal chip. It overwrites all of the SRAM:
// nothing may be loaded there before it is done.
module gb_sram_check #(
	parameter BITS = 18             // log2 of the number of words tested (fewer in simulations)
) (
	input             clk,
	input             start,        // high from power-up on: test once

	output            on,           // this block owns fb_sram's ports
	output reg        done = 0,
	output reg        bad = 0,

	output reg [17:0] a = 0,
	output reg [15:0] d,
	output reg  [1:0] we = 0,
	output reg        rd = 0,
	input      [15:0] q
);

localparam [17:0] STEP = 18'h2A6D5;

function automatic [15:0] pattern(input [17:0] addr);
	pattern = addr[15:0] ^ {8{addr[17:16]}};
endfunction

reg [BITS-1:0] n = 0;
reg      [2:0] pass = 0;
reg      [2:0] cnt = 0;
reg     [15:0] q_r;
reg            compare = 0;
reg            running = 0;
reg            last = 0;        // the last word's comparison is under way
wire    [15:0] p = pattern(a);
reg     [15:0] want;

assign on = !done;

always @(posedge clk) begin
	compare <= 0;
	if (start) running <= 1;
	if (last || bad) done <= 1;      // after the last word: together with its result in bad
	if (running && !last && !done) begin
		cnt <= cnt + 1'd1;
		case (cnt)
		0: begin                        // the address was set at the end of the last access
			case (pass)
			0:       d <= p;
			2:       d <= {~p[15:8] ^ 8'h5A, ~p[7:0]};
			default: d <= {~p[15:8], ~p[7:0] ^ 8'h5A};
			endcase
			want <= (pass == 1) ? p : (pass == 3) ? {p[15:8], ~p[7:0]} : ~p;
		end
		1: begin
			we <= (pass == 0) ? 2'b11 : (pass == 2) ? 2'b01 : (pass == 4) ? 2'b10 : 2'b00;
			rd <= pass[0];
		end
		7: begin
			{we, rd} <= '0;
			q_r <= q;
			compare <= pass[0];
			a <= a + STEP;
			n <= n + 1'd1;
			if (&n) begin
				a <= 0;
				pass <= pass + 1'd1;
				if (pass == 3'd5) last <= 1;
			end
		end
		default: ;
		endcase
	end
	if (compare && q_r != want) bad <= 1;   // want changes only after this clock
end

endmodule
