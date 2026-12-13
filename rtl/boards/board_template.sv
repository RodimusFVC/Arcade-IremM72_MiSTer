//============================================================================
//  board_template.sv - IremM72 board template (NOT in files.qip, never compiled).
//  Copyright (C) 2026 Rodimus
//
//  Boards never instantiate a CPU, sound chip, ROM store or board RAM. Drive the pool ports. Copy this file to start a board.
//  Pools: rtl/iremm72_dispatcher.sv (chip_pool_pkg slots, Shared ROM blocks, Shared RAM pool rpool, block map there).
//  Boards go in rtl/boards/<board>/; replace the board's tie-off in the dispatcher.
//  Every bus carries its chip's reset: hold it (v30 reset / z80r reset_n / mcs51 rst + por / ym2151 rst) while idle.
//  CRT Flip is mandatory: crt_flip mirrors the picture 180 degrees inside the board (HDMI follows).
//============================================================================

module board_template
(
    input  logic        clk,
    input  logic        reset,
    input  logic        pause,
    input  logic  [7:0] variant,
    input  logic  [7:0] machine,
    input  logic  [7:0] sizes,
    output logic        ce_pix,

    input  logic [47:0] in_ports,
    input  logic [47:0] tb_pos,

    output chip_pool_pkg::v30_i_t    v30_0_i,
    input  chip_pool_pkg::v30_o_t    v30_0_o,
    output  chip_pool_pkg::v35_i_t    v35_0_i,
    input  chip_pool_pkg::v35_o_t    v35_0_o,
    output chip_pool_pkg::z80r_i_t   z80r_0_i,
    input  chip_pool_pkg::z80r_o_t   z80r_0_o,
    output chip_pool_pkg::mcs51_i_t  mcs51_0_i,
    input  chip_pool_pkg::mcs51_o_t  mcs51_0_o,
    output chip_pool_pkg::ym2151_i_t ym2151_0_i,
    input  chip_pool_pkg::ym2151_o_t ym2151_0_o,
    output chip_pool_pkg::pic8259_i_t pic8259_0_i,
    input  chip_pool_pkg::pic8259_o_t pic8259_0_o,
    output chip_pool_pkg::rstbuf_i_t  rstbuf_0_i,
    input  chip_pool_pkg::rstbuf_o_t  rstbuf_0_o,
    output chip_pool_pkg::m72audio_i_t m72audio_0_i,
    input  chip_pool_pkg::m72audio_o_t m72audio_0_o,
    output chip_pool_pkg::mb8421_i_t   mb8421_0_i,
    input  chip_pool_pkg::mb8421_o_t   mb8421_0_o,
    output chip_pool_pkg::upd4701_i_t  upd4701_0_i,
    input  chip_pool_pkg::upd4701_o_t  upd4701_0_o,
    output chip_pool_pkg::upd4701_i_t  upd4701_1_i,
    input  chip_pool_pkg::upd4701_o_t  upd4701_1_o,

    output logic [15:0] rom_a,
    input  logic  [7:0] rom_d,

    output logic  [3:0]       dr_req,             // DDR3 row clients (rom_rows): 0 program, 1 tiles, 2 sprites, 3 samples
    output logic  [3:0][24:0] dr_addr,
    input  logic  [3:0]       dr_gnt,
    input  logic  [3:0]       dr_rdy,
    input  logic [63:0]       dr_q,

    output ram_pool_pkg::pram_i_t [42:0] pr_i,
    input  ram_pool_pkg::pram_o_t [42:0] pr_o,

    input  logic        crt_flip,
    input  logic  [3:0] h_adj,
    input  logic  [3:0] v_adj,

    output logic  [7:0] video_r,
    output logic  [7:0] video_g,
    output logic  [7:0] video_b,
    output logic        video_hs,
    output logic        video_vs,
    output logic        video_hblank,
    output logic        video_vblank,

    output logic signed [15:0] audio_l,
    output logic signed [15:0] audio_r,

    input  logic [15:0] hs_address,
    input  logic  [7:0] hs_data_in,
    output logic  [7:0] hs_data_out,
    input  logic        hs_write
);

always_comb begin
    v30_0_i           = '0;
    v30_0_i.reset     = 1'b1;
    v30_0_i.test_n    = 1'b1;
    z80r_0_i          = '0;
    z80r_0_i.int_n    = 1'b1;
    z80r_0_i.nmi_n    = 1'b1;
    z80r_0_i.wait_n   = 1'b1;
    mcs51_0_i         = '0;
    mcs51_0_i.rst     = 1'b1;
    mcs51_0_i.por     = 1'b1;
    mcs51_0_i.x_ack   = 1'b1;
    ym2151_0_i        = '0;
    ym2151_0_i.rst    = 1'b1;
    ym2151_0_i.cs_n   = 1'b1;
    ym2151_0_i.we_n   = 1'b1;
    ym2151_0_i.rd_n   = 1'b1;
    ym2151_0_i.ic_n   = 1'b1;
    pic8259_0_i       = '0;
    pic8259_0_i.rst   = 1'b1;
    pic8259_0_i.sp    = 1'b1;
    rstbuf_0_i        = '0;
    rstbuf_0_i.rst    = 1'b1;
    m72audio_0_i      = '0;
    m72audio_0_i.rst  = 1'b1;
    v35_0_i           = '0;
    v35_0_i.reset     = 1'b1;
    v35_0_i.p1_i      = 8'hE1;
    mb8421_0_i        = '0;
    mb8421_0_i.rst    = 1'b1;
    upd4701_0_i       = '0;
    upd4701_0_i.rst   = 1'b1;
    upd4701_0_i.cs_n  = 1'b1;
    upd4701_1_i       = '0;
    upd4701_1_i.rst   = 1'b1;
    upd4701_1_i.cs_n  = 1'b1;
end

assign ce_pix       = 1'b0;
assign rom_a        = '0;
assign dr_req       = '0;
assign dr_addr      = '0;
assign pr_i         = '0;
assign video_r      = 8'd0;
assign video_g      = 8'd0;
assign video_b      = 8'd0;
assign video_hs     = 1'b0;
assign video_vs     = 1'b0;
assign video_hblank = 1'b1;
assign video_vblank = 1'b1;
assign audio_l      = 16'sd0;
assign audio_r      = 16'sd0;
assign hs_data_out  = 8'd0;

endmodule
