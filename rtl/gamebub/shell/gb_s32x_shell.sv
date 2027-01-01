// The core as the Game Bub framework sees it: its interfaces (ClocksV0, HostV0, VideoV0, AudioV0,
// InputExtendedV0, SdramV0, and SramV0 without GENESIS_ONLY) around s32x_system. Port names are the
// ones Chisel gives chisel/src/S32xCore.scala.
//
// The console starts once the ROM has been read back from the SDRAM (gb_host) and the SRAM has passed its
// test (gb_sram_check); a solid red or magenta screen means that one of them failed.
// GENESIS_ONLY: the Genesis alone, without the 32X and its SRAM, for debugging.
//
// Settings register (0x2004): [1:0] region (0 auto, 1 US, 2 Japan, 3 Europe; applied at reset),
// [2] 3-button pads, [3] button layout, [4] YM3438 FM chip, [6:5] audio filter (0 Model 1, 1 Model 2,
// 2 minimal, 3 none).
module gb_s32x_shell #(
	parameter SRAM_CHECK_BITS = 18            // simulations test fewer words
) (
	input  logic        clock,                 // clocks_clockOutSystem, back from the board top
	input  logic        reset,                 // high until the MMCM has locked

	input  logic        clocks_clockIn50M,
	output logic        clocks_clockOutSystem,
	output logic        clocks_clockOutDisplay,
	output logic        clocks_clockOutSpi,
	output logic        clocks_locked,

	output logic  [4:0] video_data_r,
	output logic  [4:0] video_data_g,
	output logic  [4:0] video_data_b,
	output logic        video_dataEnable,
	output logic        video_vblank,
	output logic        video_hblank,

	output logic signed [15:0] audio_left,
	output logic signed [15:0] audio_right,

	input  logic        host_mem_enable,
	input  logic        host_mem_write,
	output logic        host_mem_done,
	input  logic [31:0] host_mem_address,
	output logic [31:0] host_mem_dataRead,
	input  logic [31:0] host_mem_dataWrite,
	input  logic        host_commandHost_request,
	output logic        host_commandHost_busy,
	output logic        host_commandHost_done,
	output logic        host_commandHost_error,
	output logic        host_commandCore_request,
	input  logic        host_commandCore_busy,
	input  logic        host_commandCore_done,
	input  logic        host_commandCore_error,

`define GB_SLOT(n) \
	input  logic        input_slots_``n``_active, \
	input  logic  [3:0] input_slots_``n``_deviceType, \
	input  logic        input_slots_``n``_buttons_a, input_slots_``n``_buttons_b, \
	input  logic        input_slots_``n``_buttons_x, input_slots_``n``_buttons_y, \
	input  logic        input_slots_``n``_buttons_up, input_slots_``n``_buttons_down, \
	input  logic        input_slots_``n``_buttons_left, input_slots_``n``_buttons_right, \
	input  logic        input_slots_``n``_buttons_l1, input_slots_``n``_buttons_r1, \
	input  logic        input_slots_``n``_buttons_l2, input_slots_``n``_buttons_r2, \
	input  logic        input_slots_``n``_buttons_l3, input_slots_``n``_buttons_r3, \
	input  logic        input_slots_``n``_buttons_start, input_slots_``n``_buttons_select, \
	input  logic signed [7:0] input_slots_``n``_analog_leftX, input_slots_``n``_analog_leftY, \
	input  logic signed [7:0] input_slots_``n``_analog_rightX, input_slots_``n``_analog_rightY, \
	input  logic  [7:0] input_slots_``n``_analog_leftTrigger, input_slots_``n``_analog_rightTrigger,
	`GB_SLOT(0)
	`GB_SLOT(1)

`ifndef GENESIS_ONLY
	output logic        sram_ceN,
	output logic        sram_weN,
	output logic        sram_oeN,
	output logic  [1:0] sram_writeMaskN,
	output logic [17:0] sram_address,
	input  logic [15:0] sram_dataIn,
	output logic [15:0] sram_dataOut,
	output logic        sram_dataDir,
`endif

	output logic        sdram_clock,
	output logic        sdram_cke,
	output logic        sdram_cs,
	output logic        sdram_ras,
	output logic        sdram_cas,
	output logic        sdram_we,
	output logic  [1:0] sdram_dqm,
	output logic  [1:0] sdram_bank,
	output logic [12:0] sdram_address,
	input  logic [15:0] sdram_dataIn,
	output logic [15:0] sdram_dataOut,
	output logic        sdram_dataDir
);

///////////////////////////////////////////////////
// Clocks and power-up

wire clk_sys, clk_ram, clk_sdram;
gb_clocks clocks (
	.clk_50m(clocks_clockIn50M), .clk_sys(clk_sys), .clk_ram(clk_ram), .clk_sdram(clk_sdram),
	.clk_display(clocks_clockOutDisplay), .clk_spi(clocks_clockOutSpi), .locked(clocks_locked)
);
assign clocks_clockOutSystem = clk_sys;

// The SDRAM wants 200 us of clock with no commands before its setup. sdram.sv has no wait of its own:
// it starts the setup (3 us, patch 0015) when sdram_on rises, at 229 us. Ready at 305 us.
reg [13:0] power_cnt = 0;
reg        sdram_on = 0, sdram_ready = 0;
always @(posedge clk_sys) begin
	if (!sdram_ready) power_cnt <= power_cnt + 1'd1;
	if (power_cnt == 14'd12288) sdram_on <= 1;
	if (&power_cnt) sdram_ready <= 1;
	if (reset) begin
		power_cnt <= 0;
		{sdram_on, sdram_ready} <= '0;
	end
end

///////////////////////////////////////////////////
// Host

wire        rom_loading, rom_wr, rom_rd, rom_busy, rom_bad, console_reset, console_off;
wire [23:0] rom_addr;
wire [15:0] rom_wr_data, rom_rd_data;
wire [31:0] settings;
wire        bios_wr;
wire [12:1] bios_wr_addr;
wire [15:0] bios_wr_data;

wire        save_en, save_we, save_done, save_open, save_dirty, save_quiet;
wire [15:2] save_a;
wire [31:0] save_d, save_q;

gb_host host (
	.clk(clk_sys), .reset(reset), .sdram_ready(sdram_ready),
	.mem_enable(host_mem_enable), .mem_write(host_mem_write), .mem_done(host_mem_done),
	.mem_address(host_mem_address), .mem_data_read(host_mem_dataRead), .mem_data_write(host_mem_dataWrite),
	.cmd_request(host_commandHost_request), .cmd_busy(host_commandHost_busy),
	.cmd_done(host_commandHost_done), .cmd_error(host_commandHost_error),
	.rom_loading(rom_loading), .rom_wr(rom_wr), .rom_rd(rom_rd), .rom_addr(rom_addr),
	.rom_wr_data(rom_wr_data), .rom_rd_data(rom_rd_data), .rom_busy(rom_busy),
	.bios_wr(bios_wr), .bios_wr_addr(bios_wr_addr), .bios_wr_data(bios_wr_data),
	.save_en(save_en), .save_we(save_we), .save_a(save_a), .save_d(save_d), .save_q(save_q), .save_done(save_done),
	.save_open(save_open), .save_dirty(save_dirty), .save_quiet(save_quiet),
	.console_reset(console_reset), .console_off(console_off), .rom_bad(rom_bad), .settings(settings)
);
assign host_commandCore_request = 1'b0;

// The SRAM test runs once after power-up, while the firmware loads the files
wire        fbt_on, fbt_rd, sram_done, sram_bad;
wire [17:0] fbt_a;
wire [15:0] fbt_d, fbt_q;
wire  [1:0] fbt_we;
`ifdef GENESIS_ONLY
assign {fbt_on, fbt_rd, fbt_a, fbt_d, fbt_we, sram_bad} = '0;
assign sram_done = 1'b1;
`else
gb_sram_check #(.BITS(SRAM_CHECK_BITS)) sram_check (
	.clk(clk_sys), .start(sdram_on), .on(fbt_on), .done(sram_done), .bad(sram_bad),
	.a(fbt_a), .d(fbt_d), .we(fbt_we), .rd(fbt_rd), .q(fbt_q)
);
`endif

reg con_reset = 1, con_off = 1, con_red = 0, con_blue = 0;
always @(posedge clk_sys) begin
	con_reset <= console_reset | !sram_done | sram_bad;
	con_off   <= console_off | !sram_done | sram_bad;
	con_red   <= rom_bad | sram_bad;
	con_blue  <= sram_bad & !rom_bad;
end

///////////////////////////////////////////////////
// Cart saves

wire [14:0] cart_sram_a;
wire  [7:0] cart_sram_d, cart_sram_q, cart_eeprom_d, cart_eeprom_q;
wire        cart_sram_rd, cart_sram_wr, cart_sram_busy, cart_eeprom_sel, cart_eeprom_we;
wire  [9:0] cart_eeprom_a;
wire [15:1] save_mem_a;
wire        save_mem_rd, save_mem_wr, save_mem_busy;
wire [15:0] save_mem_d, save_mem_q;

gb_save save (
	.clk(clk_sys), .reset(reset), .con_reset(con_reset),
	.host_en(save_en), .host_we(save_we), .host_a(save_a), .host_d(save_d), .host_q(save_q), .host_done(save_done),
	.open(save_open), .dirty(save_dirty), .quiet(save_quiet),
	.sram_a(cart_sram_a), .sram_d(cart_sram_d), .sram_rd(cart_sram_rd), .sram_wr(cart_sram_wr),
	.sram_q(cart_sram_q), .sram_busy(cart_sram_busy),
	.eeprom_sel(cart_eeprom_sel), .eeprom_a(cart_eeprom_a), .eeprom_d(cart_eeprom_d), .eeprom_we(cart_eeprom_we),
	.eeprom_q(cart_eeprom_q),
	.mem_a(save_mem_a), .mem_rd(save_mem_rd), .mem_wr(save_mem_wr), .mem_d(save_mem_d), .mem_q(save_mem_q),
	.mem_busy(save_mem_busy)
);

///////////////////////////////////////////////////
// Pads

wire [11:0] joy[2];
`define GB_PAD(n) \
	gb_input pad``n ( \
		.clk(clk_sys), .layout(settings[3]), .active(input_slots_``n``_active), \
		.a(input_slots_``n``_buttons_a), .b(input_slots_``n``_buttons_b), \
		.x(input_slots_``n``_buttons_x), .y(input_slots_``n``_buttons_y), \
		.up(input_slots_``n``_buttons_up), .down(input_slots_``n``_buttons_down), \
		.left(input_slots_``n``_buttons_left), .right(input_slots_``n``_buttons_right), \
		.l1(input_slots_``n``_buttons_l1), .r1(input_slots_``n``_buttons_r1), \
		.start(input_slots_``n``_buttons_start), .select(input_slots_``n``_buttons_select), \
		.joy(joy[n]) \
	);
`GB_PAD(0)
`GB_PAD(1)

///////////////////////////////////////////////////
// Console

wire [7:0] r, g, b;
wire       ce_pix, hblank, vblank;
wire [1:0] resolution;

s32x_system s32x_system (
	.clk_sys(clk_sys), .clk_ram(clk_ram), .pll_locked(sdram_on), .reset(con_reset),
	.rom_loading(rom_loading), .rom_wr(rom_wr), .rom_wr_addr(rom_addr), .rom_wr_data(rom_wr_data),
	.rom_rd(rom_rd), .rom_rd_data(rom_rd_data), .rom_busy(rom_busy),
	.bios_wr(bios_wr), .bios_wr_addr(bios_wr_addr), .bios_wr_data(bios_wr_data),

	.cart_sram_a(cart_sram_a), .cart_sram_d(cart_sram_d), .cart_sram_rd(cart_sram_rd), .cart_sram_wr(cart_sram_wr),
	.cart_sram_q(cart_sram_q), .cart_sram_busy(cart_sram_busy),
	.cart_eeprom_sel(cart_eeprom_sel), .cart_eeprom_a(cart_eeprom_a), .cart_eeprom_d(cart_eeprom_d),
	.cart_eeprom_we(cart_eeprom_we), .cart_eeprom_q(cart_eeprom_q),
	.save_a(save_mem_a), .save_rd(save_mem_rd), .save_wr(save_mem_wr), .save_d(save_mem_d), .save_q(save_mem_q),
	.save_busy(save_mem_busy),

	.joy_1(joy[0]), .joy_2(joy[1]), .j3but(settings[2]),
	.region_sel(settings[1:0]), .lpf_mode(settings[6:5]), .fm_ym3438(settings[4]),
	.hifi_pcm(1'b0), .sprite_high(1'b0),

	.r(r), .g(g), .b(b), .ce_pix(ce_pix), .hblank(hblank), .vblank(vblank), .hs_n(), .vs_n(),
	.resolution(resolution), .interlace(), .field(), .pal(),
	.audio_l(audio_left), .audio_r(audio_right),

	.clk_sdram(clk_sdram),
	.SDRAM_DQ_I(sdram_dataIn), .SDRAM_DQ_O(sdram_dataOut), .SDRAM_DQ_OE(sdram_dataDir),
	.SDRAM_A(sdram_address), .SDRAM_DQML(sdram_dqm[0]), .SDRAM_DQMH(sdram_dqm[1]),
	.SDRAM_BA(sdram_bank), .SDRAM_nWE(sdram_we), .SDRAM_nRAS(sdram_ras), .SDRAM_nCAS(sdram_cas),
	.SDRAM_CLK(sdram_clock), .SDRAM_CKE(sdram_cke),

	.fbt_on(fbt_on), .fbt_a(fbt_a), .fbt_d(fbt_d), .fbt_we(fbt_we), .fbt_rd(fbt_rd), .fbt_q(fbt_q),
`ifdef GENESIS_ONLY
	.sram_ceN(), .sram_weN(), .sram_oeN(), .sram_writeMaskN(), .sram_address(), .sram_dataIn(16'd0),
	.sram_dataOut(), .sram_dataDir(),
`else
	.sram_ceN(sram_ceN), .sram_weN(sram_weN), .sram_oeN(sram_oeN), .sram_writeMaskN(sram_writeMaskN),
	.sram_address(sram_address), .sram_dataIn(sram_dataIn), .sram_dataOut(sram_dataOut),
	.sram_dataDir(sram_dataDir),
`endif
	.s32x_aden()
);
assign sdram_cs = 1'b0;         // chip 0 is always selected; the framework deselects chip 1

///////////////////////////////////////////////////
// Video

gb_video video (
	.clk(clk_sys), .ce_pix(ce_pix), .hblank(hblank), .vblank(vblank), .v30(resolution[1]),
	.r(r), .g(g), .b(b), .console_off(con_off), .red(con_red), .blue(con_blue),
	.vid_r(video_data_r), .vid_g(video_data_g), .vid_b(video_data_b),
	.vid_de(video_dataEnable), .vid_hblank(video_hblank), .vid_vblank(video_vblank)
);

endmodule
