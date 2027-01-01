// The cart's save memory, and its file on the SD card (files.json id 4, 64 KB). Everything runs on clk (clk_sys).
//
// Cart SRAM is in the SDRAM, on sdram.sv port 2 at 0x1800000, as on MiSTer: a 16-bit word for each byte,
// {0xFF, data}, which is also the layout of the file (0xFF in the even bytes, data in the odd ones). The 32X and the
// Genesis wait for the port's own busy.
// A serial EEPROM needs its data one clock after the address, so it has a 512 x 8 LUT RAM here (the largest chip
// that cart.sv supports). In the file it is the odd bytes from 0 on, and the rest reads 0xFF.
//
// The host has the memory while the console is in reset (con_reset) and never otherwise: gb_host opens the file
// only then, and waits for quiet, so there is nothing to arbitrate.
//
// dirty: the game has written to its save memory since the file was loaded. Without that gb_host refuses to read the
// file back, and the firmware leaves the card alone.
module gb_save (
	input             clk,
	input             reset,
	input             con_reset,          // the console's reset, as the console gets it

	// gb_host: one 32-bit word (file bytes, little-endian) per access; host_en until host_done
	input             host_en,
	input             host_we,
	input      [15:2] host_a,
	input      [31:0] host_d,
	output reg [31:0] host_q,
	output reg        host_done,
	input             open,               // a file is going to be loaded
	output reg        dirty,
	output            quiet,              // console stopped, and its last write is in the memory

	// s32x_system's cart_sram_* and cart_eeprom_* ports
	input      [14:0] sram_a,
	input       [7:0] sram_d,
	input             sram_rd,
	input             sram_wr,
	output      [7:0] sram_q,
	output            sram_busy,
	input             eeprom_sel,
	input       [9:0] eeprom_a,
	input       [7:0] eeprom_d,
	input             eeprom_we,
	output      [7:0] eeprom_q,

	// s32x_system's save_* port (sdram.sv port 2). An access is a rising edge of mem_rd or mem_wr; busy rises
	// after it and falls when it is done, with mem_q valid until the next one.
	output     [15:1] mem_a,
	output            mem_rd,
	output            mem_wr,
	output     [15:0] mem_d,
	input      [15:0] mem_q,
	input             mem_busy
);

///////////////////////////////////////////////////
// Host: two 16-bit accesses for each word

typedef enum logic [2:0] {IDLE, START, WAIT, EEPROM, NEXT, DONE} state_t;
state_t    state = IDLE;
reg        high = 0, h_rd = 0, h_wr = 0;
wire [15:1] h_a = {host_a, high};
wire [15:0] h_d = high ? {host_d[23:16], host_d[31:24]} : {host_d[7:0], host_d[15:8]};   // {even byte, odd byte}
wire        h_eeprom = (h_a[15:10] == 0);         // of the file's 32K words, the EEPROM's 512
reg  [15:0] h_q;
reg   [7:0] ee_q;

always @(posedge clk) begin
	host_done <= 0;
	case (state)
	IDLE: begin
		high <= 0;
		if (host_en && !host_done) state <= eeprom_sel ? EEPROM : START;
	end
	START: begin
		if (host_we) h_wr <= 1; else h_rd <= 1;
		if ((h_rd | h_wr) && mem_busy) state <= WAIT;
	end
	WAIT: if (!mem_busy) begin
		{h_rd, h_wr} <= '0;
		h_q <= mem_q;
		state <= NEXT;
	end
	EEPROM: begin                               // ee_q is valid in the second clock
		h_rd <= 1;
		if (h_rd) begin
			h_rd <= 0;
			h_q <= {8'hFF, h_eeprom ? ee_q : 8'hFF};
			state <= NEXT;
		end
	end
	NEXT: begin
		if (high) host_q[31:16] <= {h_q[7:0], h_q[15:8]}; else host_q[15:0] <= {h_q[7:0], h_q[15:8]};
		high <= 1;
		state <= high ? DONE : eeprom_sel ? EEPROM : START;
	end
	default: begin
		host_done <= 1;
		state <= IDLE;
	end
	endcase
	if (reset) begin
		state <= IDLE;
		{h_rd, h_wr, host_done} <= '0;
	end
end

///////////////////////////////////////////////////
// Cart SRAM

assign mem_a     = con_reset ? h_a : sram_a;
assign mem_d     = con_reset ? h_d : {8'hFF, sram_d};
assign mem_rd    = con_reset ? h_rd & !eeprom_sel : sram_rd;
assign mem_wr    = con_reset ? h_wr : sram_wr;
assign sram_q    = mem_q[7:0];
assign sram_busy = mem_busy;

///////////////////////////////////////////////////
// EEPROM

(* ram_style = "distributed" *) reg [7:0] ee[512];
initial for (int i = 0; i < 512; i++) ee[i] = 8'hFF;
wire [8:0] ee_a  = con_reset ? h_a[9:1] : eeprom_a[8:0];
wire       ee_we = con_reset ? (state == EEPROM) & host_we & h_eeprom : eeprom_we;
always @(posedge clk) begin
	if (ee_we) ee[ee_a] <= con_reset ? h_d[7:0] : eeprom_d;
	ee_q <= ee[ee_a];
end
assign eeprom_q = ee_q;

///////////////////////////////////////////////////
// Status

reg [2:0] quiet_cnt = 0;
assign quiet = &quiet_cnt;
always @(posedge clk) begin
	if (!con_reset | mem_busy) quiet_cnt <= 0;
	else if (!quiet) quiet_cnt <= quiet_cnt + 1'd1;

	if (!con_reset && (eeprom_sel ? eeprom_we : sram_wr)) dirty <= 1;
	if (open | reset) dirty <= 0;
end

endmodule
