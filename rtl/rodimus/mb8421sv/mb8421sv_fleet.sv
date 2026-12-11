// mb8421sv on the fleet pool bus types (chip_pool_pkg::mb8421_i_t / _o_t, master since 2026-12-10), AW = 11.
// Fields are assigned one by one (Quartus 17: no whole-struct outputs driven from a sub-instance).
// Copyright (C) 2026 Rodimus

module mb8421sv_fleet (
    input  logic                     clk,
    input  chip_pool_pkg::mb8421_i_t i,
    output chip_pool_pkg::mb8421_o_t o
);

logic intl, intr;

mb8421sv #(.AW(11)) dpr (
    .clk(clk), .rst(i.rst), .l_acc(i.l_acc), .l_we(i.l_we), .l_addr(i.l_addr), .r_acc(i.r_acc), .r_we(i.r_we),
    .r_addr(i.r_addr), .intl(intl), .intr(intr)
);

assign o.intl = intl;
assign o.intr = intr;

endmodule
