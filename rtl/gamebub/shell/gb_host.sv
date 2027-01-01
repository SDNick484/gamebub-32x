// Game Bub host port (the framework's HostV0) for the console: commands, settings, and the ROM
// loader with its read-back check. Everything runs on clk (clk_sys).
//
// Address map (32-bit little-endian words):
//   0x00002000  write bit 0 = 1: console reset pulse
//   0x00002004  settings, see SETTINGS below (readable, the firmware changes single fields)
//   0x3xxxxxxx  cart ROM, up to 8 MB, written in address order from 0 after "file write start"
//   0x40000000  cart save, 64 KB, while its file is open (gb_save.sv)
//   0x50000000  32X BIOS: master SH-2 (2 KB) at 0, slave (1 KB) at 0x800, 68K (256 bytes) at 0x1000
//   0xF0000000  command buffer, 8 words (0xF1 and 0xF2 are the framework's own)
// Accesses anywhere else complete, and read 0.
//
// ROM check: every 16-bit word goes into a sum as it is written. After "file write end" the whole
// ROM is read back from the SDRAM and summed again. The console stays in reset until that is done
// (under a second for 8 MB), but commands are answered meanwhile: the firmware gives up on "setup
// complete" after 10 ms and on the halted status after 100 ms. rom_bad also covers words that never
// arrived: a gap in the addresses, or fewer words than the size in "file write end". The firmware
// sends whole words only, so the last 1-3 bytes of a file of another size don't count as missing.
//
// BIOS files: the firmware checks that they exist and have the right size (metadata/files.json), and they go
// straight into the console's BIOS memories, also while the ROM check is running.
//
// Save file: loaded like the others. "File read start" stops the console until the next "core run", because the
// firmware doesn't halt it before a power-off, and the file must not change while it is read. When the game hasn't
// written to its save memory it returns an error instead: the firmware (1.1.0) then doesn't open the
// file, so a game without saves leaves none, and a good one is not rewritten. Never return size 0: the firmware would
// cut the file to that. An error ends the firmware's saving, so the save must be the last file in files.json.
// A file with anything but 0xFF in an even byte is not in this core's layout (Mega Drive cores pack their saves, under
// the same name): "file write end" then returns an error, so the game doesn't start and the file stays as it is.
module gb_host (
	input             clk,
	input             reset,
	input             sdram_ready,        // SDRAM initialized

	// HostV0 memory port: enable stays high until done; done may not come in the first cycle
	input             mem_enable,
	input             mem_write,
	output            mem_done,
	input      [31:0] mem_address,
	output reg [31:0] mem_data_read,
	input      [31:0] mem_data_write,

	// HostV0 host-to-core commands
	input             cmd_request,
	output            cmd_busy,
	output            cmd_done,
	output            cmd_error,

	// s32x_system's loader port
	output reg        rom_loading,
	output reg        rom_wr,
	output reg        rom_rd,
	output     [23:0] rom_addr,
	output reg [15:0] rom_wr_data,
	input      [15:0] rom_rd_data,
	input             rom_busy,

	// s32x_system's BIOS port: big-endian words, [12] = 1 the 68K BIOS, else the SH-2 image
	output reg        bios_wr,
	output     [12:1] bios_wr_addr,
	output     [15:0] bios_wr_data,

	// gb_save's port
	output reg        save_en,            // until save_done
	output            save_we,
	output     [15:2] save_a,
	output     [31:0] save_d,
	input      [31:0] save_q,
	input             save_done,
	output reg        save_open,          // pulse: a file is going to be loaded
	input             save_dirty,         // the game has written to it
	input             save_quiet,         // the console is stopped, and its last write is done

	output            console_reset,
	output            console_off,        // not running: no picture from the console
	output reg        rom_bad,            // the ROM read back differs from what was sent
	output reg [31:0] settings
);

localparam [15:0]
	CMD_GET_STATUS       = 16'h0000,
	CMD_CORE_RUN         = 16'h0100,
	CMD_CORE_HALT        = 16'h0101,
	CMD_SETUP_COMPLETE   = 16'h0102,
	CMD_NOTIFY_FOCUS     = 16'h0200,
	CMD_FILE_WRITE_START = 16'h0300,
	CMD_FILE_WRITE_END   = 16'h0301,
	CMD_FILE_READ_START  = 16'h0302,
	CMD_FILE_READ_END    = 16'h0303;
localparam [2:0] ST_INITIALIZE = 1, ST_SETUP = 2, ST_CORE_HALT = 3, ST_CORE_RUN = 4;
localparam [31:0] ROM_FILE = 0, BIOS_FIRST = 1, BIOS_LAST = 3, SAVE_FILE = 4;   // files.json ids
localparam [31:0] SAVE_SIZE = 32'h1_0000;
localparam RESET_BITS = 12;                     // reset pulse: 4096 clocks, 76 us

///////////////////////////////////////////////////
// Memory port and ROM engine

typedef enum logic [3:0] {IDLE, DONE, ROM_START, ROM_WAIT, ROM_END, CHECK_ADD, BIOS, SAVE} state_t;
state_t    state = IDLE;
reg        high;                // second half of a 32-bit write
reg        checking = 0;        // reading the ROM back
reg [22:1] word;                // next word to write, or being read back
reg [22:1] words;               // number of words written
reg        full;                // all 8 MB written (words wrapped to 0)
reg [15:0] rd_word;
reg [31:0] sum_wr, sum_rd;
reg        short_load;
reg        load_start, load_end; // from the command block, one clock
reg        bios_loading;         // a BIOS file is open
reg        save_loading, save_reading;   // the save file is open
reg        save_foreign;                 // and not in our layout

reg [31:0] cmd_buf[8];
initial for (int i = 0; i < 8; i++) cmd_buf[i] = 0;
reg        result_wr;
reg [31:0] result;
reg  [2:0] status;

assign mem_done = (state == DONE);
assign rom_addr = {1'b0, word, 1'b0};

wire sel_rom  = (mem_address[31:28] == 4'h3);
wire sel_bios = (mem_address[31:13] == 19'(32'h5000_0000 >> 13));
wire sel_save = (mem_address[31:16] == 16'h4000);
wire sel_cmd  = (mem_address[31:5] == 27'(32'hF000_0000 >> 5));
wire sel_rst  = (mem_address == 32'h0000_2000);
wire sel_set  = (mem_address == 32'h0000_2004);
wire in_order = (mem_address[27:0] == {5'd0, words, 1'b0} && !full);

assign bios_wr_addr = {mem_address[12:2], high};
assign bios_wr_data = high ? {mem_data_write[23:16], mem_data_write[31:24]} : {mem_data_write[7:0], mem_data_write[15:8]};

assign save_we = mem_write;
assign save_a  = mem_address[15:2];
assign save_d  = mem_data_write;

// Each word is rotated by its place in the line of 16, so that words that come back in each
// other's place (a read one clock early or late) change the sum too.
function automatic [31:0] term(input [15:0] d, input [3:0] n);
	logic [63:0] t;
	t = {32'd0, 16'd0, d} << {n, 1'b1};
	term = t[31:0] | t[63:32];
endfunction

reg [RESET_BITS-1:0] reset_cnt = '1;

always @(posedge clk) begin
	if (reset_cnt != 0) reset_cnt <= reset_cnt - 1'd1;
	if (result_wr) cmd_buf[0] <= result;

	case (state)
	IDLE: begin
		high <= 0;
		if (load_start) begin
			rom_loading <= 1;
			{checking, rom_bad, short_load, full} <= '0;
			{word, words} <= '0;
			{sum_wr, sum_rd} <= '0;
		end
		else if (load_end) begin
			rom_loading <= 0;
			checking <= (words != 0) || full;
			word <= 0;
			rom_bad <= short_load || (cmd_buf[2] != 0 && {8'd0, full, words, 1'b0} < {cmd_buf[2][31:2], 2'b00});
		end
		else if (mem_enable) begin
			state <= DONE;
			mem_data_read <= sel_cmd ? cmd_buf[mem_address[4:2]] : sel_set ? settings : 32'd0;
			if (sel_save && (mem_write ? save_loading : save_reading)) begin
				save_en <= 1;
				state <= SAVE;
				if (mem_write && !(&mem_data_write[7:0] && &mem_data_write[23:16])) save_foreign <= 1;
			end
			if (mem_write) begin
				if (sel_cmd) cmd_buf[mem_address[4:2]] <= mem_data_write;
				if (sel_set) settings <= mem_data_write;
				if (sel_bios && bios_loading) begin
					bios_wr <= 1;
					state <= BIOS;
				end
				if (sel_rst && mem_data_write[0]) reset_cnt <= '1;
				if (sel_rom && rom_loading) begin
					if (in_order) begin
						word <= words;
						state <= ROM_START;
					end
					else short_load <= 1;
				end
			end
		end
		else if (checking) state <= ROM_START;
	end

	// One 16-bit access: a rising edge on rom_wr or rom_rd; rom_busy rises after it and falls at
	// the end of the access. The strobe is low for at least a clock in between.
	ROM_START: begin
		rom_wr_data <= high ? mem_data_write[31:16] : mem_data_write[15:0];
		if (checking) rom_rd <= 1; else rom_wr <= 1;
		if (rom_wr | rom_rd) if (rom_busy) state <= ROM_WAIT;
	end
	ROM_WAIT: if (!rom_busy) begin
		{rom_wr, rom_rd} <= '0;
		rd_word <= checking ? rom_rd_data : rom_wr_data;
		state <= ROM_END;
	end
	ROM_END: begin
		if (checking) sum_rd <= sum_rd + term(rd_word, word[4:1]);
		else          sum_wr <= sum_wr + term(rd_word, word[4:1]);
		word <= word + 1'd1;
		if (checking) state <= CHECK_ADD;
		else begin
			words <= word + 1'd1;
			if (&word) full <= 1;
			high <= 1;
			state <= high ? DONE : ROM_START;
		end
	end
	CHECK_ADD: begin
		if (word == words) begin
			checking <= 0;
			if (sum_rd != sum_wr) rom_bad <= 1;
		end
		state <= IDLE;                  // host accesses get in between two words
	end
	BIOS: begin                             // the two halves, a clock each
		high <= 1;
		if (high) begin
			bios_wr <= 0;
			state <= DONE;
		end
	end
	SAVE: if (save_done) begin
		save_en <= 0;
		mem_data_read <= save_q;
		state <= DONE;
	end
	DONE: state <= IDLE;
	default: state <= IDLE;
	endcase

	if (save_open) save_foreign <= 0;
	if (reset) begin
		state <= IDLE;
		{rom_loading, rom_wr, rom_rd, bios_wr, save_foreign, save_en, checking, rom_bad, short_load, full} <= '0;
		{word, words} <= '0;
		settings <= 0;
		reset_cnt <= '1;
	end
end

///////////////////////////////////////////////////
// Commands

typedef enum logic [2:0] {C_IDLE, C_WAIT, C_STOP, C_DONE, C_ERROR} cmd_state_t;
cmd_state_t cmd_state = C_IDLE;
reg setup_done = 0, running = 0;
reg stopped = 0;                        // by "file read start", until the next run

always_comb begin
	if      (!sdram_ready) status = ST_INITIALIZE;
	else if (!setup_done)  status = ST_SETUP;
	else if (!running)     status = ST_CORE_HALT;
	else                   status = ST_CORE_RUN;
end

assign cmd_busy  = (cmd_state == C_WAIT) || (cmd_state == C_STOP);
assign cmd_done  = (cmd_state == C_DONE) || (cmd_state == C_ERROR);
assign cmd_error = (cmd_state == C_ERROR);

wire [15:0] cmd = cmd_buf[0][15:0];
wire        file_rom  = (cmd_buf[1] == ROM_FILE);
wire        file_save = (cmd_buf[1] == SAVE_FILE);
wire        file_bios = (cmd_buf[1] >= BIOS_FIRST && cmd_buf[1] <= BIOS_LAST);

always @(posedge clk) begin
	result_wr <= 0;
	save_open <= 0;
	case (cmd_state)
	C_IDLE: if (cmd_request) begin
		cmd_state <= C_DONE;
		case (cmd)
		CMD_GET_STATUS:     begin result <= {29'd0, status}; result_wr <= 1; end
		CMD_SETUP_COMPLETE: if (sdram_ready) setup_done <= 1; else cmd_state <= C_ERROR;
		CMD_CORE_RUN:       if (setup_done)  {running, stopped, save_loading, save_reading} <= 4'b1000; else cmd_state <= C_ERROR;
		CMD_CORE_HALT:      running <= 0;
		CMD_NOTIFY_FOCUS:   ;             // the game goes on behind the menu
		CMD_FILE_WRITE_START, CMD_FILE_WRITE_END:
			if (file_bios && !running) bios_loading <= (cmd == CMD_FILE_WRITE_START);
			else if (file_save && !running) begin
				save_loading <= (cmd == CMD_FILE_WRITE_START);
				save_open    <= (cmd == CMD_FILE_WRITE_START);
				if (cmd == CMD_FILE_WRITE_END && save_foreign) cmd_state <= C_ERROR;
			end
			else if (!file_rom || !sdram_ready) cmd_state <= C_ERROR;
			else begin
				load_start <= (cmd == CMD_FILE_WRITE_START);
				load_end   <= (cmd == CMD_FILE_WRITE_END) && rom_loading;
				cmd_state  <= C_WAIT;
			end
		CMD_FILE_READ_START:
			if (file_save) begin
				{stopped, save_loading} <= 2'b10;
				cmd_state <= C_STOP;
			end
			else cmd_state <= C_ERROR;
		CMD_FILE_READ_END:
			if (file_save) save_reading <= 0; else cmd_state <= C_ERROR;
		default:            cmd_state <= C_ERROR;
		endcase
	end
	C_WAIT: if (state == IDLE || !(load_start | load_end)) begin   // taken by the ROM engine
		{load_start, load_end} <= '0;
		cmd_state <= C_DONE;
	end
	C_STOP: if (save_quiet) begin
		save_reading <= save_dirty;
		result       <= SAVE_SIZE;
		result_wr    <= save_dirty;
		cmd_state    <= save_dirty ? C_DONE : C_ERROR;
	end
	default: if (!cmd_request) cmd_state <= C_IDLE;
	endcase

	if (reset) begin
		cmd_state <= C_IDLE;
		{setup_done, running, stopped, load_start, load_end, bios_loading} <= '0;
		{save_loading, save_reading, save_open, result_wr} <= '0;
	end
end

assign console_off   = !running | stopped | rom_loading | checking | load_end | rom_bad;
assign console_reset = console_off | (reset_cnt != 0);

endmodule
