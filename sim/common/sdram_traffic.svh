// Random traffic on sdram.sv's four ports with a scoreboard: byte writes, single reads and port-0 line
// reads, 256 words per port (its own bank). Included by a bench that has clk_sys and the DUT on these nets.
reg  [24:1] addr [4]; reg [3:0] rd = 0; reg [1:0] wr [4]; reg [15:0] din [4]; reg line0 = 0;
wire [15:0] dout [4]; wire [3:0] busy; wire [127:0] dline;
int n_rd = 0, n_wr = 0, n_line = 0, bad = 0;
realtime lat_min = 1ms;
bit [3:0] port_done = 0;
bit go = 0;

task automatic port_run(input int p, input int count);
	logic [15:0] sb [256];
	bit [7:0] a; realtime t0; int kind;
	wr[p] = 0; addr[p] = 0; din[p] = 0;
	wait (go);
	for (int i = 0; i < count; i++) begin
		repeat ($urandom_range(1, 6)) @(posedge clk_sys);
		a = $urandom_range(0, 255);
		kind = $urandom_range(0, 3);
		if (i < 256) begin kind = 0; a = i; end                    // fill first
		if (p == 0 && kind == 3) a[2:0] = 0;
		// sdram.sv: bank [24:23], column [22:14] (a line read is the 8 columns [16:14]), row [13:1]
		addr[p] <= {2'(p), 4'b0, a[7:6], a[2:0], 10'h155, a[5:3]};
		din[p]  <= $urandom;
		t0 = $realtime;
		if (kind <= 1) begin
			automatic bit [1:0] be = (i < 256) ? 2'b11 : $urandom_range(1, 3);
			wr[p] <= be;
			@(posedge clk_sys);
			if (be[1]) sb[a][15:8] = din[p][15:8];
			if (be[0]) sb[a][7:0]  = din[p][7:0];
			n_wr++;
		end else begin
			rd[p] <= 1; if (p == 0) line0 <= (kind == 3);
			@(posedge clk_sys);
		end
		while (!busy[p]) @(posedge clk_sys);
		while (busy[p]) @(posedge clk_sys);
		if (rd[p]) begin
			if ($realtime - t0 < lat_min) lat_min = $realtime - t0;
			n_rd++;
			if (dout[p] !== sb[a]) begin bad++; if (bad < 10) $display("%t port %0d read %03h: %04h, expected %04h", $realtime, p, a, dout[p], sb[a]); end
		end
		if (p == 0 && line0) begin
			n_line++;
			for (int k = 0; k < 8; k++) if (dline[127 - 16*k -: 16] !== sb[a + k]) begin
				bad++; if (bad < 10) $display("%t line %02h word %0d: %04h, expected %04h", $realtime, a, k, dline[127 - 16*k -: 16], sb[a + k]);
			end
		end
		rd[p] <= 0; wr[p] <= 0; if (p == 0) line0 <= 0;
	end
	port_done[p] = 1;
endtask
initial port_run(0, 3000);
initial port_run(1, 3000);
initial port_run(2, 3000);
initial port_run(3, 3000);
