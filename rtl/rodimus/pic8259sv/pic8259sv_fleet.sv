// pic8259sv on the fleet pool bus types (chip_pool_pkg::pic8259_i_t / _o_t, master since 2026-12-09).
// Fields are assigned one by one (Quartus 17: no whole-struct outputs driven from a sub-instance).
// Copyright (C) 2026 Rodimus

module pic8259sv_fleet #(
    parameter bit FORCE_X86 = 1'b0          // 1: always x86 mode (NEC V5x ICU)
) (
    input  logic                       clk,
    input  chip_pool_pkg::pic8259_i_t  i,
    output chip_pool_pkg::pic8259_o_t  o
);

logic [7:0] dout, inta_d;
logic       ack_slave, int_o;
logic [2:0] ack_level;

pic8259sv #(.FORCE_X86(FORCE_X86)) pic (
    .clk(clk), .rst(i.rst), .sp(i.sp), .ir(i.ir), .wr(i.wr), .rd(i.rd), .a0(i.a0), .din(i.din), .dout(dout),
    .inta(i.inta), .inta_d(inta_d), .ack_slave(ack_slave), .ack_level(ack_level), .int_o(int_o)
);

assign o.dout      = dout;
assign o.inta_d    = inta_d;
assign o.ack_slave = ack_slave;
assign o.ack_level = ack_level;
assign o.int_o     = int_o;

endmodule
