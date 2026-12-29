// The Vivado version of dpram_dif (rtl/gamebub/compat/s32x_bram.sv) against Intel's altsyncram model with
// the parameters of upstream's bram.vhd, at the geometry of its one instance, the VSRAM: port A 32 x 22,
// port B 64 x 11. Checks above all which half of the wide word an even narrow address is (scroll planes
// A and B would swap). Random reads and writes on both ports; bits the model leaves X (a read of a word the
// other port writes) are not compared. Port A never writes a word that port B uses in the same cycle: that
// read is undefined with these parameters, and the VSRAM's port A doesn't write at all.
`timescale 1ns/1ps
module tb_compat_ram;

localparam AA = 5, DA = 22, AB = 6, DB = 11;
reg clk = 0; always #5 clk = ~clk;
reg [AA-1:0] aa = 0; reg [DA-1:0] da = 0; reg wa = 0, ea = 1;
reg [AB-1:0] ab = 0; reg [DB-1:0] db = 0; reg wb = 0, eb = 1;
wire [DA-1:0] qa, ra; wire [DB-1:0] qb, rb;

dpram_dif #(AA, DA, AB, DB) dut (.clock(clk), .address_a(aa), .data_a(da), .enable_a(ea), .wren_a(wa), .q_a(qa), .cs_a(1'b1),
	.address_b(ab), .data_b(db), .enable_b(eb), .wren_b(wb), .q_b(qb), .cs_b(1'b1));

altsyncram #(.address_reg_b("CLOCK1"), .clock_enable_input_a("NORMAL"), .clock_enable_input_b("NORMAL"),
	.clock_enable_output_a("BYPASS"), .clock_enable_output_b("BYPASS"), .indata_reg_b("CLOCK1"),
	.intended_device_family("Cyclone V"), .lpm_type("altsyncram"), .numwords_a(1 << AA), .numwords_b(1 << AB),
	.operation_mode("BIDIR_DUAL_PORT"), .outdata_aclr_a("NONE"), .outdata_aclr_b("NONE"),
	.outdata_reg_a("UNREGISTERED"), .outdata_reg_b("UNREGISTERED"), .power_up_uninitialized("FALSE"),
	.read_during_write_mode_port_a("NEW_DATA_NO_NBE_READ"), .read_during_write_mode_port_b("NEW_DATA_NO_NBE_READ"),
	.widthad_a(AA), .widthad_b(AB), .width_a(DA), .width_b(DB), .width_byteena_a(1), .width_byteena_b(1),
	.wrcontrol_wraddress_reg_b("CLOCK1")
) intel (.address_a(aa), .address_b(ab), .clock0(clk), .clock1(clk), .clocken0(ea), .clocken1(eb),
	.data_a(da), .data_b(db), .wren_a(wa), .wren_b(wb), .q_a(ra), .q_b(rb),
	.aclr0(1'b0), .aclr1(1'b0), .addressstall_a(1'b0), .addressstall_b(1'b0), .byteena_a(1'b1), .byteena_b(1'b1),
	.clocken2(1'b1), .clocken3(1'b1), .eccstatus(), .rden_a(1'b1), .rden_b(1'b1));

int errors = 0, compared = 0, skipped = 0;
task compare;
	for (int i = 0; i < DA; i++) if (ra[i] === 1'bx) skipped++; else begin compared++; if (qa[i] !== ra[i]) errors++; end
	for (int i = 0; i < DB; i++) if (rb[i] === 1'bx) skipped++; else begin compared++; if (qb[i] !== rb[i]) errors++; end
endtask

initial begin
	// Even address on the narrow port, then the wide word
	@(negedge clk); ab = 6; db = 11'h123; wb = 1;
	@(negedge clk); ab = 7; db = 11'h456;
	@(negedge clk); wb = 0; aa = 3;
	@(negedge clk);
	$display("narrow 6 = 123, 7 = 456: wide 3 = %h (Intel), %h (ours)", ra, qa);
	if (ra !== {11'h456, 11'h123}) begin errors++; $display("FAILED: Intel's model has the even address elsewhere"); end
	for (int n = 0; n < 200000; n++) begin
		compare;
		aa = $urandom; da = $urandom; wa = ($urandom % 4) == 0; ea = ($urandom % 8) != 0;
		ab = $urandom; db = $urandom; wb = ($urandom % 3) == 0; eb = ($urandom % 8) != 0;
		if (wa && ab[AB-1:1] == aa) wa = 0;            // see above
		@(negedge clk);
	end
	$display("%0d bits compared, %0d undefined, %0d errors", compared, skipped, errors);
	if (errors == 0 && compared > 1000000) $display("PASS"); else $display("FAIL");
	$finish;
end
endmodule
