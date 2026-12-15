// SystemVerilog replacements for the S32X_MiSTer VHDL memory wrappers the Vivado build uses:
// dpram, dpram_dif and obj_cache (rtl/bram.vhd) and mlab (rtl/mlab.vhd). Synthesis only: the Questa
// testbenches compile the VHDL originals against Intel's altera_mf models.
//
// Same entity names, generics in the same order (upstream instantiates them positionally, e.g.
// dpram #(15), dpram_dif #(5,22,6,11), mlab #(9,8)) and the same port defaults, so gen.sv and
// vdp_mem.v connect unchanged. Behavior of the originals:
//   - altsyncram BIDIR_DUAL_PORT, both ports on `clock`, enable_a/enable_b are clock enables
//     (clock_enable_input NORMAL), reads registered (address registered, output unregistered)
//   - each port reads write-first (NEW_DATA_NO_NBE_READ); cross-port collisions unspecified
//   - cs gates the write and forces the output to all ones when low
//   - mixed widths (dpram_dif): the narrow port's lower address is the wide word's low bits
//     (Altera's mapping; the Genesis VDP reads plane A's VSRAM entry, the even one, from bits 10:0)
//   - mlab: synchronous write, asynchronous read (altdpram, MLAB), cs forces all ones
// Modeled on md_bram.sv (maturin44/Gamebub-MegaDrive-Core), which could not be used as is: its
// dpram has no port defaults (gen.sv leaves enable_a/enable_b/data_b unconnected, which Vivado
// ties to 0) and stores whole bytes only (the VDP uses 7-, 9- and 35-bit RAMs).

`default_nettype none

module dpram_dif #(
    parameter integer addr_width_a=8, data_width_a=8,
    parameter integer addr_width_b=8, data_width_b=8,
    parameter mem_init_file=" "
) (
    input var logic clock,
    input var logic [addr_width_a-1:0] address_a,
    input var logic [data_width_a-1:0] data_a='0,
    input var logic enable_a=1'b1,
    input var logic wren_a=1'b0,
    output wire [data_width_a-1:0] q_a,
    input var logic cs_a=1'b1,
    input var logic [addr_width_b-1:0] address_b='0,
    input var logic [data_width_b-1:0] data_b='0,
    input var logic enable_b=1'b1,
    input var logic wren_b=1'b0,
    output wire [data_width_b-1:0] q_b,
    input var logic cs_b=1'b1
);
    localparam integer BITS_A = data_width_a << addr_width_a;
    localparam integer BITS_B = data_width_b << addr_width_b;
    localparam bit     A_WIDE = data_width_a >= data_width_b;
    localparam integer NW = A_WIDE ? data_width_b : data_width_a;       // narrow width
    localparam integer RATIO = A_WIDE ? data_width_a / data_width_b : data_width_b / data_width_a;
    localparam integer NA = A_WIDE ? addr_width_b : addr_width_a;       // narrow address width
    localparam integer LR = $clog2(RATIO);

    if (BITS_A != BITS_B || RATIO * NW != (A_WIDE ? data_width_a : data_width_b) || (1 << LR) != RATIO) begin : bad_geometry
        initial $error("dpram_dif: ports must cover the same bits with a power-of-two width ratio");
    end
    if (!(mem_init_file==" " || mem_init_file=="" || mem_init_file=="UNUSED")) begin : bad_init
        initial $error("dpram_dif: memory initialization file %s is not supported", mem_init_file);
    end

    wire we_a = wren_a && cs_a;
    wire we_b = wren_b && cs_b;
    reg [data_width_a-1:0] qa;
    reg [data_width_b-1:0] qb;

    if (RATIO == 1) begin : g_sym
        reg [data_width_a-1:0] mem [0:(1<<addr_width_a)-1];
        initial for (int i = 0; i < (1<<addr_width_a); i++) mem[i] = '0;
        always @(posedge clock) if (enable_a) begin
            if (we_a) begin mem[address_a] <= data_a; qa <= data_a; end
            else qa <= mem[address_a];
        end
        always @(posedge clock) if (enable_b) begin
            if (we_b) begin mem[address_b] <= data_b; qb <= data_b; end
            else qb <= mem[address_b];
        end
    end else begin : g_asym
        // Vivado's asymmetric true-dual-port template: storage at the narrow width, the wide port
        // loops over its RATIO narrow words.
        reg [NW-1:0] mem [0:(1<<NA)-1];
        initial for (int i = 0; i < (1<<NA); i++) mem[i] = '0;
        if (A_WIDE) begin : g_a_wide
            always @(posedge clock) if (enable_b) begin
                if (we_b) begin mem[address_b] <= data_b; qb <= data_b; end
                else qb <= mem[address_b];
            end
            always @(posedge clock) begin : wide_a
                for (int i = 0; i < RATIO; i++) begin
                    if (enable_a) begin
                        if (we_a) begin
                            mem[{address_a, i[LR-1:0]}] <= data_a[i*NW +: NW];
                            qa[i*NW +: NW] <= data_a[i*NW +: NW];
                        end else qa[i*NW +: NW] <= mem[{address_a, i[LR-1:0]}];
                    end
                end
            end
        end else begin : g_b_wide
            always @(posedge clock) if (enable_a) begin
                if (we_a) begin mem[address_a] <= data_a; qa <= data_a; end
                else qa <= mem[address_a];
            end
            always @(posedge clock) begin : wide_b
                for (int i = 0; i < RATIO; i++) begin
                    if (enable_b) begin
                        if (we_b) begin
                            mem[{address_b, i[LR-1:0]}] <= data_b[i*NW +: NW];
                            qb[i*NW +: NW] <= data_b[i*NW +: NW];
                        end else qb[i*NW +: NW] <= mem[{address_b, i[LR-1:0]}];
                    end
                end
            end
        end
    end

    assign q_a = cs_a ? qa : {data_width_a{1'b1}};
    assign q_b = cs_b ? qb : {data_width_b{1'b1}};
endmodule

module dpram #(
    parameter integer addr_width=8, data_width=8,
    parameter mem_init_file=" "
) (
    input var logic clock,
    input var logic [addr_width-1:0] address_a,
    input var logic [data_width-1:0] data_a='0,
    input var logic enable_a=1'b1,
    input var logic wren_a=1'b0,
    output wire [data_width-1:0] q_a,
    input var logic cs_a=1'b1,
    input var logic [addr_width-1:0] address_b='0,
    input var logic [data_width-1:0] data_b='0,
    input var logic enable_b=1'b1,
    input var logic wren_b=1'b0,
    output wire [data_width-1:0] q_b,
    input var logic cs_b=1'b1
);
    dpram_dif #(addr_width, data_width, addr_width, data_width, mem_init_file) ram (
        .clock(clock),
        .address_a(address_a), .data_a(data_a), .enable_a(enable_a), .wren_a(wren_a), .q_a(q_a), .cs_a(cs_a),
        .address_b(address_b), .data_b(data_b), .enable_b(enable_b), .wren_b(wren_b), .q_b(q_b), .cs_b(cs_b)
    );
endmodule

module mlab #(
    parameter integer addr_width=8, data_width=8
) (
    input var logic clock,
    input var logic [addr_width-1:0] rdaddress,
    input var logic [addr_width-1:0] wraddress,
    input var logic [data_width-1:0] data='0,
    input var logic wren=1'b0,
    output wire [data_width-1:0] q,
    input var logic cs=1'b1
);
    (* ram_style="distributed" *) reg [data_width-1:0] mem [0:(1<<addr_width)-1];
    initial for (int i = 0; i < (1<<addr_width); i++) mem[i] = '0;
    always @(posedge clock) if (wren) mem[wraddress] <= data;
    assign q = cs ? mem[rdaddress] : {data_width{1'b1}};
endmodule

// The Genesis VDP's sprite attribute cache: 128 x 32 with byte enables on the write port, built as
// four 8-bit dpram_dif lanes exactly as bram.vhd's obj_cache.
module obj_cache (
    input var logic [3:0] byteena_a='1,
    input var logic clock,
    input var logic [31:0] data,
    input var logic [6:0] rdaddress,
    input var logic [6:0] wraddress,
    input var logic wren=1'b0,
    output wire [31:0] q
);
    for (genvar i = 0; i < 4; i++) begin : g_lane
        dpram_dif #(7, 8, 7, 8) ram (
            .clock(clock),
            .address_a(rdaddress), .data_a(8'h00), .enable_a(1'b1), .wren_a(1'b0), .q_a(q[i*8 +: 8]), .cs_a(1'b1),
            .address_b(wraddress), .data_b(data[i*8 +: 8]), .enable_b(1'b1), .wren_b(wren & byteena_a[i]),
            .q_b(), .cs_b(1'b1)
        );
    end
endmodule

`default_nettype wire
