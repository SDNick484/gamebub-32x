// The serial EEPROM carts: upstream's cart.sv and EEPROM model against the data sheets' bus protocol, through the
// cartridge's pins as the 68K drives them, for each wiring and chip size that the core supports. Every byte
// must be acknowledged, every read must return the model's data, and the memory must hold nothing but
// what was written.
`timescale 1ns/1ps

module tb_eeprom;
reg clk = 0; always #9.312 clk = ~clk;
reg rst_n = 0; reg [3:0] map = 0;
reg [23:1] va = 0; reg [15:0] vdi = 0; wire [15:0] vdo;
reg ce0_n = 1, lwr_n = 1, uwr_n = 1, cas0_n = 1;
wire [9:0] ee_a; wire [7:0] ee_d; wire ee_we; reg [7:0] ee_q;
reg [7:0] mem [0:1023];
always @(posedge clk) begin if (ee_we) mem[ee_a] <= ee_d; ee_q <= mem[ee_a]; end

CART cart (
	.CLK(clk), .RST_N(rst_n), .VCLK(1'b0), .VA(va), .VDI(vdi), .VDO(vdo), .AS_N(ce0_n), .DTACK_N(),
	.LWR_N(lwr_n), .UWR_N(uwr_n), .CE0_N(ce0_n), .CAS0_N(cas0_n), .CAS2_N(1'b1), .ASEL_N(1'b1), .TIME_N(1'b1),
	.ROM_A(), .ROM_DI(16'hBEEF), .ROM_DO(), .ROM_RD(), .ROM_WRL(), .ROM_WRH(),
	.SRAM_A(), .SRAM_DI(8'hFF), .SRAM_DO(), .SRAM_RD(), .SRAM_WR(),
	.rom_sz(24'h400000), .s32x(1'b1), .eeprom_map(map), .noram_quirk(1'b0), .realtec_map(1'b0), .sf_map(3'd0),
	.EEPROM_A(ee_a), .EEPROM_D(ee_d), .EEPROM_WE(ee_we), .EEPROM_Q(ee_q)
);

int errors = 0, n_bytes = 0;
`define CHECK(c, msg) if (!(c)) begin errors++; if (errors < 15) $display("%t map %b FAILED: %s", $realtime, map, msg); end

// Bus cycles at 0x200000, or at 0x900000 as the 32X's bank 2 shows it to the cart: VA[23:22] stay the 68K's, and the
// 68K's strobes come through before IF.sv selects the cart
bit bank, upper;                                            // upper: 1 MB higher
task automatic bus(input bit w, u, l, input [15:0] d, output [15:0] q);
	va <= (bank ? 23'(24'hA00000 >> 1) : 23'(24'h200000 >> 1)) | {3'b000, upper, 19'd0}; vdi <= d; ce0_n <= bank; if (!w) cas0_n <= 0;
	if (bank && w) {uwr_n, lwr_n} <= {!u, !l};
	repeat (5) @(posedge clk); ce0_n <= 0; if (w) {uwr_n, lwr_n} <= {!u, !l};
	repeat (10) @(posedge clk); q = vdo; {uwr_n, lwr_n, cas0_n} <= '1; @(posedge clk); ce0_n <= 1;
	va <= $urandom; vdi <= $urandom; repeat ($urandom_range(2, 12)) @(posedge clk);
endtask
logic [15:0] dummy;
bit scl = 1, sda = 1;
task automatic pins();
	case (map)
		4'b0001: bus(1, 0, 1, {8'h00, sda, scl, 6'h00}, dummy);
		4'b0010, 4'b0011: bus(1, 0, 1, {14'h0000, scl, sda}, dummy);
		default: begin bus(1, 0, 1, {15'h0000, sda}, dummy); bus(1, 1, 0, {7'h00, scl, 8'h00}, dummy); end
	endcase
endtask
task automatic S(input bit c, d); scl = c; sda = d; pins(); endtask
task automatic start(); S(0, sda); S(0, 1); S(1, 1); S(1, 0); S(0, 0); endtask      // also a repeated one
task automatic stop();  S(0, 0); S(1, 0); S(1, 1); endtask
task automatic send(input [7:0] b, input string what);
	for (int i = 7; i >= 0; i--) begin S(0, b[i]); S(1, b[i]); S(0, b[i]); end
	S(0, 1); S(1, 1); bus(0, 0, 0, 0, dummy); `CHECK(!dummy[0], {"no acknowledge: ", what}) S(0, 1);
endtask
task automatic recv(output [7:0] b, input bit more);
	S(0, 1);
	for (int i = 7; i >= 0; i--) begin S(1, 1); bus(0, 0, 0, 0, dummy); b[i] = dummy[0]; S(0, 1); end
	S(0, !more); S(1, !more); S(0, !more);
endtask

reg [7:0] model [0:1023];
int size, n, a; bit small_chip; logic [7:0] b;
task automatic address(input int a); if (small_chip) return; send({4'hA, 2'b00, a[8], 1'b0}, "device"); send(a[7:0], "address"); endtask
task automatic write_page(input int a, n);                 // n bytes inside one 4-byte page (the smallest chip's)
	start(); if (small_chip) send({a[6:0], 1'b0}, "address"); else address(a);
	for (int i = 0; i < n; i++) begin b = $urandom; send(b, "data"); model[a + i] = b; n_bytes++; end
	stop();
endtask
typedef enum {REPEATED_START, STOP_START, CURRENT} seq_t;
task automatic read(input int a, n, input seq_t seq);
	if (small_chip) begin start(); send({a[6:0], 1'b1}, "address"); end
	else begin
		if (seq != CURRENT) begin start(); address(a); if (seq == STOP_START) stop(); end
		start(); send({4'hA, 2'b00, a[8], 1'b1}, "device, read");
	end
	for (int i = 0; i < n; i++) begin
		recv(b, i < n - 1); n_bytes++;
		`CHECK(b === model[(a + i) % size], $sformatf("%s: byte %03h: %02h, expected %02h", seq.name(), (a + i) % size, b, model[(a + i) % size]))
	end
	stop();
endtask
task automatic run(input [3:0] m, input int sz, input bit through_bank);
	int err0 = errors, stray = 0;
	map = m; size = sz; small_chip = (sz == 128); bank = 0; {scl, sda} = '1;
	rst_n = 0; repeat (10) @(posedge clk); rst_n = 1; repeat (10) @(posedge clk);
	foreach (mem[i]) begin b = $urandom; mem[i] = b; model[i] = b; end
	bank = through_bank;
	if (m[3]) bus(1, 1, 1, 16'h0000, dummy);                  // the EEPROM instead of the ROM
	S(1, 1);
	repeat (40) begin
		n = $urandom_range(1, 4); a = $urandom_range(0, size - 1) & ~3; if ($urandom_range(0, 1)) write_page(a + 4 - n, n); else write_page(a, n);
		if ($urandom_range(0, 3) == 0) begin S(0, 1); S(1, 1); S(1, 0); S(1, 1); S(0, 1); S(1, 1); S(0, 1); end   // a start and a stop with no clock, then idle clocks
		a = $urandom_range(0, size - 1); n = $urandom_range(1, 6);
		read(a, n, seq_t'($urandom_range(0, 1)));
		if (!small_chip && (a + n) % size / 256 == a / 256) read((a + n) % size, 2, CURRENT);   // goes on where the last read ended
	end
	// The carts with a ROM over the EEPROM's address have it only in the first of the two megabytes: a 4 MB ROM goes on above
	if (m[3]) begin
		S(0, 0); upper = 1;
		bus(0, 0, 0, 0, dummy); `CHECK(dummy == 16'hBEEF, "ROM at 0x300000 while the EEPROM is selected")
		bus(1, 0, 1, 16'h0001, dummy); bus(1, 1, 0, 16'h0100, dummy);  `CHECK({cart.EEPROM_SCL, cart.EEPROM_SDAI} == 0, "no EEPROM write at 0x300000")
		upper = 0; S(1, 0); S(1, 1);
		bus(1, 1, 1, 16'h0001, dummy); bus(0, 0, 0, 0, dummy); `CHECK(dummy == 16'hBEEF, "ROM back at 0x200000")
	end
	foreach (mem[i]) if (mem[i] !== model[i]) stray++;
	`CHECK(stray == 0, $sformatf("%0d bytes of the memory are wrong", stray))
	$display("map %b, %0d bytes, %s: %0d errors", m, sz, through_bank ? "32X bank" : "direct", errors - err0);
endtask
initial begin
	for (int k = 0; k < 2; k++) begin
		run(4'b0001, 128, k); run(4'b0010, 128, k); run(4'b0011, 256, k); run(4'b1011, 256, k); run(4'b1111, 512, k);
	end
	$display("%0d bytes, %0d errors", n_bytes, errors);
	if (errors == 0) $display("PASS"); else $display("FAIL");
	$finish;
end
initial begin #2s; $display("HANG"); $display("FAIL"); $finish; end
endmodule
