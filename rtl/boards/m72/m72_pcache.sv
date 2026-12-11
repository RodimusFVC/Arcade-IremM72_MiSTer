//============================================================================
//  m72_pcache - IremM72 V30 program ROM cache (ROM in DDR3, cache in pool blocks)
//  Copyright (C) 2026 Rodimus
//
//  The V30 program is two byte planes in the index-0 image (maincpu_hi = even bytes = D7-0 at PLANE_LO,
//  maincpu_lo = odd bytes = D15-8 at PLANE_HI), byte k of a plane = word k. A line is 8 words = one 8-byte DDR3 row
//  from each plane. Direct mapped, 512 lines (4K words): data lanes = pool blocks 20 (D7-0) / 21 (D15-8), tags =
//  block 22 {valid, A18-12}. req = one-clock pulse with wa (word address, A19-1); done pulses with q one or more
//  clocks later (hit: 2 clocks; miss: two row reads + fill).
//============================================================================

module m72_pcache
(
    input  logic        clk,
    input  logic        reset,

    input  logic        req,
    input  logic [18:0] wa,
    output logic        done,
    output logic [15:0] q,

    output logic        dr_req,
    output logic [24:0] dr_addr,
    input  logic        dr_gnt,
    input  logic        dr_rdy,
    input  logic [63:0] dr_q,

    output ram_pool_pkg::pram_i_t [2:0] pr_i,       // port A of blocks 20 / 21 / 22
    input  ram_pool_pkg::pram_o_t [2:0] pr_o
);

localparam logic [24:0] PLANE_LO = 25'h010000;      // maincpu_hi: D7-0
localparam logic [24:0] PLANE_HI = 25'h090000;      // maincpu_lo: D15-8

typedef enum logic [2:0] { S_IDLE, S_LOOK, S_REQ0, S_G0, S_REQ1, S_G1, S_WAIT, S_FILL } st_t;
st_t st;

logic [18:0] a;
logic [63:0] row_lo, row_hi;
logic        got0;
logic        pend;                                  // a request waits (arrived during the tag clear)
logic  [2:0] fi;
logic        clr;                                   // tag clear after reset
logic  [8:0] ci;

wire [7:0] tag_q = pr_o[2].a_q;
wire       hit   = tag_q == {1'b1, a[18:12]};

always_comb begin
    pr_i = '0;
    pr_i[0].a_addr = {4'd0, a[11:0]};
    pr_i[1].a_addr = {4'd0, a[11:0]};
    pr_i[2].a_addr = {7'd0, a[11:3]};
    if (st == S_IDLE && req && !clr) begin
        pr_i[0].a_addr = {4'd0, wa[11:0]};
        pr_i[1].a_addr = {4'd0, wa[11:0]};
        pr_i[2].a_addr = {7'd0, wa[11:3]};
    end
    if (st == S_FILL) begin
        pr_i[0].a_addr = {4'd0, a[11:3], fi};
        pr_i[1].a_addr = {4'd0, a[11:3], fi};
        pr_i[0].a_d    = row_lo[fi*8 +: 8];
        pr_i[1].a_d    = row_hi[fi*8 +: 8];
        pr_i[0].a_we   = 1'b1;
        pr_i[1].a_we   = 1'b1;
        pr_i[2].a_d    = {1'b1, a[18:12]};
        pr_i[2].a_we   = fi == 3'd7;
    end
    if (clr) begin
        pr_i[2].a_addr = {7'd0, ci};
        pr_i[2].a_d    = 8'd0;
        pr_i[2].a_we   = 1'b1;
    end
end

// rom_rows: req is a one-clock pulse, addr held until gnt
assign dr_req  = st == S_REQ0 || st == S_REQ1;
assign dr_addr = (st == S_REQ0 || st == S_G0 ? PLANE_LO : PLANE_HI) + {6'd0, a[18:3], 3'd0};

always_ff @(posedge clk) begin
    done <= 1'b0;
    if (reset) begin
        st <= S_IDLE; clr <= 1'b1; ci <= 9'd0; got0 <= 1'b0; fi <= 3'd0; pend <= 1'b0;
    end else if (clr) begin
        ci <= ci + 9'd1;
        if (ci == 9'h1FF) clr <= 1'b0;
        if (req) begin a <= wa; pend <= 1'b1; end
    end else begin
        if ((st == S_REQ1 || st == S_G1 || st == S_WAIT) && dr_rdy) begin
            if (!got0) begin row_lo <= dr_q; got0 <= 1'b1; end
            else begin row_hi <= dr_q; st <= S_FILL; fi <= 3'd0; end
        end
        case (st)
            S_IDLE: if (req) begin a <= wa; st <= S_LOOK; end
                    else if (pend) begin pend <= 1'b0; st <= S_LOOK; end
            S_LOOK: if (hit) begin
                        q <= {pr_o[1].a_q, pr_o[0].a_q}; done <= 1'b1; st <= S_IDLE;
                    end else begin st <= S_REQ0; got0 <= 1'b0; end
            S_REQ0: st <= S_G0;
            S_G0:   if (dr_gnt) st <= S_REQ1;
            S_REQ1: st <= S_G1;
            S_G1:   if (dr_gnt) st <= S_WAIT;
            S_WAIT: ;
            S_FILL: begin
                        fi <= fi + 3'd1;
                        if (fi == 3'd7) begin
                            q <= {row_hi[a[2:0]*8 +: 8], row_lo[a[2:0]*8 +: 8]}; done <= 1'b1; st <= S_IDLE;
                        end
                    end
            default: st <= S_IDLE;
        endcase
    end
end

endmodule
