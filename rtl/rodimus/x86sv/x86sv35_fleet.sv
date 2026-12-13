//============================================================================
//  x86sv35_fleet - x86sv35 (NEC V35) on the fleet's chip_pool_pkg bus types
//
//    x86sv_v35     v35_i_t / v35_o_t       NEC V35 (uPD70330): the chip's own pins (address demultiplexed),
//                                          ce = oscillator clock fX, opcode decryption port for secure parts
//
//  Needs x86sv_all.sv and x86sv35_all.sv. A separate file from x86sv_fleet.sv so that cores without a V35
//  compile nothing new.
//
//  Copyright (C) 2026 Rodimus
//============================================================================

module x86sv_v35 (
    input  logic                 clk,
    input  chip_pool_pkg::v35_i_t i,
    output chip_pool_pkg::v35_o_t o
);

x86sv35 u (
    .clk(clk), .ce(i.ce), .reset(i.reset),
    .addr(o.addr), .ube_n(o.ube_n), .r_w(o.r_w), .mreq_n(o.mreq_n), .mstb_n(o.mstb_n), .iostb_n(o.iostb_n),
    .refrq_n(o.refrq_n), .dout(o.dout), .d_oe(o.d_oe), .din(i.din),
    .p0_i(i.p0_i), .p1_i(i.p1_i), .p2_i(i.p2_i), .pt_i(i.pt_i),
    .p0_o(o.p0_o), .p0_oe(o.p0_oe), .p1_o(o.p1_o), .p1_oe(o.p1_oe), .p2_o(o.p2_o), .p2_oe(o.p2_oe),
    .rxd(i.rxd), .cts_i(i.cts_i), .txd(o.txd), .cts0_o(o.cts0_o), .cts0_oe(o.cts0_oe),
    .sec(i.sec), .dec_a(o.dec_a), .dec_q(i.dec_q), .dec_sec(o.dec_sec),
    .cpu_ce(), .dbg_pop(), .dbg_qb(), .tstate(), .dbg_ip(), .dbg_flags(), .dbg_r(), .dbg_s()
);

endmodule
