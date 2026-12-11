// NEC uPD4701A 2-axis incremental encoder counter (trackball / spinner interface).
// Based on MAME upd4701.cpp (smf, AJR, BSD-3-Clause)
// Copyright (C) 2026 Rodimus
//
// Pins as on the chip, synchronous to clk: /CS, X/Y, U/L, RESET X, RESET Y, /LEFT /RIGHT /MIDDLE in; D7-0, /CF, /SF
// out. The quadrature pins Xa / Xb / Ya / Yb are replaced by count inputs: a one-clock strobe with a 12-bit delta (two's
// complement), as a board gets motion from the MiSTer framework.
//   /CS falling: X and Y (count - start, 12 bits) and the switches are latched (switch bit 3 = any switch down),
//                /CF goes high (inactive) and stays high while /CS is low.
//   D = {switches latch, 12-bit latch of X (X/Y = 0) or Y (X/Y = 1)}, upper byte with U/L = 1. Valid while /CS is low.
//   RESET X / Y rising: the counter's start = its count; counts are ignored while the line is high.
//   A non-zero count with /CS high sets /CF low. /SF low while any switch is down.
// Order of the inputs within one clock: switches, resets, counts, then /CS, X/Y, U/L (D / flags show the result).

module upd4701sv (
    input  logic        clk,
    input  logic        rst,            // power-on state (MAME constructor values)
    input  logic        cs_n,
    input  logic        xy,
    input  logic        ul,
    input  logic        resetx,
    input  logic        resety,
    input  logic        x_stb,          // count X: delta x_d
    input  logic [11:0] x_d,
    input  logic        y_stb,
    input  logic [11:0] y_d,
    input  logic        left_n,
    input  logic        right_n,
    input  logic        middle_n,
    output logic  [7:0] d,
    output logic        cf_n,
    output logic        sf_n
);

logic        cs_q, xy_q, ul_q, rx_q, ry_q;
logic [11:0] x, y, sx, sy, lx, ly;
logic  [2:0] sw;                        // {left, right, middle} down
logic  [3:0] lsw;
logic        cf;

always_ff @(posedge clk) begin
    if (rst) begin
        cs_q <= 1'b1; xy_q <= 1'b0; ul_q <= 1'b0; rx_q <= 1'b0; ry_q <= 1'b0;
        x <= 12'd0; y <= 12'd0; sx <= 12'd0; sy <= 12'd0; lx <= 12'd0; ly <= 12'd0;
        sw <= 3'd0; lsw <= 4'd0; cf <= 1'b1;
    end else begin : step
        logic [11:0] nx, ny;
        logic        ncf;
        logic  [2:0] nsw;
        nsw = {~left_n, ~right_n, ~middle_n};
        nx = x; ny = y; ncf = cf;
        // resets: start = count on the rising edge
        if (resetx && !rx_q) sx <= x;
        if (resety && !ry_q) sy <= y;
        // counts
        if (x_stb && !resetx && x_d != 12'd0) begin nx = x + x_d; if (cs_q) ncf = 1'b0; end
        if (y_stb && !resety && y_d != 12'd0) begin ny = y + y_d; if (cs_q) ncf = 1'b0; end
        // /CS falling: latch
        if (!cs_n && cs_q) begin
            lx  <= nx - ((resetx && !rx_q) ? x : sx);
            ly  <= ny - ((resety && !ry_q) ? y : sy);
            lsw <= {nsw != 3'd0, nsw};
            ncf = 1'b1;
        end
        x <= nx; y <= ny; cf <= ncf; sw <= nsw;
        rx_q <= resetx; ry_q <= resety;
        cs_q <= cs_n; xy_q <= xy; ul_q <= ul;
    end
end

wire [15:0] dw = {lsw, xy_q ? ly : lx};
assign d    = ul_q ? dw[15:8] : dw[7:0];
assign cf_n = cf;
assign sf_n = sw == 3'd0;

endmodule
