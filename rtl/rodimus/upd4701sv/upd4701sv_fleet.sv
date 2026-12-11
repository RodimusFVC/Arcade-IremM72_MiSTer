// upd4701sv on the fleet pool bus types (chip_pool_pkg::upd4701_i_t / _o_t, master since 2026-12-10).
// Fields are assigned one by one (Quartus 17: no whole-struct outputs driven from a sub-instance).
// Copyright (C) 2026 Rodimus

module upd4701sv_fleet (
    input  logic                      clk,
    input  chip_pool_pkg::upd4701_i_t i,
    output chip_pool_pkg::upd4701_o_t o
);

logic [7:0] d;
logic       cf_n, sf_n;

upd4701sv enc (
    .clk(clk), .rst(i.rst), .cs_n(i.cs_n), .xy(i.xy), .ul(i.ul), .resetx(i.resetx), .resety(i.resety),
    .x_stb(i.x_stb), .x_d(i.x_d), .y_stb(i.y_stb), .y_d(i.y_d), .left_n(i.left_n), .right_n(i.right_n),
    .middle_n(i.middle_n), .d(d), .cf_n(cf_n), .sf_n(sf_n)
);

assign o.d    = d;
assign o.cf_n = cf_n;
assign o.sf_n = sf_n;

endmodule
