// Inferable Vivado replacements for the Intel megafunctions in the patched S32X_MiSTer graph:
// altsyncram, altdpram and scfifo, for the configurations that graph uses. Synthesis only: the
// Questa testbenches compile the originals against Intel's altera_mf models.
//
// Derived from Florin's gb169/compat/altera_compat.sv (gamebub-saturn, GPL-3.0-or-later), which
// replaces the same primitives for the Saturn core. Changes for the 32X (rtl/gamebub/README.md):
//   - altsyncram reads write-first on the writing port, as NEW_DATA_NO_NBE_READ (the Saturn
//     version is read-first, acceptable for its area-only build); every 32X instance has a single
//     byte-enable lane, so wider byte enables are rejected rather than approximated
//   - init files: the 32X BIOS memories take no init file in synthesis (patch 0011 loads them at
//     run time); "UNUSED"/" "/"" mean none, anything else is an elaboration error
//   - scfifo added (the 32X VDP's 8 x 35 command FIFO, show-ahead, MLAB)
//   - the Saturn's small-memory-to-LUTRAM rule is kept (<= 2048 bits, not true dual port)
// Same-address cross-port read/write collisions stay unspecified, as the sources request.

`default_nettype none

module altsyncram #(
    parameter integer width_a=1, widthad_a=1, numwords_a=0,
    parameter integer width_b=1, widthad_b=1, numwords_b=0,
    parameter integer width_byteena_a=1, width_byteena_b=1, byte_size=8,
    parameter operation_mode="SINGLE_PORT",
    parameter address_reg_b="CLOCK1", indata_reg_b="CLOCK1",
    parameter wrcontrol_wraddress_reg_b="CLOCK1", byteena_reg_b="CLOCK1",
    parameter address_aclr_a="NONE", address_aclr_b="NONE",
    parameter clock_enable_input_a="BYPASS", clock_enable_input_b="BYPASS",
    parameter clock_enable_output_a="BYPASS", clock_enable_output_b="BYPASS",
    parameter outdata_aclr_a="NONE", outdata_aclr_b="NONE",
    parameter outdata_reg_a="UNREGISTERED", outdata_reg_b="UNREGISTERED",
    parameter power_up_uninitialized="FALSE", ram_block_type="AUTO",
    parameter read_during_write_mode_port_a="NEW_DATA_NO_NBE_READ",
    parameter read_during_write_mode_port_b="NEW_DATA_NO_NBE_READ",
    parameter read_during_write_mode_mixed_ports="DONT_CARE",
    parameter init_file=" ", intended_device_family="unused",
    parameter lpm_type="altsyncram", lpm_hint="UNUSED"
) (
    input var logic clock0, input var logic clock1=1'b1,
    input var logic clocken0=1'b1, clocken1=1'b1, clocken2=1'b1, clocken3=1'b1,
    input var logic aclr0=1'b0, aclr1=1'b0,
    input var logic [widthad_a-1:0] address_a,
    input var logic [widthad_b-1:0] address_b='0,
    input var logic addressstall_a=1'b0, addressstall_b=1'b0,
    input var logic [width_a-1:0] data_a='0,
    input var logic [width_b-1:0] data_b='0,
    input var logic [width_byteena_a-1:0] byteena_a='1,
    input var logic [width_byteena_b-1:0] byteena_b='1,
    input var logic wren_a=1'b0, wren_b=1'b0,
    input var logic rden_a=1'b1, rden_b=1'b1,
    output wire [width_a-1:0] q_a,
    output wire [width_b-1:0] q_b,
    output wire [2:0] eccstatus
);
    localparam integer DEPTH=(numwords_a==0) ? (1<<widthad_a) : numwords_a;
    localparam bit TWO_PORT=(operation_mode=="DUAL_PORT" || operation_mode=="BIDIR_DUAL_PORT");
    localparam bit TDP=(operation_mode=="BIDIR_DUAL_PORT");
    localparam bit NO_INIT=(init_file==" " || init_file=="" || init_file=="UNUSED");

    if (TWO_PORT && (width_a!=width_b || widthad_a!=widthad_b ||
        (numwords_b!=0 && DEPTH!=numwords_b))) begin : unsupported_geometry
        initial $error("altera_compat: mixed-width altsyncram is not supported (use dpram_dif)");
    end
    if (width_byteena_a!=1 || (TDP && width_byteena_b!=1)) begin : unsupported_lanes
        initial $error("altera_compat: byte-enabled altsyncram is not used by the 32X graph");
    end
    if (outdata_reg_a!="UNREGISTERED" || outdata_reg_b!="UNREGISTERED") begin : unsupported_output
        initial $error("altera_compat: unexpected additional output register");
    end
    if (!NO_INIT) begin : unsupported_init
        initial $error("altera_compat: memory initialization file %s (synthesis takes none)", init_file);
    end

    wire clk_b=(address_reg_b=="CLOCK0") ? clock0 : clock1;
    wire en_a=(clock_enable_input_a=="BYPASS") || clocken0;
    wire en_b=(clock_enable_input_b=="BYPASS") || ((address_reg_b=="CLOCK0") ? clocken0 : clocken1);
    wire we_a=(operation_mode!="ROM") && wren_a && byteena_a[0];
    wire we_b=TDP && wren_b && byteena_b[0];

    reg [width_a-1:0] qa;
    reg [width_b-1:0] qb;

    // A memory of at most 2048 bits that is not true dual port goes to distributed RAM, as the MLAB
    // Quartus would use, instead of a RAMB18 each (Florin's GB-254 rule).
    localparam bit SMALL=(DEPTH*width_a<=2048) && !TDP && operation_mode!="ROM";
    if (SMALL) begin : g_lut
        (* ram_style="distributed" *) reg [width_a-1:0] mem [0:DEPTH-1];
        initial if (power_up_uninitialized=="FALSE") for (int i=0;i<DEPTH;i++) mem[i]='0;
        always @(posedge clock0) if (en_a) begin
            if (we_a) mem[address_a] <= data_a;
            if (operation_mode!="DUAL_PORT" && rden_a) qa <= we_a ? data_a : mem[address_a];
        end
        if (TWO_PORT) begin : g_rd_b
            always @(posedge clk_b) if (en_b && rden_b) qb <= mem[address_b];
        end
    end else begin : g_blk
        (* ram_style="block" *) reg [width_a-1:0] mem [0:DEPTH-1];
        initial if (power_up_uninitialized=="FALSE") for (int i=0;i<DEPTH;i++) mem[i]='0;
        // Vivado's true-dual-port write-first template: one process per port.
        always @(posedge clock0) if (en_a) begin
            if (we_a) begin
                mem[address_a] <= data_a;
                if (operation_mode!="DUAL_PORT" && rden_a) qa <= data_a;
            end else if (operation_mode!="DUAL_PORT" && rden_a) qa <= mem[address_a];
        end
        if (TDP) begin : g_tdp
            always @(posedge clk_b) if (en_b) begin
                if (we_b) begin
                    mem[address_b] <= data_b;
                    if (rden_b) qb <= data_b;
                end else if (rden_b) qb <= mem[address_b];
            end
        end else if (TWO_PORT) begin : g_sdp
            always @(posedge clk_b) if (en_b && rden_b) qb <= mem[address_b];
        end
    end
    assign q_a=(operation_mode=="DUAL_PORT") ? {width_a{1'b0}} : qa;
    assign q_b=TWO_PORT ? qb : {width_b{1'b0}};
    assign eccstatus=3'b000;
endmodule

// Altera MLAB configurations: synchronous byte-enabled write, asynchronous read (Florin's, unchanged).
module altdpram #(
    parameter integer width=1, widthad=1, numwords=0, width_byteena=1, byte_size=8,
    parameter indata_aclr="OFF", indata_reg="INCLOCK",
    parameter outdata_aclr="OFF", outdata_reg="UNREGISTERED",
    parameter rdaddress_aclr="OFF", rdaddress_reg="UNREGISTERED",
    parameter rdcontrol_aclr="OFF", rdcontrol_reg="UNREGISTERED",
    parameter wraddress_aclr="OFF", wraddress_reg="INCLOCK",
    parameter wrcontrol_aclr="OFF", wrcontrol_reg="INCLOCK",
    parameter read_during_write_mode_mixed_ports="CONSTRAINED_DONT_CARE",
    parameter power_up_uninitialized="FALSE", ram_block_type="MLAB",
    parameter intended_device_family="unused", lpm_type="altdpram",
    parameter lpm_hint="UNUSED", use_eab="ON"
) (
    input var logic [width-1:0] data,
    input var logic inclock, input var logic outclock=1'b1,
    input var logic [widthad-1:0] rdaddress, wraddress,
    input var logic wren,
    input var logic [width_byteena-1:0] byteena='1,
    input var logic aclr=1'b0, sclr=1'b0,
    input var logic inclocken=1'b1, outclocken=1'b1,
    input var logic rdaddressstall=1'b0, wraddressstall=1'b0, rden=1'b1,
    output wire [width-1:0] q
);
    localparam integer DEPTH=(numwords==0) ? (1<<widthad) : numwords;
    localparam integer LANE=width/width_byteena;
    if (outdata_reg!="UNREGISTERED" || rdaddress_reg!="UNREGISTERED") begin : unsupported_read
        initial $error("altera_compat: registered altdpram read is not used by the 32X graph");
    end
    (* ram_style="distributed" *) reg [width-1:0] mem [0:DEPTH-1];
    initial if (power_up_uninitialized=="FALSE") for (int i=0;i<DEPTH;i++) mem[i]='0;
    always @(posedge inclock)
        if (inclocken && wren)
            for (integer l=0;l<width_byteena;l=l+1)
                if (byteena[l]) mem[wraddress][l*LANE+:LANE] <= data[l*LANE+:LANE];
    assign q=mem[rdaddress];
endmodule

// Single-clock FIFO, show-ahead or normal, distributed RAM (the 32X uses 8 x 35 show-ahead in
// an MLAB). With overflow/underflow checking a write when full or a read when empty is ignored.
// Show-ahead: q is the head word whenever empty is low; a write shows up (empty falls) on the
// clock after it, as in the MLAB scfifo.
module scfifo #(
    parameter integer lpm_width=1, lpm_widthu=1, lpm_numwords=2,
    parameter lpm_showahead="OFF", lpm_type="scfifo", lpm_hint="UNUSED",
    parameter overflow_checking="ON", underflow_checking="ON", use_eab="ON",
    parameter add_ram_output_register="OFF", intended_device_family="unused",
    parameter integer almost_full_value=0, almost_empty_value=0,
    parameter allow_rwcycle_when_full="OFF", enable_ecc="FALSE"
) (
    input var logic clock,
    input var logic [lpm_width-1:0] data,
    input var logic rdreq, wrreq,
    input var logic aclr=1'b0, sclr=1'b0,
    output wire empty, full, almost_empty, almost_full,
    output wire [lpm_widthu-1:0] usedw,
    output wire [lpm_width-1:0] q,
    output wire [1:0] eccstatus
);
    localparam integer N=lpm_numwords;
    if (allow_rwcycle_when_full!="OFF" || add_ram_output_register!="OFF") begin : unsupported_mode
        initial $error("altera_compat: unsupported scfifo mode");
    end
    (* ram_style="distributed" *) reg [lpm_width-1:0] mem [0:N-1];
    reg [lpm_widthu-1:0] wp='0, rp='0;
    reg [lpm_widthu:0]   cnt='0;
    reg [lpm_width-1:0]  q_r='0;
    wire clr = (aclr===1'b1) || (sclr===1'b1);
    wire do_wr = wrreq && (overflow_checking=="OFF" || cnt!=N);
    wire do_rd = rdreq && (underflow_checking=="OFF" || cnt!=0);
    always @(posedge clock) begin
        if (clr) begin
            wp <= '0; rp <= '0; cnt <= '0;
        end else begin
            if (do_wr) begin
                mem[wp] <= data;
                wp <= (wp==N-1) ? '0 : wp+1'd1;
            end
            if (do_rd) begin
                rp <= (rp==N-1) ? '0 : rp+1'd1;
                if (lpm_showahead!="ON") q_r <= mem[rp];
            end
            cnt <= cnt + (do_wr ? 1'd1 : 1'd0) - (do_rd ? 1'd1 : 1'd0);
        end
    end
    assign q            = (lpm_showahead=="ON") ? mem[rp] : q_r;
    assign empty        = (cnt==0);
    assign full         = (cnt==N);
    assign usedw        = cnt[lpm_widthu-1:0];
    assign almost_full  = (cnt>=almost_full_value);
    assign almost_empty = (cnt<almost_empty_value);
    assign eccstatus    = 2'b00;
endmodule

// DDR output register (sdram.sv's SDRAM_CLK forwarding), one 7-series ODDR per bit: datain_h
// goes out while outclock is high, datain_l while it is low, as in altddio_out.
module altddio_out #(
    parameter integer width=1,
    parameter extend_oe_disable="OFF", invert_output="OFF", oe_reg="UNREGISTERED",
    parameter power_up_high="OFF", intended_device_family="unused",
    parameter lpm_type="altddio_out", lpm_hint="UNUSED"
) (
    input var logic [width-1:0] datain_h, datain_l,
    input var logic outclock,
    input var logic outclocken=1'b1, aclr=1'b0, aset=1'b0, sclr=1'b0, sset=1'b0, oe=1'b1,
    output wire [width-1:0] dataout,
    output wire [width-1:0] oe_out
);
    if (invert_output!="OFF" || oe_reg!="UNREGISTERED") begin : unsupported_mode
        initial $error("altera_compat: unsupported altddio_out mode");
    end
    for (genvar i=0; i<width; i++) begin : g_bit
        ODDR #(.DDR_CLK_EDGE("SAME_EDGE"), .INIT(power_up_high=="ON" ? 1'b1 : 1'b0), .SRTYPE("SYNC")) oddr (
            .Q(dataout[i]), .C(outclock), .CE(outclocken),
            .D1(datain_h[i]), .D2(datain_l[i]), .R(sclr | aclr), .S(sset | aset)
        );
    end
    assign oe_out={width{oe}};
endmodule

`default_nettype wire
