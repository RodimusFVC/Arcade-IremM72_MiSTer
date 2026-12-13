//============================================================================
//  m72_video - Irem M72 family video (Nanao customs): 2 x 64x64 8x8 tilemaps, 16x16 sprites, 2 x 256 palettes
//  Copyright (C) 2026 Rodimus
//  Based on MAME m72_v.cpp (Nicola Salmoria, BSD-3-Clause)
//
//  Raster: 8 MHz pixel clock, 512 x 284, visible x 64-447 / y 0-255. Tile line ln is rendered during raster
//  line ln (from hcnt TRIG_T) into line buffers (pool blocks 16 sprites (4 slots, elastic schedule), 17 tile palette
//  index, 18 tile-over-sprite flag, half = ln[0]) and shown one line later through the palette (blocks 11-13).
//  Tiles: ROM in DDR3; cache = blocks 23-30 (lane n = row n of a tile plane; entry {layer, tile row parity, column,
//  plane}), tags = blocks 31-33 per {layer, row parity, column}. Pass 1 makes every tile of the line present (and
//  prefetches 8 columns of the next tile row per layer); pass 2 draws both layers pixel by pixel with the group / pen
//  priority rules. Sprites: the buffered list (blocks 9 / 10) is walked
//  in order and drawn in list order into block 16, later entries on top (the last entry wins a pixel); sprite rows
//  from DDR3 through a direct-mapped row cache
//  (blocks 34-42).
//  TODO: game flip screen (flipped scroll offsets).
//  M82: FG RAM blocks 4 / 5, BG RAM blocks 2 / 3 (32K words), row scroll blocks 14 / 15 (port B), sprite chip 2 =
//  upper half of 7 / 8 (unbuffered, walked before chip 1 so chip 1 lands on top).
//============================================================================

module m72_video
(
    input  logic        clk,
    input  logic        reset,
    input  logic  [7:0] variant,
    input  logic  [7:0] machine,
    input  logic  [7:0] sizes,
    output logic        ce_pix,
    output logic  [8:0] hcnt,
    output logic  [8:0] vcnt,
    output logic        line_start,

    input  logic [15:0] scroll_fy,
    input  logic [15:0] scroll_fx,
    input  logic [15:0] scroll_by,
    input  logic [15:0] scroll_bx,
    input  logic        flip,
    input  logic        video_off,
    input  logic        crt_flip,
    input  logic        dma_go,
    input  logic        m82_large,                  // M82 port 8C bit 6: BG map 128 x 64 (row * 256 + column)
    input  logic        m82_rsc,                    // M82 port 8E: BG row scroll on

    output logic  [1:0]       dr_req,               // 0 tiles, 1 sprites
    output logic  [1:0][24:0] dr_addr,
    input  logic  [1:0]       dr_gnt,
    input  logic  [1:0]       dr_rdy,
    input  logic [63:0]       dr_q,

    output ram_pool_pkg::pram_i_t [42:0] pr_i,
    input  ram_pool_pkg::pram_o_t [42:0] pr_o,

    output logic  [7:0] video_r,
    output logic  [7:0] video_g,
    output logic  [7:0] video_b,
    output logic        video_hs,
    output logic        video_vs,
    output logic        video_hblank,
    output logic        video_vblank
);

localparam logic [8:0] TRIG_H = 9'd128;             // sprite line 0 starts here (raster line 283)

localparam logic [24:0] SPR_BASE = 25'h110000;
localparam logic [24:0] SPR2_BASE = 25'h210000;      // M82 sprite chip 2 (512K, plane = 128K)
localparam logic [24:0] T0_BASE  = 25'h2D0000;
localparam logic [24:0] T1_BASE  = 25'h3D0000;

// ------------------------------------------------------------------ board configuration
wire m82   = variant == 8'd3;
logic bg_lg;                                         // M82 large BG map, latched per line (live or logged)
wire fmt82 = variant == 8'd3 || variant == 8'd4 || variant == 8'd5 || variant == 8'd6;   // M82 / M84 / M84 V35 / M85 tile format
wire bg_t1 = variant == 8'd1 || variant == 8'd7 || (variant == 8'd2 && machine == 8'd2);   // BG from tiles1: M72, M81 xmultipl (J3 = W)
logic [8:0] dx_f, dx_b;
always_comb begin
    dx_f = 9'd0; dx_b = 9'd0;
    case (variant)
        8'd2: begin dx_f = 9'd4; dx_b = 9'd6; end                       // M81 (hharry / xmultipl / dbreed)
        8'd3: begin dx_f = 9'd4; dx_b = 9'd6; end                       // M82 (6 - 256 = 6 mod 512 on a 512 map)
        8'd4: begin dx_f = 9'd4; dx_b = (machine == 8'd2) ? 9'd6 : 9'd4; end    // M84 rtype2 / hharryu
        8'd5: begin dx_f = 9'd4; dx_b = 9'd6; end                       // M84 V35 board (cosmccop: hharryu offsets)
        8'd6: begin dx_f = 9'd6; dx_b = 9'd6; end                       // M85 poundfor
        default: ;
    endcase
end
wire [19:0] q_t0  = 20'h08000 << sizes[1:0];        // tile plane = a quarter of the region
wire [19:0] q_t1  = 20'h08000 << sizes[3:2];
wire [19:0] q_spr = 20'h20000 << sizes[4];
wire [15:0] tmask0 = (16'(q_t0[19:3] - 17'd1));       // tile codes per set
wire [15:0] tmask1 = (16'(q_t1[19:3] - 17'd1));
wire [15:0] smask  = (16'(q_spr[19:5] - 15'd1));

// ------------------------------------------------------------------ timing
logic [2:0] ph;
always_ff @(posedge clk) begin
    if (reset) begin ph <= 3'd0; hcnt <= 9'd0; vcnt <= 9'd0; end
    else begin
        ph <= (ph == 3'd5) ? 3'd0 : ph + 3'd1;
        if (ph == 3'd5) begin
            hcnt <= hcnt + 9'd1;
            if (hcnt == 9'd511) vcnt <= (vcnt == 9'd283) ? 9'd0 : vcnt + 9'd1;
        end
    end
end
assign ce_pix = ph == 3'd5;
always_ff @(posedge clk) line_start <= ph == 3'd5 && hcnt == 9'd511;

// Line L is rendered during raster line L (registers sampled at its start, hcnt 1: a write made anywhere in line L - 1,
// e.g. by the raster-interrupt handler, applies from line L) and shown one line later, at raster line L + 1 (display
// line dv = vcnt - 1). Blanking and sync follow the display line, so the picture keeps its place; the CPU's raster /
// vblank interrupts stay on vcnt. Sampling at hcnt 128 of the line before missed the raster handler's scroll writes
// (they land around hcnt 150-180): split lines flickered.
localparam logic [8:0] TRIG_T = 9'd1;
wire trig = ph == 3'd5 && hcnt == TRIG_T && vcnt < 9'd256;
// Line 0's tile row is never prefetched (the per-line prefetch fetches the row after the current one), so its render
// starts with a cold cache. A tile-engine-only warm-up pass for line 0 runs at WARM_V (vblank; it writes the
// line-buffer half no visible line reads then); the real render at raster line 0 then finds a warm cache.
localparam logic [8:0] WARM_V = 9'd276;
wire trig_w = ph == 3'd5 && hcnt == TRIG_T && vcnt == WARM_V;
wire [8:0] trig_ln = (vcnt == WARM_V) ? 9'd0 : vcnt;
wire [8:0] dv = (vcnt == 9'd0) ? 9'd283 : vcnt - 9'd1;     // display line being scanned

// Flip Screen register log (pool block 19, 5 bytes x 256 lines x 2 frames): each line's registers, as its render
// samples them, are written for the frame in progress (lg_wb). With Flip Screen on, display line L is drawn from
// source line 255 - L with the registers that line had in the previous frame (read during the raster line before),
// so a picture with mid-frame scroll changes (status bars) turns over whole, one frame late.
logic        lg_wb;                                 // log half of the frame in progress (toggles at raster line 283)
logic [39:0] lg_w;                                  // registers being written
logic  [2:0] lg_wn;                                 // bytes left to write
logic  [7:0] lg_wl;
logic [39:0] lg_r;                                  // logged registers for the next line (Flip Screen)
logic  [2:0] lg_rn;
logic  [7:0] lg_rl;
logic        lg_rv;
wire  [8:0]  lg_next = (vcnt == 9'd283) ? 9'd0 : vcnt + 9'd1;
wire  [39:0] lg_live = {m82_rsc, m82_large, scroll_bx[9:0], scroll_by[8:0], scroll_fx[8:0], scroll_fy[8:0], 1'b0};
always_ff @(posedge clk) begin
    if (reset) begin lg_wb <= 1'b0; lg_wn <= 3'd0; lg_rn <= 3'd0; lg_rv <= 1'b0; end
    else begin
        if (ph == 3'd5 && hcnt == 9'd0 && vcnt == 9'd283) lg_wb <= ~lg_wb;
        if (trig) begin lg_w <= lg_live; lg_wl <= trig_ln[7:0]; lg_wn <= 3'd5; end
        else if (lg_wn != 3'd0) begin lg_w <= lg_w >> 8; lg_wn <= lg_wn - 3'd1; end
        // read the next line's logged registers (source line 255 - next) at hcnt 300; q one clock after the address
        lg_rv <= lg_rn != 3'd0;
        if (ph == 3'd5 && hcnt == 9'd300 && lg_next < 9'd256) begin lg_rn <= 3'd5; lg_rl <= 8'd255 - lg_next[7:0]; end
        else if (lg_rn != 3'd0) lg_rn <= lg_rn - 3'd1;
        if (lg_rv) lg_r <= {pr_o[19].b_q, lg_r[39:8]};
    end
end

// ------------------------------------------------------------------ pool port drivers (merged below)
ram_pool_pkg::pram_i_t [42:0] so_i, tl_i, sp_i, dm_i;

// ------------------------------------------------------------------ scan-out
wire  [8:0] sx_rd = crt_flip ? 9'd511 - hcnt : hcnt;
logic [8:0] pal_a;
logic [7:0] r_n, g_n, b_n;

always_comb begin
    so_i = '0;
    so_i[16].a_addr = {5'd0, dv[1:0], sx_rd};      // sprite line buffer: 4 line slots (elastic sprite schedule)
    for (int k = 17; k <= 18; k++) so_i[k].a_addr = {6'd0, dv[0], sx_rd};
    so_i[16].a_we = ph == 3'd2;                     // sprite line buffer: cleared behind the read
    for (int k = 11; k <= 13; k++) so_i[k].b_addr = {7'd0, pal_a};
end

function automatic logic [7:0] pal5(input logic [4:0] v);
    return {v, v[4:2]};
endfunction

always_ff @(posedge clk) begin
    if (ph == 3'd1) begin                           // line buffer q: sprite over tile unless the tile pixel wins
        if (pr_o[16].a_q[3:0] != 4'd0 && !pr_o[18].a_q[0]) pal_a <= {1'b0, pr_o[16].a_q};
        else                                             pal_a <= {1'b1, pr_o[17].a_q};
    end
    if (ph == 3'd3) begin
        r_n <= pal5(pr_o[11].b_q[4:0]);
        g_n <= pal5(pr_o[12].b_q[4:0]);
        b_n <= pal5(pr_o[13].b_q[4:0]);
    end
    if (ph == 3'd5) begin : b_1
        logic vis;
        vis = hcnt >= 9'd64 && hcnt < 9'd448 && dv < 9'd256;
        video_r <= (vis && !video_off) ? r_n : 8'd0;
        video_g <= (vis && !video_off) ? g_n : 8'd0;
        video_b <= (vis && !video_off) ? b_n : 8'd0;
        video_hblank <= !(hcnt >= 9'd64 && hcnt < 9'd448);
        video_vblank <= dv >= 9'd256;
        video_hs <= hcnt >= 9'd472 && hcnt < 9'd504;   // #unverified (no schematic): 4 us
        video_vs <= dv >= 9'd268 && dv < 9'd271;
    end
end

// ------------------------------------------------------------------ sprite DMA (dmaon_w: sprite RAM -> buffer)
// The buffer has two halves: the DMA fills the idle one and makes it current when done. Flip Screen draws the
// previous frame's list (sb_prev = the half current during the last frame) to match the register log's frame.
logic [9:0] dk;
logic       dma_on;
logic       sb_cur, sb_fr, sb_prev;
always_ff @(posedge clk) begin
    if (reset) begin dma_on <= 1'b0; dk <= 10'd0; sb_cur <= 1'b0; end
    else if (dma_go) begin dma_on <= 1'b1; dk <= 10'd0; end
    else if (dma_on) begin
        dk <= dk + 10'd1;
        if (dk == 10'd512) begin dma_on <= 1'b0; sb_cur <= ~sb_cur; end
    end
end
always_comb begin
    dm_i = '0;
    if (dma_on) begin                               // only while copying: M82 sprite chip 2 reads this port otherwise
        dm_i[7].b_addr = {7'd0, dk[8:0]};
        dm_i[8].b_addr = {7'd0, dk[8:0]};
    end
    dm_i[9].a_addr  = {6'd0, ~sb_cur, dk[8:0] - 9'd1};
    dm_i[10].a_addr = {6'd0, ~sb_cur, dk[8:0] - 9'd1};
    dm_i[9].a_d  = pr_o[7].b_q;
    dm_i[10].a_d = pr_o[8].b_q;
    dm_i[9].a_we  = dma_on && dk != 10'd0;
    dm_i[10].a_we = dma_on && dk != 10'd0;
end

// ================================================================== tile engine
typedef enum logic [3:0] { T_IDLE, T_P1A, T_P1B, T_MREQ, T_MGNT, T_P1W, T_P2, T_DONE } tst_t;
tst_t       tst;
logic [8:0] ln_src;
logic       ln_half;
logic [5:0] tr   [0:1];
logic [2:0] fy   [0:1];
logic [6:0] c0   [0:1];                             // first column (7 bits: M82 large BG)
logic [2:0] fx0  [0:1];

// pass 1 item k: 0-48 FG row tr, 49-97 BG row tr, 98-105 FG next row, 106-113 BG next row
logic [6:0] k1;
logic       it_l;
logic [5:0] it_r;
logic [6:0] it_c;
always_comb begin
    if (k1 < 7'd49)       begin it_l = 1'b0; it_r = tr[0];        it_c = c0[0] + (7'(k1));              end
    else if (k1 < 7'd98)  begin it_l = 1'b1; it_r = tr[1];        it_c = c0[1] + (7'(k1 - 7'd49));      end
    else if (k1 < 7'd106) begin it_l = 1'b0; it_r = tr[0] + 6'd1; it_c = {c0[0][6], {ln_src[2:0], 3'd0} + (6'(k1 - 7'd98))}; end
    else                  begin it_l = 1'b1; it_r = tr[1] + 6'd1; it_c = {c0[1][6], {ln_src[2:0], 3'd0} + (6'(k1 - 7'd106))}; end
end

logic        p1_l;
logic  [5:0] p1_r;
logic  [6:0] p1_c;
logic [15:0] p1_code;
logic  [1:0] mq;                                    // plane being requested
// fill FIFO: cache entry index of each tile row read in flight
logic  [9:0] tf_idx [0:15];
logic  [3:0] tf_wp, tf_rp;
logic  [4:0] tf_n;

wire [15:0] vq_f = m82 ? {pr_o[5].b_q, pr_o[4].b_q} : {pr_o[4].b_q, pr_o[3].b_q};
wire [15:0] vq_b = m82 ? {pr_o[3].b_q, pr_o[2].b_q} : {pr_o[6].b_q, pr_o[5].b_q};
// video RAM word addresses: 64 x 64 maps = row * 128 + column * 2 + word, M82 large BG = row * 512 + column * 2 + word
function automatic logic [15:0] va(input logic lg, input logic [5:0] r, input logic [6:0] c, input logic w);
    return lg ? {1'b0, r, 1'b0, c, w} : {3'd0, r, c[5:0], w};
endfunction
// M82 row scroll: BG scroll x of screen line s = row scroll RAM [(s + 128) & 511]
wire  [8:0] rs_ln = (crt_flip ? 9'd255 - trig_ln : trig_ln) + 9'd128;
wire [15:0] rsc_q = {pr_o[15].b_q, pr_o[14].b_q};
wire [15:0] p1_w = it_l ? vq_b : vq_f;              // item k1's code (q in T_P1B)
wire [15:0] p1_cd = (fmt82 ? p1_w : {2'b00, p1_w[13:0]}) & ((it_l && bg_t1) ? tmask1 : tmask0);
wire        p1_hit = pr_o[33].a_q[0] && {pr_o[32].a_q, pr_o[31].a_q} == p1_cd;
wire [24:0] t_base = (p1_l && bg_t1) ? T1_BASE : T0_BASE;
wire [19:0] t_q    = (p1_l && bg_t1) ? q_t1 : q_t0;

// rom_rows: req = one-clock pulse, addr held until gnt, at most one request waiting for its gnt. A request's FIFO
// entry is latched with the pulse and pushed on its gnt whatever state the engine is in by then (a new line may have
// restarted it), so the fill count never loses a row.
logic        tw_g;                                  // a tile request waits for its gnt
logic [24:0] trq_addr;
logic  [9:0] trq_idx;
wire  [24:0] t_addr_now = t_base + (25'(t_q * mq)) + {6'd0, p1_code, 3'd0};
assign dr_req[0]  = tst == T_MREQ && tf_n < 5'd15 && !tw_g;
assign dr_addr[0] = tw_g ? trq_addr : t_addr_now;

// pass 2: per-layer tile queue (2 deep): plane bytes, colour, group, flip x
logic [8:0] x2;                                     // bitmap x 64-447
logic       x2ph;
logic [2:0] fxl  [0:1];                             // pixel within the current tile
logic [1:0] qn   [0:1];                             // tiles in the queue
logic [31:0] qpl [0:1][0:1];
logic [3:0]  qco [0:1][0:1];
logic [1:0]  qgr [0:1][0:1];
logic        qfx [0:1][0:1];
logic        qrd [0:1];                             // queue read pointer
// fetch unit per layer
logic [2:0]  fs   [0:1];
logic [6:0]  fc   [0:1];                            // next column to fetch
logic [15:0] fcode[0:1];
logic [15:0] fattr[0:1];
logic [2:0]  frow [0:1];
logic [31:0] fpl  [0:1];
logic [6:0]  fcnt [0:1];                            // tiles fetched

function automatic logic [3:0] tpen(input logic [31:0] pl, input logic [2:0] bx);
    // plane q byte = pl[8q +: 8], pixel bx = bit 7 - bx; pen bit q = plane q (quarter 3 = pen MSB)
    return {pl[24 + 7 - bx], pl[16 + 7 - bx], pl[8 + 7 - bx], pl[7 - bx]};
endfunction

// current pixel of each layer
logic [3:0] pen_l [0:1];
logic [3:0] col_l [0:1];
logic [1:0] grp_l [0:1];
always_comb begin
    for (int l = 0; l < 2; l++) begin : b_2
        logic [2:0] bx;
        bx = qfx[l][qrd[l]] ? 3'd7 - fxl[l] : fxl[l];
        pen_l[l] = tpen(qpl[l][qrd[l]], bx);
        col_l[l] = qco[l][qrd[l]];
        grp_l[l] = qgr[l][qrd[l]];
    end
end

// Display order: bg low, fg low, bg high, fg high (bg group 2 shown as low); sprites are hidden by high pixels
// (bg groups 1-3 with their high pens, group 2 included; fg high)
logic [7:0] mix_idx;
logic       mix_blk;
always_comb begin : b_3
    logic fl0, fl1, bl0, bpr;
    logic [3:0] pf, pb;
    pf = pen_l[0]; pb = pen_l[1];
    case (grp_l[0])
        2'd0:    begin fl0 = 1'b0;     fl1 = pf != 4'd0; end
        2'd1:    begin fl0 = pf[3];    fl1 = !pf[3] && pf != 4'd0; end
        default: begin fl0 = pf != 4'd0; fl1 = 1'b0; end
    endcase
    case (grp_l[1])
        2'd0:    begin bl0 = 1'b0;      bpr = 1'b0; end
        2'd1:    begin bl0 = pb[3];     bpr = pb[3]; end
        2'd2:    begin bl0 = m82 && pb != 4'd0; bpr = pb != 4'd0; end   // M72 / M84: drawn low, hides sprites
        default: begin bl0 = pb != 4'd0; bpr = pb != 4'd0; end
    endcase
    if (fl0)      mix_idx = {col_l[0], pf};
    else if (bl0) mix_idx = {col_l[1], pb};
    else if (fl1) mix_idx = {col_l[0], pf};
    else          mix_idx = {col_l[1], pb};
    mix_blk = fl0 | bpr;
end

wire q_ok0 = qn[0] != 2'd0;
wire q_ok1 = qn[1] != 2'd0;

always_comb begin
    tl_i = '0;
    // Flip Screen log: write port A, read port B
    tl_i[19].a_addr = {4'd0, 3'd5 - lg_wn, lg_wb, lg_wl};
    tl_i[19].a_d    = lg_w[7:0];
    tl_i[19].a_we   = lg_wn != 3'd0;
    tl_i[19].b_addr = {4'd0, 3'd5 - lg_rn, ~lg_wb, lg_rl};
    // pass 1: vram code reads (port B), tags (port A)
    if (tst == T_P1A || tst == T_P1B) begin
        if (m82) begin
            tl_i[4].b_addr = va(1'b0, it_r, it_c, 1'b0); tl_i[5].b_addr = va(1'b0, it_r, it_c, 1'b0);
            tl_i[2].b_addr = va(bg_lg, it_r, it_c, 1'b0); tl_i[3].b_addr = va(bg_lg, it_r, it_c, 1'b0);
        end else begin
            tl_i[3].b_addr = va(1'b0, it_r, it_c, 1'b0); tl_i[4].b_addr = va(1'b0, it_r, it_c, 1'b0);
            tl_i[5].b_addr = va(1'b0, it_r, it_c, 1'b0); tl_i[6].b_addr = va(1'b0, it_r, it_c, 1'b0);
        end
        for (int k = 31; k <= 33; k++) tl_i[k].a_addr = {8'd0, it_l, it_r[0], it_c[5:0]};
    end
    if (m82) begin tl_i[14].b_addr = {7'd0, rs_ln}; tl_i[15].b_addr = {7'd0, rs_ln}; end
    if (tst == T_MGNT && mq == 2'd3 && dr_gnt[0]) begin       // tag written with the last plane's request
        for (int k = 31; k <= 33; k++) tl_i[k].a_addr = {8'd0, p1_l, p1_r[0], p1_c[5:0]};
        tl_i[31].a_d = p1_code[7:0]; tl_i[32].a_d = p1_code[15:8]; tl_i[33].a_d = 8'd1;
        for (int k = 31; k <= 33; k++) tl_i[k].a_we = 1'b1;
    end
    // fills: 8 lanes at once
    if (dr_rdy[0]) begin
        for (int k = 0; k < 8; k++) begin
            tl_i[23 + k].a_addr = {6'd0, tf_idx[tf_rp]};
            tl_i[23 + k].a_d    = dr_q[8*k +: 8];
            tl_i[23 + k].a_we   = 1'b1;
        end
    end
    // pass 2 fetch: vram via port B, cache FG port A / BG port B
    if (tst == T_P2) begin
        if (m82) begin
            tl_i[4].b_addr = va(1'b0, tr[0], fc[0], fs[0] == 3'd1); tl_i[5].b_addr = va(1'b0, tr[0], fc[0], fs[0] == 3'd1);
            tl_i[2].b_addr = va(bg_lg, tr[1], fc[1], fs[1] == 3'd1); tl_i[3].b_addr = va(bg_lg, tr[1], fc[1], fs[1] == 3'd1);
        end else begin
            tl_i[3].b_addr = va(1'b0, tr[0], fc[0], fs[0] == 3'd1); tl_i[4].b_addr = va(1'b0, tr[0], fc[0], fs[0] == 3'd1);
            tl_i[5].b_addr = va(1'b0, tr[1], fc[1], fs[1] == 3'd1); tl_i[6].b_addr = va(1'b0, tr[1], fc[1], fs[1] == 3'd1);
        end
        for (int k = 0; k < 8; k++) begin
            tl_i[23 + k].a_addr = {6'd0, 1'b0, tr[0][0], fc[0][5:0], 2'(fs[0] - 3'd3)};
            tl_i[23 + k].b_addr = {6'd0, 1'b1, tr[1][0], fc[1][5:0], 2'(fs[1] - 3'd3)};
        end
        tl_i[17].b_addr = {6'd0, ln_half, x2}; tl_i[18].b_addr = {6'd0, ln_half, x2};
        tl_i[17].b_d = mix_idx; tl_i[18].b_d = {7'd0, mix_blk};
        tl_i[17].b_we = x2ph && q_ok0 && q_ok1; tl_i[18].b_we = x2ph && q_ok0 && q_ok1;
    end
end

// cache lane of the row being fetched (flip y applied)
wire [7:0] lane_a [0:7];
wire [7:0] lane_b [0:7];
genvar gl;
generate for (gl = 0; gl < 8; gl++) begin : g_lane
    assign lane_a[gl] = pr_o[23 + gl].a_q;
    assign lane_b[gl] = pr_o[23 + gl].b_q;
end endgenerate

always_ff @(posedge clk) begin
    if (reset) begin
        tst <= T_IDLE; tf_wp <= 4'd0; tf_rp <= 4'd0; tf_n <= 5'd0; tw_g <= 1'b0;
    end else begin
        // fill FIFO pop
        if (dr_rdy[0]) tf_rp <= tf_rp + 4'd1;
        tf_n <= tf_n + {4'd0, dr_gnt[0]} - {4'd0, dr_rdy[0]};
        if (dr_req[0]) begin tw_g <= 1'b1; trq_addr <= t_addr_now; trq_idx <= {p1_l, p1_r[0], p1_c[5:0], mq}; end
        if (dr_gnt[0]) begin
            tw_g <= 1'b0;
            tf_idx[tf_wp] <= trq_idx;
            tf_wp <= tf_wp + 4'd1;
        end

        if (trig || trig_w) begin
            ln_src  <= crt_flip ? 9'd255 - trig_ln : trig_ln;
            ln_half <= trig_ln[0];
            tst <= T_P1A; k1 <= 7'd0;
            begin : b_4
                logic [8:0] s, ty_f, ty_b, tx_f, tx_b;
                logic [9:0] tx_l;
                logic [15:0] bx;
                logic [39:0] rg;
                logic        lg;
                s = crt_flip ? 9'd255 - trig_ln : trig_ln;
                rg = (crt_flip && !trig_w) ? lg_r : lg_live;   // Flip Screen: the source line's registers, last frame
                lg = m82 && rg[38];
                bg_lg <= lg;
                bx = (m82 && rg[39]) ? rsc_q : {6'd0, rg[37:28]};
                // tilemap = screen + scroll - per-board offset (x: dx, y: -128); M82 large BG: scroll 256 + x, dx 4
                ty_f = s + rg[9:1] + 9'd128;
                ty_b = s + rg[27:19] + 9'd128;
                tx_f = 9'd64 + rg[18:10] - dx_f;
                tx_b = 9'd64 + bx[8:0] - dx_b;
                tx_l = 10'd64 + 10'd256 + bx[9:0] - 10'd4;
                tr[0] <= ty_f[8:3]; fy[0] <= ty_f[2:0]; c0[0] <= {1'b0, tx_f[8:3]}; fx0[0] <= tx_f[2:0];
                tr[1] <= ty_b[8:3]; fy[1] <= ty_b[2:0];
                if (lg) begin c0[1] <= tx_l[9:3]; fx0[1] <= tx_l[2:0]; end
                else begin c0[1] <= {1'b0, tx_b[8:3]}; fx0[1] <= tx_b[2:0]; end
            end
        end else begin
            case (tst)
                T_P1A: tst <= T_P1B;                    // addresses out for item k1
                T_P1B: begin                            // q for item k1
                    p1_l <= it_l; p1_r <= it_r; p1_c <= it_c; p1_code <= p1_cd;
                    if (p1_hit) begin
                        if (k1 == 7'd113) tst <= T_P1W;
                        else begin k1 <= k1 + 7'd1; tst <= T_P1A; end
                    end else begin mq <= 2'd0; tst <= T_MREQ; end
                end
                T_MREQ: if (dr_req[0]) tst <= T_MGNT;
                T_MGNT: if (dr_gnt[0]) begin
                    if (mq == 2'd3) begin
                        if (k1 == 7'd113) tst <= T_P1W;
                        else begin k1 <= k1 + 7'd1; tst <= T_P1A; end
                    end else begin mq <= mq + 2'd1; tst <= T_MREQ; end
                end
                T_P1W: if (tf_n == 5'd0 && !dr_rdy[0] && !tw_g) begin   // every fill written: pass 2
                    tst <= T_P2; x2 <= 9'd64; x2ph <= 1'b0;
                    for (int l = 0; l < 2; l++) begin
                        qn[l] <= 2'd0; qrd[l] <= 1'b0; fs[l] <= 3'd0; fc[l] <= c0[l]; fcnt[l] <= 7'd0;
                        fxl[l] <= fx0[l];
                    end
                end
                T_P2: begin
                    // fetch units: fs 0 code addr, 1 attr addr / code q, 2 attr q, 3-6 plane addr, 4-7 plane q, 7 push
                    for (int l = 0; l < 2; l++) begin : b_5
                        logic [15:0] vq, at;
                        logic [7:0]  lq;
                        logic        fyp;
                        vq = l ? vq_b : vq_f;
                        lq = l ? lane_b[frow[l]] : lane_a[frow[l]];
                        case (fs[l])
                            3'd0: if (qn[l] != 2'd2 && fcnt[l] != 7'd50) fs[l] <= 3'd1;
                            3'd1: begin fcode[l] <= vq; fs[l] <= 3'd2; end
                            3'd2: begin
                                at = vq; fattr[l] <= vq;
                                fyp = fmt82 ? at[6] : fcode[l][15];
                                frow[l] <= fyp ? 3'd7 - fy[l] : fy[l];
                                fs[l] <= 3'd3;
                            end
                            3'd3: fs[l] <= 3'd4;
                            3'd4: begin fpl[l][7:0]   <= lq; fs[l] <= 3'd5; end
                            3'd5: begin fpl[l][15:8]  <= lq; fs[l] <= 3'd6; end
                            3'd6: begin fpl[l][23:16] <= lq; fs[l] <= 3'd7; end
                            3'd7: begin : b_6
                                logic wq;
                                wq = qrd[l] ^ qn[l][0];
                                qpl[l][wq] <= {lq, fpl[l][23:0]};
                                qco[l][wq] <= fattr[l][3:0];
                                qgr[l][wq] <= fmt82 ? fattr[l][8:7] : fattr[l][7:6];
                                qfx[l][wq] <= fmt82 ? fattr[l][5] : fcode[l][14];
                                fc[l] <= fc[l] + 7'd1; fcnt[l] <= fcnt[l] + 7'd1;
                                fs[l] <= 3'd0;
                            end
                        endcase
                    end
                    // pixel stepper: 2 clocks per pixel, both layers' current tiles present
                    if (q_ok0 && q_ok1) begin
                        x2ph <= ~x2ph;
                        if (x2ph) begin
                            x2 <= x2 + 9'd1;
                            for (int l = 0; l < 2; l++) begin
                                fxl[l] <= fxl[l] + 3'd1;
                                if (fxl[l] == 3'd7) qrd[l] <= ~qrd[l];
                            end
                            if (x2 == 9'd447) tst <= T_DONE;
                        end
                    end
                    // queue counts: push at fs 7, pop at a tile end
                    for (int l = 0; l < 2; l++)
                        qn[l] <= qn[l] + {1'b0, fs[l] == 3'd7} - {1'b0, q_ok0 && q_ok1 && x2ph && fxl[l] == 3'd7};
                end
                T_DONE: tst <= T_IDLE;
                default: tst <= T_IDLE;
            endcase
        end
    end
end

// ================================================================== sprite engine
typedef enum logic [3:0] { P_IDLE, P_EA = 4'd3, P_EB, P_STRIP, P_CA, P_CB, P_MREQ, P_MGNT, P_MW, P_DRAW } pst_t;
pst_t       pst;
logic [7:0] le;                                     // list walk entry
logic [2:0] ew;                                     // entry word being read
logic [15:0] ewd [0:3];
logic [3:0] sxc, sw;                                // strip column, width
logic [15:0] scode;
logic [3:0] srr;
logic        sfx;
logic [3:0]  scol;
logic signed [11:0] ssx;
logic [2:0]  cj;                                    // check row j: plane j[2:1], half j[0]
logic [7:0]  cmiss;
logic [7:0]  pb [0:7];                              // the strip's 8 bytes (plane, half)
logic [3:0]  dpx;
logic [2:0]  mj;
logic  [9:0] sf_idx [0:7];
logic  [7:0] sf_tag [0:7];
logic  [2:0] sf_wp, sf_rp;
logic  [3:0] sf_n;
logic  [1:0] ln_half_s;                              // sprite line-buffer slot
logic  [8:0] ln_src_s;
logic        chip2;                                 // M82: walking sprite chip 2 (before chip 1)
logic  [3:0] syy;                                   // sprite row (16 px) of the line, flip y applied
// Elastic line schedule: the sprite line buffer has 4 line slots (slot = line[1:0]); display line X is scanned at
// raster line X + 1. Line X may start once its slot is free (the scan of line X - 4, at raster line X - 3, has passed
// pixel 447; X = 2 / 3: slots read at raster lines 283 / 0) and line X - 1 is done; it is cut off when its own scan
// starts (raster line X + 1, hcnt 64). A heavy line borrows the time of up to three lighter lines before it. Line 0
// starts at vblank line 283 (TRIG_H), after the CPU's vblank writes (chip 2 RAM is read live).
logic  [8:0] s_next;                                // next line to render (256 = none until line 0)
logic  [8:0] s_cur;                                 // line being rendered
logic        s_abort;                               // cut off at its deadline (one clock)
wire         s_sync = ph == 3'd5 && hcnt == TRIG_H && vcnt == 9'd283;
wire         s_late = vcnt == s_next + 9'd1 && hcnt >= 9'd64;
wire         s_open = (s_next == 9'd1) ? (vcnt == 9'd283 || vcnt <= 9'd1 || (vcnt == 9'd2 && hcnt < 9'd64))
                    : (s_next == 9'd2) ? ((vcnt == 9'd283 && hcnt >= 9'd448) || vcnt <= 9'd2 || (vcnt == 9'd3 && hcnt < 9'd64))
                    : (s_next == 9'd3) ? ((vcnt == 9'd0 && hcnt >= 9'd448) || (vcnt >= 9'd1 && vcnt <= 9'd3) ||
                                          (vcnt == 9'd4 && hcnt < 9'd64))
                    : ((vcnt == s_next - 9'd3 && hcnt >= 9'd448) || (vcnt > s_next - 9'd3 && vcnt <= s_next) ||
                       (vcnt == s_next + 9'd1 && hcnt < 9'd64));
logic        dma_q;

// entry word: sprite buffer (chip 1), or M82 chip 2 RAM (upper half of 7 / 8, read while the DMA is idle)
wire [15:0] bq = chip2 ? {pr_o[8].b_q, pr_o[7].b_q} : {pr_o[10].b_q, pr_o[9].b_q};
wire        e_stall = chip2 && (dma_on || dma_q);
// row of check j: rowno = c * 4 + half * 2 + rr[3]; cache tag = {chip 2, rowno[14:8]} + 1 (0 = empty)
// code of strip column sxc (flip x: columns right to left): entry code + row + 8 * column
wire [15:0] scode_x = (scode + {9'd0, (sfx ? sw - 4'd1 - sxc : sxc), 3'd0}) & (chip2 ? 16'h0FFF : smask);
wire [16:0] s_rowno = {scode_x[14:0], cj[0], srr[3]};
wire  [9:0] s_idx   = {cj[2:1], s_rowno[7:0]};
wire  [7:0] s_tagv  = {chip2, s_rowno[14:8]} + 8'd1;
wire [16:0] m_rowno = {scode_x[14:0], mj[0], srr[3]};

logic        sw_g;                                  // a sprite request waits for its gnt (as the tile side)
logic [24:0] srq_addr;
logic  [9:0] srq_idx;
logic  [7:0] srq_tag;
wire  [24:0] s_addr_now = chip2 ? SPR2_BASE + (25'(20'h20000 * mj[2:1])) + {5'd0, m_rowno, 3'd0}
                                 : SPR_BASE + (25'(q_spr * mj[2:1])) + {5'd0, m_rowno, 3'd0};
assign dr_req[1]  = pst == P_MREQ && cmiss[mj] && sf_n < 4'd7 && !sw_g;
assign dr_addr[1] = sw_g ? srq_addr : s_addr_now;

always_comb begin
    sp_i = '0;
    sp_i[9].b_addr  = {6'd0, crt_flip ? sb_prev : sb_cur, le[6:0], ew[0], ew[1]};   // read order: word 0 (y), 2 (size), 1 (code), 3 (x)
    sp_i[10].b_addr = sp_i[9].b_addr;
    if (chip2 && !dma_on) begin
        sp_i[7].b_addr = {6'd0, 1'b1, le[6:0], ew[0], ew[1]};
        sp_i[8].b_addr = sp_i[7].b_addr;
    end
    for (int k = 34; k <= 42; k++) sp_i[k].b_addr = {6'd0, s_idx};
    if (dr_rdy[1]) begin
        for (int k = 0; k < 8; k++) begin
            sp_i[34 + k].a_addr = {6'd0, sf_idx[sf_rp]};
            sp_i[34 + k].a_d    = dr_q[8*k +: 8];
            sp_i[34 + k].a_we   = 1'b1;
        end
        sp_i[42].a_addr = {6'd0, sf_idx[sf_rp]};
        sp_i[42].a_d    = sf_tag[sf_rp];
        sp_i[42].a_we   = 1'b1;
    end
    // draw: pixel dpx of the strip
    begin : b_7
        logic [3:0] bit_, pen;
        logic signed [11:0] X;
        bit_ = sfx ? 4'd15 - dpx : dpx;
        pen = {pb[{2'd3, bit_[3]}][3'd7 - bit_[2:0]], pb[{2'd2, bit_[3]}][3'd7 - bit_[2:0]],
               pb[{2'd1, bit_[3]}][3'd7 - bit_[2:0]], pb[{2'd0, bit_[3]}][3'd7 - bit_[2:0]]};
        X = ssx + (12'(16 * sxc)) + (12'(dpx));
        sp_i[16].b_addr = {5'd0, ln_half_s, X[8:0]};
        sp_i[16].b_d    = {scol, pen};
        sp_i[16].b_we   = pst == P_DRAW && pen != 4'd0 && X >= 12'sd64 && X < 12'sd448;
    end
end

always_ff @(posedge clk) begin
    if (reset) begin
        pst <= P_IDLE; sf_wp <= 3'd0; sf_rp <= 3'd0; sf_n <= 4'd0; sw_g <= 1'b0; chip2 <= 1'b0;
        s_next <= 9'd256; s_cur <= 9'd0; s_abort <= 1'b0;
    end else begin
        dma_q <= dma_on;
        s_abort <= 1'b0;
        if (dr_rdy[1]) sf_rp <= sf_rp + 3'd1;
        sf_n <= sf_n + {3'd0, dr_gnt[1]} - {3'd0, dr_rdy[1]};
        if (dr_req[1]) begin
            sw_g <= 1'b1; srq_addr <= s_addr_now; srq_idx <= {mj[2:1], m_rowno[7:0]}; srq_tag <= {chip2, m_rowno[14:8]} + 8'd1;
        end
        if (dr_gnt[1]) begin
            sw_g <= 1'b0;
            sf_idx[sf_wp] <= srq_idx;
            sf_tag[sf_wp] <= srq_tag;
            sf_wp <= sf_wp + 3'd1;
        end

        if (s_sync) begin                           // line 0: fixed start (anything still running is cut off)
            s_abort <= pst != P_IDLE;
            sb_fr <= sb_cur; sb_prev <= sb_fr;      // buffer half of this frame / of the previous one
            pst <= P_EA; le <= 8'd0; chip2 <= m82;
            s_cur <= 9'd0; s_next <= 9'd1;
            ln_half_s <= 2'd0;
            ln_src_s  <= crt_flip ? 9'd255 : 9'd0;
        end else if (pst != P_IDLE && vcnt == s_cur + 9'd1 && hcnt >= 9'd64) begin   // deadline: the scan reads this line
            s_abort <= 1'b1;
            pst <= P_IDLE;
        end else if (pst == P_IDLE && s_next != 9'd256) begin
            if (s_late) s_next <= s_next + 9'd1;    // window over (an earlier line ran long): skip
            else if (s_open) begin
                pst <= P_EA; le <= 8'd0; chip2 <= m82;
                s_cur <= s_next; s_next <= s_next + 9'd1;
                ln_half_s <= s_next[1:0];
                ln_src_s  <= crt_flip ? 9'd255 - s_next : s_next;
            end
        end else begin
            case (pst)
                P_EA: if (le >= 8'd128) begin           // list done (M82: chip 2's, then chip 1's)
                          if (chip2) begin chip2 <= 1'b0; le <= 8'd0; end
                          else pst <= P_IDLE;
                      end else begin ew <= 3'd0; pst <= P_EB; end
                P_EB: if (e_stall) ew <= 3'd0;          // chip 2 RAM port busy with the DMA: read the entry again
                else begin                              // words of entry le: address at ew, q one clock later
                    case (ew)
                        3'd0: ew <= 3'd1;
                        3'd1: begin ewd[0] <= bq; ew <= 3'd2; end
                        3'd2: begin : b_8                   // word 2 (size) q: on this line?
                            logic signed [11:0] sy, ty;
                            logic [3:0] h, w;
                            ewd[2] <= bq;
                            h = 4'd1 << bq[13:12];
                            w = chip2 ? 4'd1 : 4'd1 << bq[15:14];          // chip 2: always 1 wide
                            sy = 12'sd384 - (12'({3'd0, ewd[0][8:0]})) - (12'(16 * h));
                            ty = (12'({3'd0, ln_src_s})) - sy;
                            if (ty >= 0 && ty < (12'(16 * h))) begin
                                syy <= bq[10] ? h - 4'd1 - (4'(ty[6:4])) : (4'(ty[6:4]));
                                srr <= bq[10] ? 4'd15 - ty[3:0] : ty[3:0];
                                ew <= 3'd3;
                            end else begin                  // next listed entry: + width (a w-wide sprite uses w entries)
                                le <= le + {4'd0, w};
                                if (le + {4'd0, w} >= 8'd128) pst <= P_EA;
                                else ew <= 3'd0;
                            end
                        end
                        3'd3: begin ewd[1] <= bq; ew <= 3'd4; end
                        default: begin                      // word 3 (x) q
                            ssx <= -12'sd256 + (12'({2'd0, bq[9:0]}));
                            sfx <= ewd[2][11];
                            scol <= ewd[2][3:0];
                            sw <= chip2 ? 4'd1 : 4'd1 << ewd[2][15:14];
                            le <= le + (chip2 ? 8'd1 : 8'd1 << ewd[2][15:14]);
                            scode <= ewd[1] + {12'd0, syy};
                            sxc <= 4'd0;
                            pst <= P_STRIP;
                        end
                    endcase
                end
                P_STRIP: begin                          // column sxc: code += 8 * column (flip x: w - 1 - column)
                    cj <= 3'd0; cmiss <= 8'd0; pst <= P_CA;
                end
                P_CA: pst <= P_CB;
                P_CB: begin                             // tag / data of check cj
                    if (pr_o[42].b_q == s_tagv) pb[cj] <= pr_o[34 + srr[2:0]].b_q;
                    else cmiss[cj] <= 1'b1;
                    if (cj == 3'd7) begin
                        if (cmiss[6:0] == 7'd0 && pr_o[42].b_q == s_tagv) begin dpx <= 4'd0; pst <= P_DRAW; end
                        else begin mj <= 3'd0; pst <= P_MREQ; end
                    end else begin cj <= cj + 3'd1; pst <= P_CA; end
                end
                P_MREQ: begin
                    if (!cmiss[mj]) begin
                        if (mj == 3'd7) pst <= P_MW; else mj <= mj + 3'd1;
                    end else if (dr_req[1]) pst <= P_MGNT;
                end
                P_MGNT: if (dr_gnt[1]) begin
                    if (mj == 3'd7) pst <= P_MW; else begin mj <= mj + 3'd1; pst <= P_MREQ; end
                end
                P_MW: if (sf_n == 4'd0 && !dr_rdy[1] && !sw_g) begin cj <= 3'd0; cmiss <= 8'd0; pst <= P_CA; end
                P_DRAW: begin
                    dpx <= dpx + 4'd1;
                    if (dpx == 4'd15) begin
                        if (sxc + 4'd1 == sw) pst <= P_EA;
                        else begin
                            sxc <= sxc + 4'd1;
                            // next column: code steps by 8 (flip x walks the columns right to left)
                            pst <= P_STRIP;
                        end
                    end
                end
                default: pst <= P_IDLE;
            endcase
        end
    end
end

// ------------------------------------------------------------------ merge
always_comb pr_i = so_i | tl_i | sp_i | dm_i;

endmodule
