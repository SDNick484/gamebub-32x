// Sim model for the Verilator runs only: behavioral altddio_out (Questa uses altera_mf's): datain_h while outclock is
// high, datain_l while it is low. Added by sim/run_verilator.sh when a bench needs it.
module altddio_out #(parameter width=1, extend_oe_disable="OFF", intended_device_family="",
    invert_output="OFF", lpm_hint="", lpm_type="", oe_reg="", power_up_high="OFF") (
    input [width-1:0] datain_h, datain_l, input outclock, outclocken, aclr, aset, oe, sclr, sset,
    output [width-1:0] dataout);
    reg [width-1:0] h = '0, l = '0;
    always @(posedge outclock) if (outclocken) begin h <= datain_h; l <= datain_l; end
    assign dataout = outclock ? h : l;
endmodule
