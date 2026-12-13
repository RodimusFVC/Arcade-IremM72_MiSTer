//============================================================================
//  iremm72_dispatcher - IremM72 shared pools and board select
//  Copyright (C) 2026 Rodimus
//============================================================================

module iremm72_dispatcher
(
    input  logic        clk,
    input  logic        reset,
    input  logic        pause,
    input  logic  [7:0] variant,
    input  logic  [7:0] core_byte,
    input  logic  [7:0] game_flags2,
    output logic        ce_pix,

    input  logic [47:0] in_ports,
    input  logic [47:0] tb_pos,                 // trackball counters {P2 Y, P2 X, P1 Y, P1 X}, 12 bits each

    input  logic [24:0] ioctl_addr,
    input  logic  [7:0] ioctl_dout,
    input  logic        ioctl_wr0,

    output logic        row_req,
    output logic [24:0] row_addr,
    input  logic [63:0] row_q,
    input  logic        row_rdy,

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

//   variant 0 test card; m72 board: 1 M72, 2 M81, 3 M82, 4 M84, 5 M84-D-B (V35, not built), 6 M85, 7 lohtb bootleg
//   game_flags2 = machine code within the variant (tools/gen_mra.py MACHINE)
wire is_tc  = variant == 8'd0;
wire is_m72 = variant >= 8'd1 && variant <= 8'd7;      // 5 = M84-D-B (V35 main CPU)

/////////////////////////////  Shared CPU / sound chip pool  /////////////////////////////

//   v30_0     NEC V30 main CPU (x86sv16 NEC): m72 variants 1 2 3 4 6 7
//   z80r_0    Z80 sound CPU, reset on the bus (sound-RAM boards hold it while the V30 uploads): m72 all variants
//   mcs51_0   i8751 / i80C31 protection + sample MCU: m72 variant 1, machine codes 3 4 5 6 7
//   ym2151_0  YM2151: m72 all variants
//   pic8259_0 uPD71059C interrupt controller (x86 mode, auto EOI): m72 variants 1 2 3 4 6 7
//   rstbuf_0  sound Z80 RST interrupt buffer (negative: RST 18 sound latch, RST 28 YM2151): m72 all variants
//   m72audio_0 sample address counter + DAC (Irem M72 audio): m72 sample boards
//   mb8421_0  MB8421 / MB8431 mailbox interrupts (storage = RAM blocks 14 / 15): m72 variant 1 MCU sets
//   upd4701_0/1 uPD4701A trackball counters (player 1 / 2): M85 Pound for Pound
chip_pool_pkg::v30_i_t    v30_0_i,    m72_v30_0_i,    v30_idle;
chip_pool_pkg::v30_o_t    v30_0_o;
chip_pool_pkg::v35_i_t    v35_0_i,    m72_v35_0_i,    v35_idle;
chip_pool_pkg::v35_o_t    v35_0_o;
chip_pool_pkg::z80r_i_t   z80r_0_i,   m72_z80r_0_i,   z80r_idle;
chip_pool_pkg::z80r_o_t   z80r_0_o;
chip_pool_pkg::mcs51_i_t  mcs51_0_i,  m72_mcs51_0_i,  mcs51_idle;
chip_pool_pkg::mcs51_o_t  mcs51_0_o;
chip_pool_pkg::ym2151_i_t ym2151_0_i, m72_ym2151_0_i, ym2151_idle;
chip_pool_pkg::ym2151_o_t ym2151_0_o;
chip_pool_pkg::pic8259_i_t pic8259_0_i, m72_pic8259_0_i, pic8259_idle;
chip_pool_pkg::pic8259_o_t pic8259_0_o;
chip_pool_pkg::rstbuf_i_t rstbuf_0_i, m72_rstbuf_0_i, rstbuf_idle;
chip_pool_pkg::rstbuf_o_t rstbuf_0_o;
chip_pool_pkg::m72audio_i_t m72audio_0_i, m72_m72audio_0_i, m72audio_idle;
chip_pool_pkg::m72audio_o_t m72audio_0_o;
chip_pool_pkg::mb8421_i_t mb8421_0_i, m72_mb8421_0_i, mb8421_idle;
chip_pool_pkg::mb8421_o_t mb8421_0_o;
chip_pool_pkg::upd4701_i_t upd4701_0_i, m72_upd4701_0_i, upd4701_1_i, m72_upd4701_1_i, upd4701_idle;
chip_pool_pkg::upd4701_o_t upd4701_0_o, upd4701_1_o;

always_comb begin
    v30_idle          = '0;
    v35_idle       = '0;
    v35_idle.reset = 1'b1;
    v35_idle.p1_i  = 8'hE1;
    v30_idle.reset    = 1'b1;
    v30_idle.test_n   = 1'b1;
    z80r_idle         = '0;
    z80r_idle.int_n   = 1'b1;
    z80r_idle.nmi_n   = 1'b1;
    z80r_idle.wait_n  = 1'b1;
    mcs51_idle        = '0;
    mcs51_idle.rst    = 1'b1;
    mcs51_idle.por    = 1'b1;
    mcs51_idle.x_ack  = 1'b1;
    mcs51_idle.p0_in  = 8'hFF;
    mcs51_idle.p1_in  = 8'hFF;
    mcs51_idle.p2_in  = 8'hFF;
    mcs51_idle.p3_in  = 8'hFF;
    ym2151_idle       = '0;
    ym2151_idle.rst   = 1'b1;
    ym2151_idle.cs_n  = 1'b1;
    ym2151_idle.we_n  = 1'b1;
    ym2151_idle.rd_n  = 1'b1;
    ym2151_idle.ic_n  = 1'b1;
    pic8259_idle      = '0;
    pic8259_idle.rst  = 1'b1;
    pic8259_idle.sp   = 1'b1;
    rstbuf_idle       = '0;
    rstbuf_idle.rst   = 1'b1;
    m72audio_idle     = '0;
    m72audio_idle.rst = 1'b1;
    mb8421_idle       = '0;
    mb8421_idle.rst   = 1'b1;
    upd4701_idle      = '0;
    upd4701_idle.rst  = 1'b1;
    upd4701_idle.cs_n = 1'b1;
end

assign v30_0_i    = is_m72 ? m72_v30_0_i    : v30_idle;
assign v35_0_i    = is_m72 ? m72_v35_0_i    : v35_idle;
assign z80r_0_i   = is_m72 ? m72_z80r_0_i   : z80r_idle;
assign mcs51_0_i  = is_m72 ? m72_mcs51_0_i  : mcs51_idle;
assign ym2151_0_i = is_m72 ? m72_ym2151_0_i : ym2151_idle;
assign pic8259_0_i = is_m72 ? m72_pic8259_0_i : pic8259_idle;
assign rstbuf_0_i  = is_m72 ? m72_rstbuf_0_i  : rstbuf_idle;
assign m72audio_0_i = is_m72 ? m72_m72audio_0_i : m72audio_idle;
assign mb8421_0_i  = is_m72 ? m72_mb8421_0_i  : mb8421_idle;
assign upd4701_0_i = is_m72 ? m72_upd4701_0_i : upd4701_idle;
assign upd4701_1_i = is_m72 ? m72_upd4701_1_i : upd4701_idle;

x86sv_v30 #(.NEC8080(1'b0)) v30_0 (.clk(clk), .i(v30_0_i), .o(v30_0_o));
x86sv_v35 v35_0 (.clk(clk), .i(v35_0_i), .o(v35_0_o));

t80sv_z80r #(.MODE(0), .T2WRITE(1), .IOWAIT(1)) z80r_0 (.clk(clk), .i(z80r_0_i), .o(z80r_0_o));

mcs51sv_fleet mcs51_0 (.clk(clk), .i(mcs51_0_i), .o(mcs51_0_o));

ym2151sv_fleet #(.QLOG2(4)) ym2151_0 (.clk(clk), .i(ym2151_0_i), .o(ym2151_0_o));

pic8259sv_fleet pic8259_0 (.clk(clk), .i(pic8259_0_i), .o(pic8259_0_o));

rstbuf_fleet rstbuf_0 (.clk(clk), .i(rstbuf_0_i), .o(rstbuf_0_o));

m72audio_fleet m72audio_0 (.clk(clk), .i(m72audio_0_i), .o(m72audio_0_o));

mb8421sv_fleet mb8421_0 (.clk(clk), .i(mb8421_0_i), .o(mb8421_0_o));

upd4701sv_fleet upd4701_0 (.clk(clk), .i(upd4701_0_i), .o(upd4701_0_o));
upd4701sv_fleet upd4701_1 (.clk(clk), .i(upd4701_1_i), .o(upd4701_1_o));

/////////////////////////////  Shared ROM blocks  /////////////////////////////

//   index 0 0x000000-0x00FFFF: Z80 program (ROM boards) or MCU program (MCU sets), never both in one set
//   index 0 from 0x010000: maincpu, sprites, sprites2, samples, tiles0, tiles1 = ROM_OFFCHIP (DDR3, ddr_rom; not wired)
localparam int ROM_AW = 16;

logic [11:0] tc_rom_a;
logic [ROM_AW-1:0] m72_rom_a, rom_a;
logic  [7:0] rom_d;

assign rom_a = is_tc ? {4'd0, tc_rom_a} : is_m72 ? m72_rom_a : '0;

//   DDR3 row reads of the index-0 image (top level ddr_rom, up to 8 in flight), shared by the board's clients:
//   0 V30 program cache, 1 tile fetch, 2 sprite fetch, 3 sample reader
localparam int DR_N = 4;
logic [DR_N-1:0]        m72_dr_req, dr_req, dr_gnt, dr_rdy;
logic [DR_N-1:0][24:0]  m72_dr_addr, dr_addr;
logic [63:0]            dr_q;

assign dr_req  = is_m72 ? m72_dr_req  : '0;
assign dr_addr = is_m72 ? m72_dr_addr : '0;

rom_rows #(.N(DR_N), .INFL(8)) rom_rows
(
    .clk(clk), .reset(reset), .req(dr_req), .addr(dr_addr), .gnt(dr_gnt), .rdy(dr_rdy), .q(dr_q),
    .row_req(row_req), .row_addr(row_addr), .row_q(row_q), .row_rdy(row_rdy)
);

dpram_dc #(.widthad_a(ROM_AW)) rom
(
    .clock_a(clk), .address_a(ioctl_addr[ROM_AW-1:0]), .data_a(ioctl_dout), .wren_a(ioctl_wr0 && ioctl_addr[24:ROM_AW] == '0),
    .q_a(),
    .clock_b(clk), .address_b(rom_a), .data_b(8'd0), .wren_b(1'b0),
    .q_b(rom_d)
);

/////////////////////////////  Shared RAM pool  /////////////////////////////

//   block  size  M72 / M81 / M84 / M85 / lohtb             M82
//    0     8K    work RAM D7-0 (port B = hiscore)           same
//    1     8K    work RAM D15-8 (port B = hiscore)          same
//    2    64K    sound RAM: 64K M72 RAM boards, else 4K     BG video RAM D7-0 (32K)
//    3    32K    FG video RAM D7-0                          BG video RAM D15-8 (32K)
//    4     8K    FG video RAM D15-8                         FG video RAM D7-0
//    5     8K    BG video RAM D7-0                          FG video RAM D15-8
//    6     8K    BG video RAM D15-8                         sound RAM (4K)
//    7     1K    sprite RAM D7-0 (512)                      sprite RAM + sprite RAM 2 D7-0
//    8     1K    sprite RAM D15-8 (512)                     sprite RAM + sprite RAM 2 D15-8
//    9    512    sprite DMA buffer D7-0                     same
//   10    512    sprite DMA buffer D15-8                    same
//   11    512    palette R (bank 0 / 1 x 256)               same
//   12    512    palette G                                  same
//   13    512    palette B                                  same
//   14     2K    MB8421 D7-0 (MCU sets), lohtb AA800 D7-0   row scroll D7-0
//   15     2K    MB8431 D15-8 (MCU sets), lohtb AA800 D15-8 row scroll D15-8
//   16     1K    sprite line buffer                         same (sprite chip 1)
//   17     1K    FG tile line buffer                        same
//   18     1K    BG tile line buffer                        same
//   19     1K    -                                          sprite chip 2 line buffer
//   20     4K    V30 program cache D7-0 (4K words)          same
//   21     4K    V30 program cache D15-8                    same
//   22    512    V30 program cache tags (valid + A18-12)    same
//   23-30  1K    tile cache, lane n = row n of an 8x8 tile plane; entry {layer, row parity, column, plane}
//   31-33 256    tile cache tags {layer, row parity, column}: code D7-0, code D15-8, valid
//   34-41  1K    sprite cache, lane n = row n of an 8-row half-strip; entry {plane, row number[7:0]}
//   42     1K    sprite cache tags: valid + row number[14:8]
//   test card: block 0 port B = hiscore
localparam int RAM_BLOCKS = 43;

ram_pool_pkg::pram_i_t [0:0] tc_pr_i;
ram_pool_pkg::pram_i_t [RAM_BLOCKS-1:0] m72_pr_i, pool_i;
ram_pool_pkg::pram_o_t [RAM_BLOCKS-1:0] pool_o;

always_comb begin
    pool_i = '0;
    if (is_tc) pool_i[0] = tc_pr_i[0];
    else if (is_m72) pool_i = m72_pr_i;
end

function automatic int ram_aw(input int n);
    case (n)
        0, 1, 4, 5, 6:      ram_aw = 13;
        2:                  ram_aw = 16;
        3:                  ram_aw = 15;
        7, 8:               ram_aw = 10;
        9, 10:              ram_aw = 10;                 // sprite buffer, 2 halves (Flip Screen: previous frame's list)
        11, 12, 13:         ram_aw = 9;
        19:                 ram_aw = 12;                 // Flip Screen: per-line register log, 5 bytes x 256 lines x 2 frames
        14, 15, 16:         ram_aw = 11;                 // 16: sprite line buffer, 4 line slots
        20, 21:             ram_aw = 12;
        22:                 ram_aw = 9;
        31, 32, 33:         ram_aw = 8;
        default:            ram_aw = 10;
    endcase
endfunction

genvar pn;
generate
    for (pn = 0; pn < RAM_BLOCKS; pn = pn + 1) begin : rpool
        localparam int AW = ram_aw(pn);
        dpram_dc #(.widthad_a(AW)) ram
        (
            .clock_a(clk), .address_a(pool_i[pn].a_addr[AW-1:0]), .data_a(pool_i[pn].a_d), .wren_a(pool_i[pn].a_we),
            .q_a(pool_o[pn].a_q),
            .clock_b(clk), .address_b(pool_i[pn].b_addr[AW-1:0]), .data_b(pool_i[pn].b_d), .wren_b(pool_i[pn].b_we),
            .q_b(pool_o[pn].b_q)
        );
    end
endgenerate

/////////////////////////////  Boards  /////////////////////////////

logic        tc_ce, tc_hs, tc_vs, tc_hb, tc_vb;
logic  [7:0] tc_r, tc_g, tc_b, tc_hs_d;
logic signed [15:0] tc_audio;

testcard_board testcard
(
    .clk(clk),
    .reset(reset | ~is_tc),
    .pause(pause),
    .ce_pix(tc_ce),
    .in_ports(in_ports),
    .rom_a(tc_rom_a),
    .rom_d(rom_d),
    .crt_flip(crt_flip),
    .h_adj(h_adj),
    .v_adj(v_adj),
    .video_r(tc_r),
    .video_g(tc_g),
    .video_b(tc_b),
    .video_hs(tc_hs),
    .video_vs(tc_vs),
    .video_hblank(tc_hb),
    .video_vblank(tc_vb),
    .audio(tc_audio),
    .hs_address(hs_address),
    .hs_data_in(hs_data_in),
    .hs_data_out(tc_hs_d),
    .hs_write(hs_write),
    .pr_i(tc_pr_i),
    .pr_o(pool_o[0:0])
);

logic        m72_ce, m72_hs, m72_vs, m72_hb, m72_vb;
logic  [7:0] m72_r, m72_g, m72_b, m72_hs_d;
logic signed [15:0] m72_audio_l, m72_audio_r;

m72_board m72
(
    .clk(clk),
    .reset(reset | ~is_m72),
    .pause(pause),
    .variant(variant),
    .machine(game_flags2),
    .sizes(core_byte),
    .ce_pix(m72_ce),
    .in_ports(in_ports),
    .tb_pos(tb_pos),
    .v30_0_i(m72_v30_0_i),
    .v35_0_i(m72_v35_0_i),
    .v35_0_o(v35_0_o),
    .v30_0_o(v30_0_o),
    .z80r_0_i(m72_z80r_0_i),
    .z80r_0_o(z80r_0_o),
    .mcs51_0_i(m72_mcs51_0_i),
    .mcs51_0_o(mcs51_0_o),
    .ym2151_0_i(m72_ym2151_0_i),
    .ym2151_0_o(ym2151_0_o),
    .pic8259_0_i(m72_pic8259_0_i),
    .pic8259_0_o(pic8259_0_o),
    .rstbuf_0_i(m72_rstbuf_0_i),
    .rstbuf_0_o(rstbuf_0_o),
    .m72audio_0_i(m72_m72audio_0_i),
    .m72audio_0_o(m72audio_0_o),
    .mb8421_0_i(m72_mb8421_0_i),
    .mb8421_0_o(mb8421_0_o),
    .upd4701_0_i(m72_upd4701_0_i),
    .upd4701_0_o(upd4701_0_o),
    .upd4701_1_i(m72_upd4701_1_i),
    .upd4701_1_o(upd4701_1_o),
    .rom_a(m72_rom_a),
    .rom_d(rom_d),
    .dr_req(m72_dr_req),
    .dr_addr(m72_dr_addr),
    .dr_gnt(dr_gnt),
    .dr_rdy(dr_rdy),
    .dr_q(dr_q),
    .pr_i(m72_pr_i),
    .pr_o(pool_o),
    .crt_flip(crt_flip),
    .h_adj(h_adj),
    .v_adj(v_adj),
    .video_r(m72_r),
    .video_g(m72_g),
    .video_b(m72_b),
    .video_hs(m72_hs),
    .video_vs(m72_vs),
    .video_hblank(m72_hb),
    .video_vblank(m72_vb),
    .audio_l(m72_audio_l),
    .audio_r(m72_audio_r),
    .hs_address(hs_address),
    .hs_data_in(hs_data_in),
    .hs_data_out(m72_hs_d),
    .hs_write(hs_write)
);

assign ce_pix       = is_tc ? tc_ce : is_m72 ? m72_ce : 1'b0;
assign video_r      = is_tc ? tc_r  : is_m72 ? m72_r  : 8'd0;
assign video_g      = is_tc ? tc_g  : is_m72 ? m72_g  : 8'd0;
assign video_b      = is_tc ? tc_b  : is_m72 ? m72_b  : 8'd0;
assign video_hs     = is_tc ? tc_hs : is_m72 ? m72_hs : 1'b0;
assign video_vs     = is_tc ? tc_vs : is_m72 ? m72_vs : 1'b0;
assign video_hblank = is_tc ? tc_hb : is_m72 ? m72_hb : 1'b1;
assign video_vblank = is_tc ? tc_vb : is_m72 ? m72_vb : 1'b1;
assign audio_l      = is_tc ? tc_audio : is_m72 ? m72_audio_l : 16'sd0;
assign audio_r      = is_tc ? tc_audio : is_m72 ? m72_audio_r : 16'sd0;
assign hs_data_out  = is_tc ? tc_hs_d : is_m72 ? m72_hs_d : 8'd0;

endmodule
