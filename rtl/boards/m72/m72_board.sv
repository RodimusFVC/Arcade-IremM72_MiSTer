//============================================================================
//  m72_board - Irem M72 family board (m72.cpp): V30 main CPU, uPD71059C, Z80 + YM2151 sound, Nanao video
//  Copyright (C) 2026 Rodimus
//  Based on MAME m72.cpp (Nicola Salmoria, BSD-3-Clause)
//
//  Boards never instantiate a CPU, sound chip, ROM store or board RAM: the pools are in rtl/iremm72_dispatcher.sv.
//  variant (PCB): 1 M72, 2 M81, 3 M82, 4 M84, 6 M85, 7 lohtb; machine = machine configuration within the PCB
//  (tools/gen_mra.py MACHINE). sizes = graphics / sample region sizes (gen_mra size_byte).
//  Built so far: M72 (rtype, 64 KB sound RAM uploaded by the V30). Other machines: TODO (map, ports, sound ROM, MCU).
//
//  Clock 48 MHz: V30, pixel clock and MCU = 8 MHz (1 in 6); Z80 / YM2151 = 3.579545 MHz (fractional enable).
//  V30 bus: an access starts with the cycle's command strobe, READY is held low from ALE until the access is done
//  (block RAM: 2-3 clocks, inside the 6 clocks before T3; a program cache miss adds wait states).
//============================================================================

module m72_board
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

    output chip_pool_pkg::v30_i_t     v30_0_i,
    input  chip_pool_pkg::v30_o_t     v30_0_o,
    output  chip_pool_pkg::v35_i_t     v35_0_i,
    input  chip_pool_pkg::v35_o_t     v35_0_o,
    output chip_pool_pkg::z80r_i_t    z80r_0_i,
    input  chip_pool_pkg::z80r_o_t    z80r_0_o,
    output chip_pool_pkg::mcs51_i_t   mcs51_0_i,
    input  chip_pool_pkg::mcs51_o_t   mcs51_0_o,
    output chip_pool_pkg::ym2151_i_t  ym2151_0_i,
    input  chip_pool_pkg::ym2151_o_t  ym2151_0_o,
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

    output logic  [3:0]       dr_req,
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

// ------------------------------------------------------------------ machine
localparam logic [7:0] V_M72 = 8'd1, V_M81 = 8'd2, V_M82 = 8'd3, V_M84 = 8'd4, V_M84V35 = 8'd5, V_M85 = 8'd6, V_LOHTB = 8'd7;
wire is_rtype  = variant == V_M72 && machine == 8'd1;
wire snd_ram   = variant == V_M72;                      // M72: Z80 program in 64 KB RAM uploaded by the V30
wire m84map    = variant == V_M84 || variant == V_M84V35 || variant == V_M85;   // irq_line / dmaon at B0000 / BC000
// M84-D-B (cosmccop, gallop, ltswords, kengo, kengoj): NEC V35 main CPU (its own interrupt controller: INTP0 = vblank,
// INTP2 = raster; no 8259). The CPU slot is pending (V35 chip in progress); the board side below is ready.
wire v35brd    = variant == V_M84V35;
wire m82map    = variant == V_M82;                      // ... at E0000 / EC000
wire io_irqdma = variant == V_M72 || variant == V_M81 || variant == V_LOHTB;   // ports 04 dmaon / 06 irq_line
// i8751 / i80C31 protection + sample MCU: m72_8751 (3), airduel (4), imgfightjb (5), xmultiplm72 (6), dbreed m72 (7)
wire mcu_set   = variant == V_M72 && machine >= 8'd3 && machine <= 8'd7;
wire airduel   = variant == V_M72 && machine == 8'd4;     // port C0 = mculatch (no soundlatch2)
// MCU stand-ins (no MCU dump): dkgensanm72 (2), dbreedm72 (8): protection RAM at B0000, port C0 = sample start
wire prot_set  = variant == V_M72 && (machine == 8'd2 || machine == 8'd8);

// sound map: 0 YM + latch (rtype, airduel), 1 + sample port (m72, dbreedw, lohtb), 2 + MCU latches (protected),
//            3 rtype2 (M81 / M82 / M84), 4 poundfor (M85)
logic [2:0] snd_map;
logic       snd_nmi;                                    // periodic NMI 32 MHz / 8 / 512 = 7.8125 kHz
logic       snd_fake;                                   // external sample playback at the same rate
always_comb begin
    snd_map = 3'd3; snd_nmi = 1'b1; snd_fake = 1'b0;
    if (variant == V_M72) begin
        snd_nmi = 1'b0;
        case (machine)
            8'd1, 8'd4: snd_map = 3'd0;                 // rtype, m72_airduel
            8'd2:       begin snd_map = 3'd1; snd_fake = 1'b1; end      // m72 (dkgensanm72)
            8'd8:       begin snd_map = 3'd1; snd_nmi = 1'b1; end       // m72_dbreedw
            default:    snd_map = 3'd2;                 // m72_8751 family
        endcase
    end
    if (variant == V_M85) begin snd_map = 3'd4; snd_nmi = 1'b0; snd_fake = 1'b1; end
    if (variant == V_LOHTB) begin snd_map = 3'd1; snd_nmi = 1'b0; end
end

// main map per machine (A19-14 / A19-10 / A19-12 pages)
logic [5:0] wram_pg, vfg_pg, vbg_pg;
logic [9:0] spr_pg;
logic [7:0] pal0_pg, pal1_pg;
logic       rom_256k;
always_comb begin
    wram_pg = 6'h28; rom_256k = 1'b0; spr_pg = 10'h300;             // A0000 / C0000
    pal0_pg = 8'hC8; pal1_pg = 8'hCC; vfg_pg = 6'h34; vbg_pg = 6'h36; // C8000 / CC000 / D0000 / D8000
    case (variant)
        V_M72: begin
            if (machine == 8'd1) begin wram_pg = 6'h10; rom_256k = 1'b1; end              // rtype: 40000
            if (machine == 8'd6) wram_pg = 6'h20;                                        // xmultiplm72: 80000
            if (machine == 8'd7 || machine == 8'd8) wram_pg = 6'h24;                     // dbreed m72: 90000
        end
        V_M81: begin
            if (machine == 8'd2) wram_pg = 6'h27;                                        // xmultipl: 9C000
            if (machine == 8'd3) wram_pg = 6'h22;                                        // dbreed: 88000
        end
        V_M84, V_M85: begin
            wram_pg = 6'h38; vbg_pg = 6'h35; pal1_pg = 8'hD8;                            // E0000 / D4000 / D8000
            if (variant == V_M84 && machine == 8'd2) begin pal0_pg = 8'hA0; pal1_pg = 8'hA8; end   // hharryu
        end
        V_M84V35: begin                                                                  // kengo_map
            wram_pg = 6'h38; vfg_pg = 6'h20; vbg_pg = 6'h21; pal0_pg = 8'hA0; pal1_pg = 8'hA8;   // E0000 / 80000 / 84000
        end
        V_M82: begin wram_pg = 6'h34; vfg_pg = 6'h2B; vbg_pg = 6'h2C; pal0_pg = 8'hCC; pal1_pg = 8'hA4; end
        V_LOHTB: spr_pg = 10'h200;                                                       // 80000
        default: ;
    endcase
end

// ------------------------------------------------------------------ clock enables
logic [2:0] div6;
logic       ce8, ce16;                                  // 8 MHz (V30, i8751) / 16 MHz (V35 oscillator fX)
always_ff @(posedge clk) begin
    div6 <= (div6 == 3'd5) ? 3'd0 : div6 + 3'd1;
    ce8  <= div6 == 3'd5;
    ce16 <= div6 == 3'd2 || div6 == 3'd5;
end

logic [25:0] zacc;
logic        ce_snd;                                    // 3.579545 MHz
always_ff @(posedge clk) begin
    ce_snd <= 1'b0;
    if (zacc + 26'd3579545 >= 26'd48000000) begin zacc <= zacc + 26'd3579545 - 26'd48000000; ce_snd <= 1'b1; end
    else zacc <= zacc + 26'd3579545;
end

// ------------------------------------------------------------------ registers written by the V30
logic  [7:0] port02;
logic  [7:0] soundlatch;
logic        latch_pend;
logic [15:0] scroll [0:3];                              // 80 scrolly FG, 82 scrollx FG, 84 scrolly BG, 86 scrollx BG
logic  [8:0] raster_pos;
logic        ir2_kill, dma_go;
logic        irq_wr, pic_wr, pic_rd, pic_ia, snd_ack;
logic [15:0] m82_tm;                                    // M82 tilemap control (port 8C)
logic        m82_rsc;                                   // M82 row scroll enable (port 8E high byte != 0)
logic  [7:0] soundlatch2;                               // V30 port C0 -> Z80 (MCU sets): pending = Z80 NMI
logic        latch2_pend, snd_l2_rd, mculatch_w, prot_code, prot_crc, smp_trig;
logic [19:0] acc_a;

wire flip_game = port02[2] ^ ~in_ports[40];             // port 02 bit 2 XOR the flip DIP (DSW bit 8, active low)
wire video_off = port02[3];

// ------------------------------------------------------------------ video
logic [8:0] hcnt, vcnt;
logic       line_start;
ram_pool_pkg::pram_i_t [42:0] vpr_i, cpr_i, ppr_i, mpr_i;

m72_video video
(
    .clk(clk), .reset(reset), .variant(variant), .machine(machine), .sizes(sizes), .ce_pix(ce_pix),
    .hcnt(hcnt), .vcnt(vcnt), .line_start(line_start),
    .scroll_fy(scroll[0]), .scroll_fx(scroll[1]), .scroll_by(scroll[2]), .scroll_bx(scroll[3]),
    .flip(flip_game), .video_off(video_off), .crt_flip(crt_flip), .dma_go(dma_go), .m82_large(m82_tm[6]),
    .m82_rsc(m82_rsc),
    .dr_req(dr_req[2:1]), .dr_addr(dr_addr[2:1]), .dr_gnt(dr_gnt[2:1]), .dr_rdy(dr_rdy[2:1]), .dr_q(dr_q),
    .pr_i(vpr_i), .pr_o(pr_o),
    .video_r(video_r), .video_g(video_g), .video_b(video_b), .video_hs(video_hs), .video_vs(video_vs),
    .video_hblank(video_hblank), .video_vblank(video_vblank)
);

// ------------------------------------------------------------------ interrupts (uPD71059C: IR0 VBLANK, IR2 raster)
always_ff @(posedge clk) begin
    if (reset) ir2_kill <= 1'b0;
    else if (line_start) ir2_kill <= 1'b0;              // IR2 is re-evaluated at the start of every scanline
    else if (irq_wr) ir2_kill <= 1'b1;                  // irq_line_w: ir2_w(0)
end
wire ir0 = vcnt == 9'd256;
// V35 board interrupt pins (level, one scanline): INTP0 = vblank line, INTP2 = raster line
// (cleared by an irq_line write); connect to the V35's INTP0 / INTP2 inputs when its slot exists
wire v35_intp0 = v35brd && ir0;
wire v35_intp2 = v35brd && ir2;
wire ir2 = vcnt == raster_pos && !ir2_kill;

// ------------------------------------------------------------------ program cache (DDR3 client 0)
logic        pc_req, pc_done;
logic [15:0] pc_q;
ram_pool_pkg::pram_i_t [2:0] pc_pr_i;

m72_pcache pcache
(
    .clk(clk), .reset(reset), .req(pc_req), .wa(acc_a[19:1]), .done(pc_done), .q(pc_q),
    .dr_req(dr_req[0]), .dr_addr(dr_addr[0]), .dr_gnt(dr_gnt[0]), .dr_rdy(dr_rdy[0]), .dr_q(dr_q),
    .pr_i(pc_pr_i), .pr_o(pr_o[22:20])
);

// Irem / Nanao secure V35 opcode table (ltswords / kengo / kengoj; unknown entries = 90, NOP)
// Based on MAME irem_cpu.cpp (Bryan McPhail, BSD-3-Clause)
function automatic logic [7:0] nanao_dec(input logic [7:0] x);
    logic [7:0] d;
    case (x)
        8'h00: d = 8'hFF; 8'h01: d = 8'h90; 8'h02: d = 8'h90; 8'h03: d = 8'h2C; 8'h04: d = 8'h90; 8'h05: d = 8'h90; 8'h06: d = 8'h43; 8'h07: d = 8'h88;
        8'h08: d = 8'h90; 8'h09: d = 8'h13; 8'h0A: d = 8'h0A; 8'h0B: d = 8'hBD; 8'h0C: d = 8'hBA; 8'h0D: d = 8'h60; 8'h0E: d = 8'hEA; 8'h0F: d = 8'h90;
        8'h10: d = 8'h90; 8'h11: d = 8'h90; 8'h12: d = 8'hF2; 8'h13: d = 8'h29; 8'h14: d = 8'hB3; 8'h15: d = 8'h22; 8'h16: d = 8'h90; 8'h17: d = 8'h0C;
        8'h18: d = 8'hA9; 8'h19: d = 8'h5F; 8'h1A: d = 8'h9D; 8'h1B: d = 8'h07; 8'h1C: d = 8'h90; 8'h1D: d = 8'h90; 8'h1E: d = 8'h0B; 8'h1F: d = 8'hBB;
        8'h20: d = 8'h8A; 8'h21: d = 8'h90; 8'h22: d = 8'h90; 8'h23: d = 8'h90; 8'h24: d = 8'h3A; 8'h25: d = 8'h3C; 8'h26: d = 8'h5A; 8'h27: d = 8'h38;
        8'h28: d = 8'h99; 8'h29: d = 8'h90; 8'h2A: d = 8'hF8; 8'h2B: d = 8'h89; 8'h2C: d = 8'h90; 8'h2D: d = 8'h91; 8'h2E: d = 8'h90; 8'h2F: d = 8'h55;
        8'h30: d = 8'hAC; 8'h31: d = 8'h40; 8'h32: d = 8'h73; 8'h33: d = 8'h90; 8'h34: d = 8'h59; 8'h35: d = 8'h90; 8'h36: d = 8'hFC; 8'h37: d = 8'h90;
        8'h38: d = 8'h50; 8'h39: d = 8'hFA; 8'h3A: d = 8'h90; 8'h3B: d = 8'h25; 8'h3C: d = 8'h90; 8'h3D: d = 8'h34; 8'h3E: d = 8'h47; 8'h3F: d = 8'hB7;
        8'h40: d = 8'h90; 8'h41: d = 8'h90; 8'h42: d = 8'h90; 8'h43: d = 8'h49; 8'h44: d = 8'h90; 8'h45: d = 8'h0F; 8'h46: d = 8'h8B; 8'h47: d = 8'h05;
        8'h48: d = 8'hC3; 8'h49: d = 8'hA5; 8'h4A: d = 8'hBF; 8'h4B: d = 8'h83; 8'h4C: d = 8'h86; 8'h4D: d = 8'hC5; 8'h4E: d = 8'h90; 8'h4F: d = 8'h90;
        8'h50: d = 8'h08; 8'h51: d = 8'h77; 8'h52: d = 8'h24; 8'h53: d = 8'hB4; 8'h54: d = 8'h90; 8'h55: d = 8'h92; 8'h56: d = 8'h90; 8'h57: d = 8'h3B;
        8'h58: d = 8'h5E; 8'h59: d = 8'hB6; 8'h5A: d = 8'h80; 8'h5B: d = 8'h0D; 8'h5C: d = 8'h2E; 8'h5D: d = 8'hAB; 8'h5E: d = 8'hE7; 8'h5F: d = 8'h90;
        8'h60: d = 8'h48; 8'h61: d = 8'h90; 8'h62: d = 8'hAD; 8'h63: d = 8'hC0; 8'h64: d = 8'h90; 8'h65: d = 8'h1B; 8'h66: d = 8'hC6; 8'h67: d = 8'hA3;
        8'h68: d = 8'h04; 8'h69: d = 8'h90; 8'h6A: d = 8'h90; 8'h6B: d = 8'h90; 8'h6C: d = 8'h16; 8'h6D: d = 8'hB0; 8'h6E: d = 8'h7D; 8'h6F: d = 8'h98;
        8'h70: d = 8'h87; 8'h71: d = 8'h46; 8'h72: d = 8'h8C; 8'h73: d = 8'h90; 8'h74: d = 8'h90; 8'h75: d = 8'hFE; 8'h76: d = 8'h90; 8'h77: d = 8'hCF;
        8'h78: d = 8'h90; 8'h79: d = 8'h68; 8'h7A: d = 8'h84; 8'h7B: d = 8'h90; 8'h7C: d = 8'hD2; 8'h7D: d = 8'h90; 8'h7E: d = 8'h18; 8'h7F: d = 8'h51;
        8'h80: d = 8'h76; 8'h81: d = 8'hA4; 8'h82: d = 8'h36; 8'h83: d = 8'h52; 8'h84: d = 8'hFB; 8'h85: d = 8'h90; 8'h86: d = 8'hB9; 8'h87: d = 8'h90;
        8'h88: d = 8'h90; 8'h89: d = 8'hB1; 8'h8A: d = 8'h1C; 8'h8B: d = 8'h21; 8'h8C: d = 8'hE6; 8'h8D: d = 8'hB5; 8'h8E: d = 8'h17; 8'h8F: d = 8'h27;
        8'h90: d = 8'h3D; 8'h91: d = 8'h45; 8'h92: d = 8'hBE; 8'h93: d = 8'hAE; 8'h94: d = 8'h90; 8'h95: d = 8'h4A; 8'h96: d = 8'h0E; 8'h97: d = 8'hE5;
        8'h98: d = 8'h90; 8'h99: d = 8'h58; 8'h9A: d = 8'h1F; 8'h9B: d = 8'h61; 8'h9C: d = 8'hF3; 8'h9D: d = 8'h02; 8'h9E: d = 8'h90; 8'h9F: d = 8'hE8;
        8'hA0: d = 8'h90; 8'hA1: d = 8'h90; 8'hA2: d = 8'h90; 8'hA3: d = 8'hF7; 8'hA4: d = 8'h56; 8'hA5: d = 8'h96; 8'hA6: d = 8'hAA; 8'hA7: d = 8'hBC;
        8'hA8: d = 8'h4F; 8'hA9: d = 8'h90; 8'hAA: d = 8'h90; 8'hAB: d = 8'h79; 8'hAC: d = 8'hD0; 8'hAD: d = 8'h90; 8'hAE: d = 8'h2A; 8'hAF: d = 8'h12;
        8'hB0: d = 8'h4E; 8'hB1: d = 8'hB8; 8'hB2: d = 8'h90; 8'hB3: d = 8'h41; 8'hB4: d = 8'h90; 8'hB5: d = 8'h90; 8'hB6: d = 8'hD3; 8'hB7: d = 8'h90;
        8'hB8: d = 8'h2D; 8'hB9: d = 8'h33; 8'hBA: d = 8'hF6; 8'hBB: d = 8'h90; 8'hBC: d = 8'h90; 8'hBD: d = 8'h14; 8'hBE: d = 8'h90; 8'hBF: d = 8'h32;
        8'hC0: d = 8'h5D; 8'hC1: d = 8'hA8; 8'hC2: d = 8'h53; 8'hC3: d = 8'h26; 8'hC4: d = 8'h2B; 8'hC5: d = 8'h20; 8'hC6: d = 8'h81; 8'hC7: d = 8'h75;
        8'hC8: d = 8'h7F; 8'hC9: d = 8'h3E; 8'hCA: d = 8'h90; 8'hCB: d = 8'h90; 8'hCC: d = 8'h00; 8'hCD: d = 8'h93; 8'hCE: d = 8'h90; 8'hCF: d = 8'hB2;
        8'hD0: d = 8'h57; 8'hD1: d = 8'h90; 8'hD2: d = 8'hA0; 8'hD3: d = 8'h90; 8'hD4: d = 8'h39; 8'hD5: d = 8'h90; 8'hD6: d = 8'h90; 8'hD7: d = 8'h72;
        8'hD8: d = 8'h90; 8'hD9: d = 8'h01; 8'hDA: d = 8'h42; 8'hDB: d = 8'h74; 8'hDC: d = 8'h9C; 8'hDD: d = 8'h1E; 8'hDE: d = 8'h90; 8'hDF: d = 8'h5B;
        8'hE0: d = 8'h90; 8'hE1: d = 8'hF9; 8'hE2: d = 8'h90; 8'hE3: d = 8'h2F; 8'hE4: d = 8'h85; 8'hE5: d = 8'h90; 8'hE6: d = 8'hEB; 8'hE7: d = 8'hA2;
        8'hE8: d = 8'h90; 8'hE9: d = 8'hE2; 8'hEA: d = 8'h11; 8'hEB: d = 8'h90; 8'hEC: d = 8'h4B; 8'hED: d = 8'h7E; 8'hEE: d = 8'h90; 8'hEF: d = 8'h78;
        8'hF0: d = 8'h90; 8'hF1: d = 8'h90; 8'hF2: d = 8'h09; 8'hF3: d = 8'hA1; 8'hF4: d = 8'h03; 8'hF5: d = 8'h90; 8'hF6: d = 8'h23; 8'hF7: d = 8'hC1;
        8'hF8: d = 8'h8E; 8'hF9: d = 8'hE9; 8'hFA: d = 8'hD1; 8'hFB: d = 8'h7C; 8'hFC: d = 8'h90; 8'hFD: d = 8'h90; 8'hFE: d = 8'hC7; 8'hFF: d = 8'h06;
        default: d = 8'h90;
    endcase
    return d;
endfunction

// ------------------------------------------------------------------ CPU bus: V30 (8288 commands) or V35 (strobes)
//   V35 (M84-D-B): an access starts on MSTB / IOSTB (memory / I/O; refresh cycles ignored), R/W gives the direction,
//   MREQ falling plays ALE's part, and every strobe start clears rdy too (back-to-back cycles keep MREQ low). The V35
//   makes its own wait states (WTC); while the board has not finished an access by the time the V35 takes its data,
//   its oscillator enable is held (ce16 gated below), so a program-cache miss stalls it as READY does the V30.
wire        v35_stb = (~v35_0_o.mstb_n | ~v35_0_o.iostb_n) & v35_0_o.refrq_n;
logic       v35_mreq_q;
wire        cmd_rd = v35brd ? (v35_stb & v35_0_o.r_w)  : (~v30_0_o.mrdc_n | ~v30_0_o.iorc_n | ~v30_0_o.inta_n);
wire        cmd_wr = v35brd ? (v35_stb & ~v35_0_o.r_w) : (~v30_0_o.mwtc_n | ~v30_0_o.iowc_n);
wire        cpu_ale  = v35brd ? (~v35_0_o.mreq_n & v35_mreq_q) : v30_0_o.ale;
wire        cpu_bhe_n = v35brd ? v35_0_o.ube_n : v30_0_o.bhe_n;
wire [15:0] cpu_dout = v35brd ? v35_0_o.dout : v30_0_o.dout;
logic       cmd_q, ale_q, rdy;
logic [15:0] din_q;

typedef enum logic [2:0] { B_IDLE, B_ROM, B_RAM, B_SRAM0, B_SRAM1, B_DONE } bst_t;
bst_t       bst;
logic  [2:0] acc_cyc;
logic        acc_wr, acc_lo, acc_hi;                    // byte lanes D7-0 / D15-8
logic [15:0] acc_d;
logic  [4:0] acc_rgn;
logic        sr_first;
logic  [7:0] sr_lo;

function automatic logic tb_rd_a(input logic [19:0] ad, input logic wr);
    return variant == V_M85 && !wr && ad[7:3] == 5'b00001;   // I/O 08-0F
endfunction

localparam logic [4:0] R_NONE = 5'd0, R_ROM = 5'd1, R_WRAM = 5'd2, R_SPR = 5'd3, R_PAL0 = 5'd4, R_PAL1 = 5'd5,
                       R_VFG = 5'd6, R_VBG = 5'd7, R_SND = 5'd8, R_IO = 5'd9, R_INTA = 5'd10, R_IRQ = 5'd11,
                       R_DMA = 5'd12, R_DPR = 5'd13, R_SPR2 = 5'd14, R_RSC = 5'd15, R_M82B = 5'd16;

wire start = (cmd_rd | cmd_wr) & ~cmd_q;
wire [19:0] a  = v35brd ? v35_0_o.addr : v30_0_o.addr;
// S2-S0: 000 INTA, 001 IO rd, 010 IO wr, 100 code, 101 rd, 110 wr (V35: from IOSTB and R/W; no INTA cycles)
wire [2:0]  cy = v35brd ? (~v35_0_o.iostb_n ? (v35_0_o.r_w ? 3'b001 : 3'b010) : (v35_0_o.r_w ? 3'b101 : 3'b110))
                        : v30_0_o.cyc;

function automatic logic [4:0] decode(input logic [19:0] ad, input logic [2:0] c);
    if (c == 3'b000) return R_INTA;
    if (c == 3'b001 || c == 3'b010) return R_IO;
    if (ad >= 20'hFFFF0) return R_ROM;
    if (rom_256k ? ad < 20'h40000 : ad < 20'h80000) return R_ROM;
    if (ad[19:14] == wram_pg) return R_WRAM;
    if (ad[19:10] == spr_pg) return R_SPR;                        // 1 KB
    if (ad[19:12] == pal0_pg && ad[11:10] != 2'b11) return R_PAL0;    // 3 KB
    if (ad[19:12] == pal1_pg && ad[11:10] != 2'b11) return R_PAL1;
    if (ad[19:14] == vfg_pg) return R_VFG;                        // 16 KB
    if (m82map && ad[19:16] == 4'hB) return R_M82B;               // M82: 64 KB BG video RAM B0000-BFFFF
    if (!m82map && ad[19:14] == vbg_pg) return R_VBG;
    if (m82map && ad[19:10] == 10'h320) return R_SPR2;            // M82: sprite chip 2 RAM C8000-C83FF
    if (m82map && ad[19:10] == 10'h280) return R_RSC;             // M82: row scroll RAM A0000-A03FF
    if (ad[19:16] == 4'hE && snd_ram) return R_SND;               // E0000-EFFFF
    if ((mcu_set || prot_set) && ad[19:12] == 8'hB0) return R_DPR;  // B0000-B0FFF: MB8421 / MB8431 or stand-in RAM
    if (m84map && ad[19:1] == 19'h58000) return R_IRQ;            // B0000
    if (m84map && ad[19:12] == 8'hBC) return R_DMA;               // BC000
    if (m82map && ad[19:1] == 19'h70000) return R_IRQ;            // E0000
    if (m82map && ad[19:12] == 8'hEC) return R_DMA;               // EC000
    return R_NONE;
endfunction

// palette: word offset o (A11-1): o[8] is A9 (not connected), o[10:9] = R / G / B plane, o[7:0] = entry
wire [10:0] pal_o   = acc_a[11:1];
wire  [1:0] pal_c   = pal_o[10:9];

// I/O read data (m72_portmap)
logic [15:0] io_rd;
always_comb begin
    case (acc_a[7:1])
        7'h00:   io_rd = (variant == V_M85 || variant == V_LOHTB) ? 16'h0000 : in_ports[15:0];
        7'h01:   io_rd = (variant == V_LOHTB) ? 16'h0000 : in_ports[31:16];
        7'h02:   io_rd = (variant == V_LOHTB) ? 16'h0000 : in_ports[47:32];
        7'h10:   io_rd = (variant == V_LOHTB) ? in_ports[15:0]  : 16'h0000;   // lohtb: ports at 20-25
        7'h11:   io_rd = (variant == V_LOHTB) ? in_ports[31:16] : 16'h0000;
        7'h12:   io_rd = (variant == V_LOHTB) ? in_ports[47:32] : 16'h0000;
        7'h04, 7'h05, 7'h06,
        7'h07:   io_rd = (variant == V_M85) ? {upd4701_1_o.d, upd4701_0_o.d} : 16'h0000;   // poundfor 08-0F: trackballs
        7'h20,
        7'h21:   io_rd = (variant == V_LOHTB || v35brd) ? 16'h0000 : {8'h00, pic8259_0_o.dout};
        default: io_rd = 16'h0000;
    endcase
end


always_comb begin
    cpr_i = '0;
    // work RAM 0 / 1, sprite RAM 7 / 8, video RAM 3-6, palette 11-13: port A; sound RAM 2: port B
    case (acc_rgn)
        R_WRAM: begin
            cpr_i[0].a_addr = {3'd0, acc_a[13:1]}; cpr_i[1].a_addr = {3'd0, acc_a[13:1]};
            cpr_i[0].a_d = acc_d[7:0]; cpr_i[1].a_d = acc_d[15:8];
            cpr_i[0].a_we = bst == B_RAM && acc_wr && acc_lo; cpr_i[1].a_we = bst == B_RAM && acc_wr && acc_hi;
        end
        R_SPR: begin
            cpr_i[7].a_addr = {7'd0, acc_a[9:1]}; cpr_i[8].a_addr = {7'd0, acc_a[9:1]};
            cpr_i[7].a_d = acc_d[7:0]; cpr_i[8].a_d = acc_d[15:8];
            cpr_i[7].a_we = bst == B_RAM && acc_wr && acc_lo; cpr_i[8].a_we = bst == B_RAM && acc_wr && acc_hi;
        end
        R_PAL0, R_PAL1: begin
            for (int k = 0; k < 3; k++) begin
                cpr_i[11 + k].a_addr = {7'd0, acc_rgn == R_PAL1, pal_o[7:0]};
                cpr_i[11 + k].a_d    = acc_d[7:0];
                cpr_i[11 + k].a_we   = bst == B_RAM && acc_wr && acc_lo && pal_c == (2'(k));
            end
        end
        R_VFG: if (m82map) begin                        // M82 FG: blocks 4 / 5
            cpr_i[4].a_addr = {3'd0, acc_a[13:1]}; cpr_i[5].a_addr = {3'd0, acc_a[13:1]};
            cpr_i[4].a_d = acc_d[7:0]; cpr_i[5].a_d = acc_d[15:8];
            cpr_i[4].a_we = bst == B_RAM && acc_wr && acc_lo; cpr_i[5].a_we = bst == B_RAM && acc_wr && acc_hi;
        end else begin
            cpr_i[3].a_addr = {3'd0, acc_a[13:1]}; cpr_i[4].a_addr = {3'd0, acc_a[13:1]};
            cpr_i[3].a_d = acc_d[7:0]; cpr_i[4].a_d = acc_d[15:8];
            cpr_i[3].a_we = bst == B_RAM && acc_wr && acc_lo; cpr_i[4].a_we = bst == B_RAM && acc_wr && acc_hi;
        end
        R_M82B: begin                                   // M82 BG (32K words): blocks 2 / 3
            cpr_i[2].a_addr = {1'b0, acc_a[15:1]}; cpr_i[3].a_addr = {1'b0, acc_a[15:1]};
            cpr_i[2].a_d = acc_d[7:0]; cpr_i[3].a_d = acc_d[15:8];
            cpr_i[2].a_we = bst == B_RAM && acc_wr && acc_lo; cpr_i[3].a_we = bst == B_RAM && acc_wr && acc_hi;
        end
        R_SPR2: begin                                   // M82 sprite chip 2: upper half of blocks 7 / 8
            cpr_i[7].a_addr = {6'd0, 1'b1, acc_a[9:1]}; cpr_i[8].a_addr = {6'd0, 1'b1, acc_a[9:1]};
            cpr_i[7].a_d = acc_d[7:0]; cpr_i[8].a_d = acc_d[15:8];
            cpr_i[7].a_we = bst == B_RAM && acc_wr && acc_lo; cpr_i[8].a_we = bst == B_RAM && acc_wr && acc_hi;
        end
        R_RSC: begin                                    // M82 row scroll: blocks 14 / 15
            cpr_i[14].a_addr = {7'd0, acc_a[9:1]}; cpr_i[15].a_addr = {7'd0, acc_a[9:1]};
            cpr_i[14].a_d = acc_d[7:0]; cpr_i[15].a_d = acc_d[15:8];
            cpr_i[14].a_we = bst == B_RAM && acc_wr && acc_lo; cpr_i[15].a_we = bst == B_RAM && acc_wr && acc_hi;
        end
        R_VBG: begin
            cpr_i[5].a_addr = {3'd0, acc_a[13:1]}; cpr_i[6].a_addr = {3'd0, acc_a[13:1]};
            cpr_i[5].a_d = acc_d[7:0]; cpr_i[6].a_d = acc_d[15:8];
            cpr_i[5].a_we = bst == B_RAM && acc_wr && acc_lo; cpr_i[6].a_we = bst == B_RAM && acc_wr && acc_hi;
        end
        R_DPR: begin                                    // dual-port RAM left side (stand-in: data stored inverted)
            cpr_i[14].a_addr = {5'd0, acc_a[11:1]}; cpr_i[15].a_addr = {5'd0, acc_a[11:1]};
            cpr_i[14].a_d = prot_set ? ~acc_d[7:0] : acc_d[7:0]; cpr_i[15].a_d = prot_set ? ~acc_d[15:8] : acc_d[15:8];
            cpr_i[14].a_we = bst == B_RAM && acc_wr && acc_lo; cpr_i[15].a_we = bst == B_RAM && acc_wr && acc_hi;
        end
        R_SND: begin                                    // byte RAM: D7-0 lane at A, D15-8 lane at A | 1
            cpr_i[2].b_addr = {acc_a[15:1], ~sr_first | ~acc_lo};
            cpr_i[2].b_d    = (sr_first & acc_lo) ? acc_d[7:0] : acc_d[15:8];
            cpr_i[2].b_we   = (bst == B_SRAM0 || bst == B_SRAM1) && acc_wr;
        end
        default: ;
    endcase
end

always_ff @(posedge clk) begin
    cmd_q  <= cmd_rd | cmd_wr;
    ale_q  <= cpu_ale;
    v35_mreq_q <= v35_0_o.mreq_n;
    pc_req <= 1'b0;
    irq_wr <= 1'b0; pic_wr <= 1'b0; pic_rd <= 1'b0; pic_ia <= 1'b0; dma_go <= 1'b0;
    prot_code <= 1'b0; prot_crc <= 1'b0; smp_trig <= 1'b0; mculatch_w <= 1'b0;
    if (reset) begin
        bst <= B_IDLE; rdy <= 1'b1; din_q <= 16'hFFFF; acc_rgn <= R_NONE;
        port02 <= 8'h00; soundlatch <= 8'h00; latch_pend <= 1'b0; raster_pos <= 9'h1FF;
        soundlatch2 <= 8'h00; latch2_pend <= 1'b0; m82_tm <= 16'h0000; m82_rsc <= 1'b0;
        scroll[0] <= 16'd0; scroll[1] <= 16'd0; scroll[2] <= 16'd0; scroll[3] <= 16'd0;
    end else begin
        if (cpu_ale || (v35brd && start)) rdy <= 1'b0;  // V35: every strobe (back-to-back cycles keep MREQ low)
        if (snd_ack) latch_pend <= 1'b0;
        if (snd_l2_rd) latch2_pend <= 1'b0;
        case (bst)
            B_IDLE: if (start) begin
                acc_a   <= a;
                acc_cyc <= cy;
                acc_wr  <= cmd_wr;
                acc_lo  <= ~a[0];
                acc_hi  <= ~cpu_bhe_n;
                acc_d   <= cpu_dout;
                acc_rgn <= decode(a, cy);
                sr_first <= 1'b1;
                case (decode(a, cy))
                    R_ROM:   if (cmd_wr) bst <= B_DONE; else begin pc_req <= 1'b1; bst <= B_ROM; end
                    R_SND:   bst <= B_SRAM0;
                    R_IO:    bst <= (tb_rd_a(a, cmd_wr)) ? B_RAM : B_DONE;   // uPD4701: /CS one clock before the data
                    R_INTA, R_IRQ, R_DMA: bst <= B_DONE;
                    R_NONE:  begin din_q <= 16'h0000; bst <= B_DONE; end
                    default: bst <= B_RAM;
                endcase
            end
            B_ROM: if (pc_done) begin din_q <= pc_q; bst <= B_DONE; end
            B_RAM: bst <= B_DONE;                       // write strobes this clock; read data next clock
            B_SRAM0: begin                              // first byte (or the only one)
                bst <= B_SRAM1;
            end
            B_SRAM1: begin
                if (sr_first) begin
                    if (acc_lo) sr_lo <= pr_o[2].b_q;
                    if (acc_lo && acc_hi) begin sr_first <= 1'b0; bst <= B_SRAM0; end
                    else begin
                        din_q <= acc_lo ? {8'hFF, pr_o[2].b_q} : {pr_o[2].b_q, 8'hFF};
                        bst <= B_DONE; rdy <= 1'b1;
                    end
                end else begin
                    din_q <= {pr_o[2].b_q, sr_lo}; bst <= B_DONE; rdy <= 1'b1;
                end
            end
            B_DONE: ;
            default: bst <= B_IDLE;
        endcase

        // the access's read data / side effects at B_DONE (block RAM q valid one clock after B_RAM)
        if (bst == B_DONE) begin
            if (!rdy) begin
                rdy <= 1'b1;
                if (!acc_wr) begin
                    case (acc_rgn)
                        R_WRAM:  din_q <= {pr_o[1].a_q, pr_o[0].a_q};
                        R_SPR:   din_q <= {pr_o[8].a_q, pr_o[7].a_q};
                        R_VFG:   din_q <= m82map ? {pr_o[5].a_q, pr_o[4].a_q} : {pr_o[4].a_q, pr_o[3].a_q};
                        R_M82B:  din_q <= {pr_o[3].a_q, pr_o[2].a_q};
                        R_SPR2:  din_q <= {pr_o[8].a_q, pr_o[7].a_q};
                        R_RSC:   din_q <= {pr_o[15].a_q, pr_o[14].a_q};
                        R_VBG:   din_q <= {pr_o[6].a_q, pr_o[5].a_q};
                        R_DPR:   din_q <= {pr_o[15].a_q, pr_o[14].a_q};
                        R_PAL0, R_PAL1: din_q <= {11'h7FF, (pal_c == 2'd0 ? pr_o[11].a_q[4:0] :
                                                           pal_c == 2'd1 ? pr_o[12].a_q[4:0] : pr_o[13].a_q[4:0])};
                        R_IO:    din_q <= io_rd;
                        R_INTA:  din_q <= {8'h00, pic8259_0_o.inta_d};
                        default: ;
                    endcase
                end
                // strobes
                if (acc_rgn == R_INTA) pic_ia <= 1'b1;
                if (acc_rgn == R_IO && !acc_wr && acc_a[7:2] == 6'h10 && acc_lo && variant != V_LOHTB && !v35brd) pic_rd <= 1'b1;
                if (acc_rgn == R_DMA && acc_wr) dma_go <= 1'b1;
                if (acc_rgn == R_DPR && prot_set && !acc_wr && acc_a[11:1] == 11'h7FD && acc_hi) prot_code <= 1'b1;
                if (acc_rgn == R_DPR && prot_set && acc_wr && acc_a[11:1] == 11'h7FF && acc_hi && acc_d[15:8] == 8'h00)
                    prot_crc <= 1'b1;
                if (acc_rgn == R_IO && acc_wr && acc_a[7:1] == 7'h60 && acc_lo) begin   // port C0
                    if (mcu_set && airduel) mculatch_w <= 1'b1;
                    if (mcu_set && !airduel) begin soundlatch2 <= acc_d[7:0]; latch2_pend <= 1'b1; end
                    if (prot_set) smp_trig <= 1'b1;
                end
                if (acc_rgn == R_IRQ && acc_wr) begin : b_0
                    logic [15:0] v;
                    v = {acc_hi ? acc_d[15:8] : 8'h00, acc_lo ? acc_d[7:0] : 8'h00};
                    raster_pos <= v[8:0] - 9'd128;
                    irq_wr <= 1'b1;
                end
                if (acc_rgn == R_IO && acc_wr && variant != V_LOHTB) begin
                    if (acc_a[7:1] == 7'h00 && acc_lo) begin soundlatch <= acc_d[7:0]; latch_pend <= 1'b1; end
                    if (acc_a[7:1] == 7'h01 && acc_lo) port02 <= acc_d[7:0];
                    if (acc_a[7:1] == 7'h02 && acc_lo && io_irqdma) dma_go <= 1'b1;
                    if (acc_a[7:1] == 7'h03 && io_irqdma) begin : b_1
                        logic [15:0] v;
                        v = {acc_hi ? acc_d[15:8] : 8'h00, acc_lo ? acc_d[7:0] : 8'h00};
                        raster_pos <= v[8:0] - 9'd128;
                        irq_wr <= 1'b1;
                    end
                    if (acc_a[7:2] == 6'h10 && acc_lo && !v35brd) pic_wr <= 1'b1;
                    if (m82map && acc_a[7:1] == 7'h46) begin        // 8C: tilemap control (bit 6 = 128 x 64 BG)
                        if (acc_lo) m82_tm[7:0]  <= acc_d[7:0];
                        if (acc_hi) m82_tm[15:8] <= acc_d[15:8];
                    end
                    if (m82map && acc_a[7:1] == 7'h47 && acc_hi) m82_rsc <= acc_d[15:8] != 8'h00;   // 8E: row scroll on
                    if (acc_a[7:3] == 5'h10) begin                  // 80-87 scroll registers
                        if (acc_lo) scroll[acc_a[2:1]][7:0]  <= acc_d[7:0];
                        if (acc_hi) scroll[acc_a[2:1]][15:8] <= acc_d[15:8];
                    end
                end
            end
            if (!cmd_rd && !cmd_wr) bst <= B_IDLE;      // command strobe ended: next cycle
        end
    end
end

assign v30_0_i.reset  = reset | v35brd;
assign v30_0_i.ce     = ce8 & ~pause;
assign v30_0_i.ready  = rdy;
assign v30_0_i.intr   = pic8259_0_o.int_o;
assign v30_0_i.nmi    = 1'b0;
assign v30_0_i.test_n = 1'b1;
assign v30_0_i.din    = din_q;

// V35 (M84-D-B): port 1 = NMI (P10, idle high), INTP0 = vblank, INTP2 = raster, both active low (the programs leave
// INTM at its reset value, falling edge, so the request comes at the start of the matching line), POLL low, READY
// high. Secure parts (ltswords / kengo: machine 2) decrypt opcodes through the board's table on dec_a / dec_q.
assign v35_0_i.reset = reset | ~v35brd;
// The V35 takes read data at the end of T3: at least four fX ticks after its strobe goes active (T2 + T3, one fCLK
// each, fCLK >= 2 fX ticks). Two ticks run free from the strobe's start; from the third the clock is held while the
// board has not answered (program-cache miss), so a cache hit costs the CPU no time.
logic [1:0] v35_tk;                                     // fX ticks since the strobe started (saturates at 3)
always_ff @(posedge clk) begin
    if (start) v35_tk <= 2'd0;
    else if (ce16 && v35_stb && v35_tk != 2'd3) v35_tk <= v35_tk + 2'd1;
end
assign v35_0_i.ce    = ce16 & ~pause & ~(v35_stb & ~rdy & (v35_tk >= 2'd2));
assign v35_0_i.din   = din_q;
assign v35_0_i.p0_i  = 8'hFF;
assign v35_0_i.p1_i  = {4'b1110, ~v35_intp2, 1'b1, ~v35_intp0, 1'b1};   // INTPn low = asserted
assign v35_0_i.p2_i  = 8'h00;
assign v35_0_i.pt_i  = 8'h00;
assign v35_0_i.rxd   = 2'b11;
assign v35_0_i.cts_i = 2'b00;
assign v35_0_i.sec   = v35brd && machine == 8'd2;
assign v35_0_i.dec_q = (v35brd && machine == 8'd2) ? nanao_dec(v35_0_o.dec_a) : v35_0_o.dec_a;

assign pic8259_0_i.rst  = reset;
assign pic8259_0_i.sp   = 1'b1;
assign pic8259_0_i.ir   = {5'd0, ir2, 1'b0, ir0};
assign pic8259_0_i.wr   = pic_wr;
assign pic8259_0_i.rd   = pic_rd;
assign pic8259_0_i.a0   = acc_a[1];
assign pic8259_0_i.din  = acc_d[7:0];
assign pic8259_0_i.inta = pic_ia;

// ------------------------------------------------------------------ sound: Z80 + YM2151 + sample DAC
//   M72: the Z80 runs from 64 KB RAM (block 2) the V30 uploads, held in reset until port 02 bit 4 is set.
//   Other boards: Z80 program 0000-EFFF in the on-chip ROM store, 4 KB RAM at F000 (block 2).
//   Samples: m72audio_0 (address counter + DAC), its ROM reads through a one-row DDR3 cache (client 3).
wire        z_rst   = reset | (snd_ram & ~port02[4]);
wire [15:0] za      = z80r_0_o.a;
wire        z_mem   = ~z80r_0_o.mreq_n & z80r_0_o.rfsh_n;
wire        z_io    = ~z80r_0_o.iorq_n & z80r_0_o.m1_n;
wire        z_inta  = ~z80r_0_o.iorq_n & ~z80r_0_o.m1_n;
wire        z_rd    = ~z80r_0_o.rd_n;
wire        z_wr    = ~z80r_0_o.wr_n;
wire  [7:0] zp      = za[7:0];
wire        z_ram   = snd_ram || za[15:12] == 4'hF;
logic       z_wr_q, z_rd_q;
wire        z_iow   = z_io && z_wr && !z_wr_q;          // one clock at the start of an I/O write
wire        rst18   = latch_pend;                     // rst_neg_buffer (pool chip rstbuf_0): RST 18 sound latch,
wire        rst28   = ~ym2151_0_o.irq_n;              // RST 28 YM2151 /IRQ

// I/O map
logic ym_sel, p_latch_r, p_ack_w, p_addr_w, p_smp_w, p_smp_r, p_mcul_w, p_l2_r;
logic [1:0] p_offs;
always_comb begin
    ym_sel = 1'b0; p_latch_r = 1'b0; p_ack_w = 1'b0; p_addr_w = 1'b0; p_smp_w = 1'b0; p_smp_r = 1'b0;
    p_mcul_w = 1'b0; p_l2_r = 1'b0;
    p_offs = zp[1:0];
    case (snd_map)
        3'd3: begin                                     // rtype2: 00-01 YM, 80 latch / 80-81 address, 82 DAC, 83 ack, 84 sample
            ym_sel    = zp[7:1] == 7'h00;
            p_latch_r = zp == 8'h80;
            p_addr_w  = zp[7:1] == 7'h40;
            p_smp_w   = zp == 8'h82;
            p_ack_w   = zp == 8'h83;
            p_smp_r   = zp == 8'h84;
        end
        3'd4: begin                                     // poundfor: 10-13 address, 40-41 YM, 42 latch / ack
            ym_sel    = zp[7:1] == 7'h20;
            p_addr_w  = zp[7:2] == 6'h04;
            p_latch_r = zp == 8'h42;
            p_ack_w   = zp == 8'h42;
        end
        default: begin                                  // m72: 00-01 YM, 02 latch, 06 ack (+ 82 DAC, 84 sample)
            ym_sel    = zp[7:1] == 7'h00;
            p_latch_r = zp == 8'h02;
            p_ack_w   = zp == 8'h06;
            p_smp_w   = snd_map == 3'd1 && zp == 8'h82;
            p_smp_r   = snd_map == 3'd1 && zp == 8'h84;
            p_mcul_w  = snd_map == 3'd2 && zp == 8'h82;     // MCU sets: 82 = mculatch, 84 = soundlatch2
            p_l2_r    = snd_map == 3'd2 && zp == 8'h84;
        end
    endcase
end

// periodic NMI / external sample playback: 48 MHz / 6144 = 7.8125 kHz
logic [12:0] nmi_cnt;
logic        nmi_tick, z_nmi;
logic  [5:0] nmi_len;
always_ff @(posedge clk) begin
    nmi_tick <= 1'b0;
    if (reset) begin nmi_cnt <= 13'd0; nmi_len <= 6'd0; end
    else if (!pause) begin
        nmi_cnt <= (nmi_cnt == 13'd6143) ? 13'd0 : nmi_cnt + 13'd1;
        if (nmi_cnt == 13'd6143) begin nmi_tick <= 1'b1; nmi_len <= 6'd63; end
        else if (nmi_len != 6'd0) nmi_len <= nmi_len - 6'd1;
    end
end
assign z_nmi = (snd_nmi && nmi_len != 6'd0) || (snd_map == 3'd2 && latch2_pend);   // MCU sets: soundlatch2 pending

// external playback (m72, poundfor): each tick, a non-zero sample byte goes to the DAC (address + 1)
logic fk_pend, fk_wr;
logic [7:0] fk_d;
always_ff @(posedge clk) begin
    fk_wr <= 1'b0;
    if (reset || !snd_fake) fk_pend <= 1'b0;
    else begin
        if (nmi_tick) fk_pend <= 1'b1;
        if (fk_pend && m72audio_0_o.ready) begin
            fk_pend <= 1'b0;
            if (m72audio_0_o.dout != 8'h00) begin fk_wr <= 1'b1; fk_d <= m72audio_0_o.dout; end
        end
    end
end

// sample ROM row cache (DDR3 client 3): rom_ok when the address is in the cached row
localparam logic [24:0] SMP_BASE = 25'h290000;
wire [17:0] smp_mask = (sizes[6:5] == 2'd3) ? 18'd0 : ((18'h10000 << sizes[6:5]) - 18'd1);
wire [17:0] smp_src  = mcu_set ? mcu_saddr[17:0] : m72audio_0_o.rom_a[17:0];
wire [24:0] smp_byte = SMP_BASE + {7'd0, smp_src & smp_mask};
logic [21:0] sc_tag;
logic [63:0] sc_row;
logic        sc_ok, sc_wait_g, sc_pend;
logic [24:0] sc_addr;
wire         sc_hit = sc_ok && sc_tag == smp_byte[24:3];
assign dr_req[3]  = !sc_hit && !sc_pend && !reset;
assign dr_addr[3] = sc_wait_g ? sc_addr : {smp_byte[24:3], 3'd0};
always_ff @(posedge clk) begin
    if (reset) begin sc_ok <= 1'b0; sc_wait_g <= 1'b0; sc_pend <= 1'b0; end
    else begin
        if (dr_req[3]) begin sc_pend <= 1'b1; sc_wait_g <= 1'b1; sc_addr <= {smp_byte[24:3], 3'd0}; end
        if (dr_gnt[3]) sc_wait_g <= 1'b0;
        if (dr_rdy[3]) begin sc_pend <= 1'b0; sc_ok <= 1'b1; sc_tag <= sc_addr[24:3]; sc_row <= dr_q; end
    end
end

always_ff @(posedge clk) begin
    z_wr_q  <= z_io & z_wr;
    snd_ack <= z_iow && p_ack_w;
    snd_l2_rd <= z_io && z_rd && !z_rd_q && p_l2_r;     // generic latch read clears pending
    z_rd_q  <= z_io & z_rd;
end

logic [7:0] z_di;
always_comb begin
    z_di = z_ram ? (m82map ? pr_o[6].a_q : pr_o[2].a_q) : rom_d;
    if (z_inta)                     z_di = rstbuf_0_o.vec;
    else if (z_io && ym_sel)        z_di = ym2151_0_o.dout;
    else if (z_io && p_latch_r)     z_di = soundlatch;
    else if (z_io && p_smp_r)       z_di = m72audio_0_o.dout;
    else if (z_io && p_l2_r)        z_di = soundlatch2;
    else if (z_io)                  z_di = 8'hFF;
end

always_comb begin
    ppr_i = '0;
    if (m82map) begin                                   // M82: sound RAM in block 6 (block 2 = BG video RAM)
        ppr_i[6].a_addr = {4'd0, za[11:0]};
        ppr_i[6].a_d    = z80r_0_o.dout;
        ppr_i[6].a_we   = z_ram && z_mem && z_wr;
    end else begin
        ppr_i[2].a_addr = snd_ram ? za : {4'd0, za[11:0]};
        ppr_i[2].a_d    = z80r_0_o.dout;
        ppr_i[2].a_we   = z_ram && z_mem && z_wr;
    end
end

assign rom_a = mcu_set ? mcs51_0_o.rom_a : za;          // ROM store: Z80 program (ROM boards) or MCU program

assign z80r_0_i.reset_n = ~z_rst;
assign z80r_0_i.ce      = ce_snd & ~pause;
assign z80r_0_i.wait_n  = !(z_io && z_rd && p_smp_r && !m72audio_0_o.ready);
assign z80r_0_i.int_n   = ~rstbuf_0_o.int_o;
assign z80r_0_i.nmi_n   = ~z_nmi;
assign z80r_0_i.di      = z_di;

assign rstbuf_0_i.rst = reset;
assign rstbuf_0_i.pos = 1'b0;
assign rstbuf_0_i.in  = {rst18, rst28, 1'b0};

assign m72audio_0_i.rst      = reset;
assign m72audio_0_i.mode     = (snd_map == 3'd4) ? 2'd3 : 2'd2;      // poundfor << 4, rtype2 << 5
assign m72audio_0_i.addr_wr  = z_iow && p_addr_w;
assign m72audio_0_i.offs     = p_offs;
assign m72audio_0_i.start_wr = smp_trig && smp_ok;      // stand-ins: port C0 = sample number -> start address
assign m72audio_0_i.start    = smp_start;
assign m72audio_0_i.data_wr  = (z_iow && p_smp_w) || fk_wr || (mcu_set && mcs51_0_o.p_wr[1]);
assign m72audio_0_i.din      = mcu_set ? mcs51_0_o.p1 : fk_wr ? fk_d : z80r_0_o.dout;   // MCU sets: port 1 = DAC
assign m72audio_0_i.rom_d    = sc_row[smp_byte[2:0]*8 +: 8];
assign m72audio_0_i.rom_ok   = sc_hit;

assign ym2151_0_i.rst  = reset;
assign ym2151_0_i.ce   = ce_snd & ~pause;
assign ym2151_0_i.cs_n = ~(z_io && ym_sel);
assign ym2151_0_i.we_n = ~(z_io && ym_sel && z_wr);
assign ym2151_0_i.rd_n = ~(z_io && ym_sel && z_rd);
assign ym2151_0_i.a0   = za[0];
assign ym2151_0_i.din  = z80r_0_o.dout;
assign ym2151_0_i.ic_n = 1'b1;

// YM2151 left + right and the DAC, equal weights, to the mono speaker (saturated)
wire signed [17:0] ym_l  = {{2{ym2151_0_o.left[15]}}, ym2151_0_o.left};
wire signed [17:0] ym_r  = {{2{ym2151_0_o.right[15]}}, ym2151_0_o.right};
wire signed [17:0] dac_s = (sizes[6:5] == 2'd3) ? 18'sd0 : {{2{m72audio_0_o.sample[15]}}, m72audio_0_o.sample};
wire signed [17:0] mix   = ym_l + ym_r + dac_s;
wire signed [17:0] mix2  = mix >>> 1;
localparam logic signed [17:0] MIX_MAX = 18'sh07FFF, MIX_MIN = 18'sh38000;
wire signed [15:0] mix_s = (mix2 > MIX_MAX) ? 16'sh7FFF : (mix2 < MIX_MIN) ? 16'sh8000 : mix2[15:0];
assign audio_l = mix_s;
assign audio_r = mix_s;

// ------------------------------------------------------------------ MCU sets: i8751 / i80C31 (own 8 MHz clock)
//   MOVX: 0000 R sample byte (address + 1) / W address bits 12-5, 0001 W address bits 20-13, 0002 R / W mculatch
//   (read / acknowledge), C000-CFFF dual-port RAM right side (byte offset: word = offset >> 1, lane = bit 0).
//   Port 1 = DAC. INT0 = mailbox INTR, INT1 = mculatch pending.
logic [23:0] mcu_saddr;
logic  [7:0] mculatch;
logic        mcul_pend, x_q, x_done;
wire         x_req  = mcs51_0_o.x_rd | mcs51_0_o.x_wr;
wire  [15:0] xa     = mcs51_0_o.x_a;
wire         x_dpr  = xa[15:12] == 4'hC;
logic  [7:0] x_di;
logic        x_ack;

always_comb begin
    x_ack = 1'b0; x_di = 8'hFF;
    if (x_req) begin
        if (xa == 16'h0000 && mcs51_0_o.x_rd) begin x_ack = sc_hit; x_di = sc_row[smp_byte[2:0]*8 +: 8]; end
        else if (x_dpr) begin x_ack = x_done; x_di = xa[0] ? pr_o[15].b_q : pr_o[14].b_q; end
        else if (xa == 16'h0002) begin x_ack = 1'b1; x_di = mculatch; end
        else x_ack = 1'b1;
    end
end

always_ff @(posedge clk) begin
    x_q <= x_req;
    x_done <= x_req && x_dpr && !x_done && !x_ack;      // dual-port read: q one clock after the address
    if (reset) begin mcu_saddr <= 24'd0; mcul_pend <= 1'b0; mculatch <= 8'h00; end
    else begin
        if (x_req && x_ack) begin
            if (xa == 16'h0000 && mcs51_0_o.x_rd) mcu_saddr <= mcu_saddr + 24'd1;
            if (xa == 16'h0000 && mcs51_0_o.x_wr) mcu_saddr <= {mcu_saddr[23:13], mcs51_0_o.x_do, 5'd0};
            if (xa == 16'h0001 && mcs51_0_o.x_wr) mcu_saddr <= {mcu_saddr[23:21], mcs51_0_o.x_do, mcu_saddr[12:0]};
            if (xa == 16'h0002 && mcs51_0_o.x_wr) mcul_pend <= 1'b0;
        end
        if (mculatch_w) begin mculatch <= acc_d[7:0]; mcul_pend <= 1'b1; end      // airduel: V30 port C0
        if (z_iow && p_mcul_w) begin mculatch <= z80r_0_o.dout; mcul_pend <= 1'b1; end
    end
end

always_comb begin
    mcs51_0_i        = '0;
    mcs51_0_i.rst    = reset | ~mcu_set;
    mcs51_0_i.por    = reset | ~mcu_set;
    mcs51_0_i.osc_ce = ce8 & ~pause;
    mcs51_0_i.rom_d  = rom_d;
    mcs51_0_i.x_di   = x_di;
    mcs51_0_i.x_ack  = x_ack;
    mcs51_0_i.p0_in  = 8'hFF;
    mcs51_0_i.p1_in  = 8'hFF;
    mcs51_0_i.p2_in  = 8'hFF;
    mcs51_0_i.p3_in  = {4'hF, ~mcul_pend, ~mb8421_0_o.intr, 2'b11};
end

assign mb8421_0_i.rst    = reset;
assign mb8421_0_i.l_acc  = acc_rgn == R_DPR && bst == B_RAM && mcu_set;
assign mb8421_0_i.l_we   = acc_wr;
assign mb8421_0_i.l_addr = acc_a[11:1];
assign mb8421_0_i.r_acc  = mcu_set && x_req && x_ack && x_dpr;
assign mb8421_0_i.r_we   = mcs51_0_o.x_wr;
assign mb8421_0_i.r_addr = xa[11:1];

// stand-ins: entry code / checksum copy into the protection RAM (port B of 14 / 15), sample start tables
logic        pc_on;
logic  [5:0] pc_i;
logic        pc_crc;
logic [15:0] pc_w;
always_comb begin
    pc_w = 16'h0000;
    if (!pc_crc) begin
        if (pc_i == 6'd0) pc_w = (machine == 8'd8) ? 16'h6CEA : 16'h3DEA;   // jmp far to the game entry
        if (pc_i == 6'd2) pc_w = (machine == 8'd8) ? 16'h0000 : 16'h0010;
    end else if (machine == 8'd8) begin                                   // dbreedm72 checksums
        case (pc_i)
            6'd0: pc_w = 16'h96A4; 6'd1: pc_w = 16'hC05F; 6'd2: pc_w = 16'h49AB; 6'd3: pc_w = 16'h199F;
            6'd4: pc_w = 16'hE684; 6'd5: pc_w = 16'hCAD6; default: pc_w = 16'h0000;
        endcase
    end else begin                                                        // dkgensanm72 checksums
        case (pc_i)
            6'd0: pc_w = 16'hB4C8; 6'd1: pc_w = 16'hF8DC; 6'd2: pc_w = 16'hBAD3; 6'd3: pc_w = 16'hED48;
            6'd4: pc_w = 16'h0879; 6'd5: pc_w = 16'hB31C; default: pc_w = 16'h0000;
        endcase
    end
end
always_ff @(posedge clk) begin
    if (reset) pc_on <= 1'b0;
    else if (prot_code || prot_crc) begin pc_on <= 1'b1; pc_i <= 6'd0; pc_crc <= prot_crc; end
    else if (pc_on) begin
        pc_i <= pc_i + 6'd1;
        if (pc_i == (pc_crc ? 6'd8 : 6'd47)) pc_on <= 1'b0;
    end
end
// the code is stored as the CPU reads it (the RAM holds inverted CPU writes; copies bypass the inversion)
always_comb begin
    mpr_i = '0;
    if (mcu_set) begin
        mpr_i[14].b_addr = {5'd0, xa[11:1]}; mpr_i[15].b_addr = {5'd0, xa[11:1]};
        mpr_i[14].b_d = mcs51_0_o.x_do; mpr_i[15].b_d = mcs51_0_o.x_do;
        mpr_i[14].b_we = x_req && x_dpr && mcs51_0_o.x_wr && x_ack && !xa[0];
        mpr_i[15].b_we = x_req && x_dpr && mcs51_0_o.x_wr && x_ack && xa[0];
    end
    if (prot_set && pc_on) begin
        mpr_i[14].b_addr = {5'd0, pc_crc ? 11'h7F0 + {5'd0, pc_i} : {5'd0, pc_i}};
        mpr_i[15].b_addr = mpr_i[14].b_addr;
        mpr_i[14].b_d = pc_w[7:0]; mpr_i[15].b_d = pc_w[15:8];
        mpr_i[14].b_we = 1'b1; mpr_i[15].b_we = 1'b1;
    end
end

logic [23:0] smp_start;
logic        smp_ok;
always_comb begin
    smp_start = 24'd0; smp_ok = 1'b0;
    if (machine == 8'd8) begin                          // dbreedm72
        smp_ok = acc_d[7:0] < 8'd9;
        case (acc_d[3:0])
            4'd0: smp_start = 24'h00000; 4'd1: smp_start = 24'h00020; 4'd2: smp_start = 24'h02C40;
            4'd3: smp_start = 24'h08160; 4'd4: smp_start = 24'h0C8C0; 4'd5: smp_start = 24'h0FFE0;
            4'd6: smp_start = 24'h13000; 4'd7: smp_start = 24'h15820; 4'd8: smp_start = 24'h15F40;
            default: ;
        endcase
    end else begin                                      // dkgensanm72
        smp_ok = acc_d[7:0] < 8'd28;
        case (acc_d[4:0])
            5'd0:  smp_start = 24'h00000; 5'd1:  smp_start = 24'h00020; 5'd2:  smp_start = 24'h01800; 5'd3:  smp_start = 24'h02DA0;
            5'd4:  smp_start = 24'h03BE0; 5'd5:  smp_start = 24'h05AE0; 5'd6:  smp_start = 24'h06100; 5'd7:  smp_start = 24'h06DE0;
            5'd8:  smp_start = 24'h07260; 5'd9:  smp_start = 24'h07A60; 5'd10: smp_start = 24'h08720; 5'd11: smp_start = 24'h0A5C0;
            5'd12: smp_start = 24'h0C3C0; 5'd13: smp_start = 24'h0C7A0; 5'd14: smp_start = 24'h0E140; 5'd15: smp_start = 24'h0FB00;
            5'd16: smp_start = 24'h10FA0; 5'd17: smp_start = 24'h10FC0; 5'd18: smp_start = 24'h10FE0; 5'd19: smp_start = 24'h11F40;
            5'd20: smp_start = 24'h12B20; 5'd21: smp_start = 24'h130A0; 5'd22: smp_start = 24'h13C60; 5'd23: smp_start = 24'h14740;
            5'd24: smp_start = 24'h153C0; 5'd25: smp_start = 24'h197E0; 5'd26: smp_start = 24'h1AF40; 5'd27: smp_start = 24'h1C080;
            default: ;
        endcase
    end
end

// ------------------------------------------------------------------ M85 trackballs: 2 x uPD4701A (pool upd4701_0 / _1)
//   I/O 08-0F read: D7-0 = player 1 chip, D15-8 = player 2 chip (per byte lane); U/L = A1, X/Y = A2. /CS low for the
//   access (B_RAM + B_DONE), so the chip latches on the first clock and D is captured on the second.
//   Port 02 bit 6 holds both counters' resets. Counts = changes of the framework trackball counters (tb_pos).
//   Switches: button 1 = /LEFT, button 2 = /RIGHT (IN0 bits 6 / 5 player 1, 14 / 13 player 2).
wire tb_cs = acc_rgn == R_IO && tb_rd_a(acc_a, acc_wr) && (bst == B_RAM || bst == B_DONE);
logic [47:0] tb_q;
always_ff @(posedge clk) tb_q <= (variant == V_M85) ? tb_pos : tb_q;
wire  [11:0] tb_d [0:3];
assign tb_d[0] = tb_pos[11:0]  - tb_q[11:0];
assign tb_d[1] = tb_pos[23:12] - tb_q[23:12];
assign tb_d[2] = tb_pos[35:24] - tb_q[35:24];
assign tb_d[3] = tb_pos[47:36] - tb_q[47:36];
always_comb begin
    upd4701_0_i          = '0;
    upd4701_0_i.rst      = reset | (variant != V_M85);
    upd4701_0_i.cs_n     = ~(tb_cs && acc_lo);
    upd4701_0_i.xy       = acc_a[2];
    upd4701_0_i.ul       = acc_a[1];
    upd4701_0_i.resetx   = port02[6];
    upd4701_0_i.resety   = port02[6];
    upd4701_0_i.x_stb    = variant == V_M85 && tb_d[0] != 12'd0;
    upd4701_0_i.x_d      = tb_d[0];
    upd4701_0_i.y_stb    = variant == V_M85 && tb_d[1] != 12'd0;
    upd4701_0_i.y_d      = tb_d[1];
    upd4701_0_i.left_n   = in_ports[6];
    upd4701_0_i.right_n  = in_ports[5];
    upd4701_0_i.middle_n = 1'b1;
    upd4701_1_i          = upd4701_0_i;
    upd4701_1_i.cs_n     = ~(tb_cs && acc_hi);
    upd4701_1_i.x_stb    = variant == V_M85 && tb_d[2] != 12'd0;
    upd4701_1_i.x_d      = tb_d[2];
    upd4701_1_i.y_stb    = variant == V_M85 && tb_d[3] != 12'd0;
    upd4701_1_i.y_d      = tb_d[3];
    upd4701_1_i.left_n   = in_ports[14];
    upd4701_1_i.right_n  = in_ports[13];
end

// ------------------------------------------------------------------ hiscore: work RAM port B (TODO: MRA entries)
always_comb begin
    pr_i = cpr_i | vpr_i | ppr_i | mpr_i;
    pr_i[22:20] = pc_pr_i | vpr_i[22:20];
    pr_i[0].b_addr = {3'd0, hs_address[13:1]};
    pr_i[1].b_addr = {3'd0, hs_address[13:1]};
    pr_i[0].b_d    = hs_data_in;
    pr_i[1].b_d    = hs_data_in;
    pr_i[0].b_we   = hs_write & ~hs_address[0];
    pr_i[1].b_we   = hs_write &  hs_address[0];
end
assign hs_data_out = hs_address[0] ? pr_o[1].b_q : pr_o[0].b_q;

endmodule
