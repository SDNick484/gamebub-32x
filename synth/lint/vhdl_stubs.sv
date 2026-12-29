// Lint-only stand-ins for the VHDL entities (Verilator reads no VHDL). Never synthesized.
module T80pa #(parameter Mode=0) (
  input RESET_n, CLK, CEN_p, CEN_n, WAIT_n, INT_n, NMI_n, BUSRQ_n,
  output M1_n, MREQ_n, IORQ_n, RD_n, WR_n, RFSH_n, HALT_n, BUSAK_n,
  input OUT0, output [15:0] A, input [7:0] DI, output [7:0] DO, input R800_mode,
  output [211:0] REG, input DIRSet, input [211:0] DIR);
  assign {M1_n, MREQ_n, IORQ_n, RD_n, WR_n, RFSH_n, HALT_n, BUSAK_n} = '1;
  assign A = '0; assign DO = '0; assign REG = '0;
endmodule
module SND_MIX (input signed [15:0] CH0_R, CH0_L, input CH0_EN,
  input signed [15:0] CH1_R, CH1_L, input CH1_EN, output signed [15:0] OUT_R, OUT_L);
  assign OUT_R = CH0_R + CH1_R; assign OUT_L = CH0_L + CH1_L;
endmodule
