// Intel 8259A / NEC uPD71059 programmable interrupt controller.
// Based on MAME pic8259.cpp (Wilbert Pol, BSD-3-Clause)
//
// MAME re-evaluates the interrupt output in a zero-delay timer (irq_timer_tick) that every write, acknowledge and
// polled read schedules, and every IR line change schedules while no 8080 INTA sequence is running. Here that timer is
// the `pend` flag: the tick runs at the start of the next clock (combinational `tk_*`), BEFORE that clock's IR changes
// and CPU operation, so an operation in the clock right after an event already sees the re-evaluated level, exactly as
// MAME sees it once its timer has fired. Per clock, in MAME's order:
//   1. tick (if pend):        current_level / INT from the state after the previous clock
//   2. IR line changes:       IR0..IR7 in order (rising edge sets IRR, falling edge clears it; schedules the tick
//                             unless an 8080 INTA sequence is running)
//   3. one CPU operation:     write / read (poll side effects) / INTA pulse
// int_o is registered: it shows INT after the clock's steps (one clock after the tick that changed it).
//
// INTA: one `inta` pulse per INTA bus cycle, inta_d = the data for that cycle (combinational, valid in the pulse clock).
//   x86 mode (ICW4 bit 0, or FORCE_X86): two pulses. The first is MAME's acknowledge() (ISR / IRR update, vector
//   latched; its data is what acknowledge() returns, which an 8086 ignores); the second returns the latched vector,
//   no side effects.
//   8080 mode: three pulses = MAME's three acknowledge() calls (CD opcode, vector low, vector high).
// Cascade: when the acknowledged level is a slave input of a cascaded master, ack_slave is high for the pulse and the
// board drives the slave's inta_d instead (MAME read_slave_ack_callback with ack_level).

module pic8259sv #(
    parameter bit FORCE_X86 = 1'b0          // 1: always x86 mode (MAME v5x_icu / mk98pic)
) (
    input  logic       clk,
    input  logic       rst,                 // synchronous device reset (MAME device_reset); sp sampled
    input  logic       sp,                  // SP/EN: 1 = master, 0 = slave (MAME in_sp_callback, default 1)
    input  logic [7:0] ir,                  // IR0-IR7 line levels
    input  logic       wr,                  // one-clock write strobe (CS + WR)
    input  logic       rd,                  // one-clock read strobe (CS + RD; polled-read side effects)
    input  logic       a0,
    input  logic [7:0] din,
    output logic [7:0] dout,                // read data for a0, combinational
    input  logic       inta,                // one-clock strobe per INTA bus cycle
    output logic [7:0] inta_d,              // data for this INTA cycle, combinational
    output logic       ack_slave,           // this cycle's data comes from slave ack_level (cascade)
    output logic [2:0] ack_level,
    output logic       int_o
);

// MAME's state ICW1 (0) is never entered: reset goes to READY, ICW1 itself moves to ICW2
localparam logic [2:0] S_ICW2 = 3'd1, S_ICW3 = 3'd2, S_ICW4 = 3'd3, S_READY = 3'd4;

logic [2:0] st;
logic [7:0] isr, irr, imr, lines, ocw3, slave_m, base, vah, val;
logic [2:0] prio;
logic       master, ltim, vsize, cascade, icw4_need, nested, aeoi, x86m;
/* verilator lint_off UNUSED */
logic [1:0] mode;                           // ICW4 BUF / M/S: stored, unused (as MAME)
/* verilator lint_on UNUSED */
logic       lvl_ok;                         // current_level != -1
logic [2:0] lvl;
logic       int_q, pend;
logic [1:0] iseq;                           // 8080 INTA sequence
logic       xph;                            // x86: first pulse done, second returns xvec
logic [7:0] xvec;
logic       xslv;
logic [2:0] xlvl;

wire is_x86 = FORCE_X86 | x86m;
wire cas_m  = master & cascade;             // m_master && m_cascade

// ---- 1. tick (MAME irq_timer_tick) on the state left by the previous clock
logic       t_ok, t_int;
logic [2:0] t_lvl;
always_comb begin : b_1
    logic       stop;
    logic [2:0] q;
    logic [7:0] mk;
    t_ok = 1'b0; t_lvl = 3'd0; stop = 1'b0;
    for (int n = 0; n < 8; n++) begin
        q  = prio + (3'(n));
        mk = 8'd1 << q;
        if (!stop) begin
            if ((isr & mk) != 0 && !(cas_m && nested && (slave_m & mk) != 0)) stop = 1'b1;
            else if (st == S_READY && (irr & mk) != 0 && (imr & mk) == 0) begin
                t_ok = 1'b1; t_lvl = q; stop = 1'b1;
            end else if ((isr & mk) != 0 && cas_m && nested && (slave_m & mk) != 0) stop = 1'b1;
        end
    end
    t_int = t_ok;
end

wire       c_ok  = pend ? t_ok  : lvl_ok;      // current_level as the operation sees it
wire [2:0] c_lvl = pend ? t_lvl : lvl;
wire       c_int = pend ? t_int : int_q;
wire [7:0] c_mk  = 8'd1 << c_lvl;

// ---- 2. IR line changes (MAME set_irq_line, lines 0..7)
wire [7:0] rise = ir & ~lines;
wire [7:0] fall = ~ir & lines;
wire [7:0] irr1 = (irr | rise) & ~fall;
wire       ir_ev = (rise | fall) != 8'd0;

// ---- 3. operation data (from the state after step 2)
wire       ack_to_slave = cascade && master && c_ok && slave_m[c_lvl];
wire [7:0] spur = base + 8'd7;

always_comb begin
    dout = 8'h00;
    if (!a0) begin
        if (ocw3[2])      dout = c_ok ? {5'b10000, c_lvl} : 8'h00;
        else if (ocw3[0]) dout = isr & ~imr;
        else              dout = irr1;
    end else              dout = imr;
end

always_comb begin
    inta_d = 8'h00; ack_slave = 1'b0; ack_level = (is_x86 && xph) ? xlvl : c_lvl;
    if (is_x86) begin
        if (xph) begin
            inta_d = xvec; ack_slave = xslv;
        end else if (c_ok) begin
            ack_slave = ack_to_slave;
            inta_d    = {5'd0, c_lvl} + base;
        end else
            inta_d = spur;
    end else begin
        case (iseq)
            2'd0:    begin ack_slave = cascade && master && c_ok && slave_m[c_lvl]; inta_d = 8'hCD; end
            2'd1:    begin ack_slave = cascade && master && c_ok && slave_m[c_lvl];
                           inta_d = val + ({5'd0, c_ok ? c_lvl : 3'd7} << (2'd3 - {1'b0, vsize})); end  // MAME: level -1 & 7 = 7
            default: begin ack_slave = cascade && master && c_ok && slave_m[c_lvl]; inta_d = vah; end
        endcase
    end
    if (ack_slave) inta_d = 8'h00;           // the slave drives the bus
end

// ---- state update
always_ff @(posedge clk) begin
    if (rst) begin
        st <= S_READY; isr <= 8'd0; irr <= 8'd0; lines <= 8'd0; prio <= 3'd0; imr <= 8'd0; ocw3 <= 8'd0;
        ltim <= 1'b0; vsize <= 1'b0; cascade <= 1'b0; icw4_need <= 1'b0; base <= 8'd0; slave_m <= 8'd0;
        nested <= 1'b0; mode <= 2'd0; aeoi <= 1'b0; x86m <= 1'b0; val <= 8'd0; vah <= 8'd0;
        lvl_ok <= 1'b0; lvl <= 3'd0; iseq <= 2'd0; int_q <= 1'b0; pend <= 1'b0; xph <= 1'b0; xvec <= 8'd0;
        xslv <= 1'b0; xlvl <= 3'd0; master <= sp;
    end else begin : b_2
        logic [7:0] n_isr, n_irr, mk;
        logic       n_pend, done;
        // 1. tick
        lvl_ok <= c_ok; lvl <= c_lvl; int_q <= c_int;
        // 2. IR lines
        n_irr  = irr1;
        n_isr  = isr;
        n_pend = ir_ev && iseq == 2'd0;
        lines <= ir;
        // 3. operation
        if (wr) begin
            n_pend = 1'b1;
            if (!a0) begin
                if (din[4]) begin                                   // ICW1
                    imr <= 8'd0; n_isr = 8'd0; slave_m <= 8'd0;
                    ltim <= din[3]; vsize <= din[2]; cascade <= ~din[1]; icw4_need <= din[0];
                    val <= {din[7:5], 5'd0}; st <= S_ICW2; lvl_ok <= 1'b0; iseq <= 2'd0;
                    n_irr = din[3] ? ir : 8'd0;     // MAME: m_irr = level ? m_irq_lines : 0 (lines after step 2)
                    int_q <= 1'b0; xph <= 1'b0;
                end else if (st == S_READY) begin
                    if ((din & 8'h98) == 8'h08) begin : b_3                // OCW3
                        logic [7:0] o;
                        o = ocw3;
                        if (din[1]) o = {o[7:1], din[0]};
                        if (din[2]) o = o | 8'h04;
                        if (din[6]) o = {o[7:6], din[5], o[4:0]};
                        ocw3 <= o;
                    end else if ((din & 8'h18) == 8'h00) begin       // OCW2
                        mk = 8'd1 << din[2:0];
                        case (din[7:5])
                            3'd0: prio <= 3'd0;
                            3'd1, 3'd5: begin                        // non-specific EOI (rotate on 5)
                                done = 1'b0;
                                for (int n = 0; n < 8; n++) begin : b_4
                                    logic [7:0] m2;
                                    m2 = 8'd1 << (3'(prio + (3'(n))));
                                    if (!done && (n_isr & m2) != 0) begin
                                        n_isr = n_isr & ~m2; done = 1'b1;
                                        if (din[7]) prio <= prio + 3'd1;
                                    end
                                end
                            end
                            3'd2: ;
                            3'd3: if ((n_isr & mk) != 0) n_isr = n_isr & ~mk;
                            3'd4: prio <= prio + 3'd1;
                            3'd6: prio <= din[2:0] + 3'd1;
                            3'd7: if ((n_isr & mk) != 0) begin n_isr = n_isr & ~mk; prio <= din[2:0] + 3'd1; end
                        endcase
                    end
                end
            end else begin
                case (st)
                    S_ICW2: begin
                        base <= {din[7:3], 3'd0}; vah <= din;
                        st <= cascade ? S_ICW3 : (icw4_need ? S_ICW4 : S_READY);
                    end
                    S_ICW3: begin slave_m <= din; st <= icw4_need ? S_ICW4 : S_READY; end
                    S_ICW4: begin
                        nested <= din[4]; mode <= din[3:2]; aeoi <= din[1]; x86m <= din[0]; st <= S_READY;
                    end
                    S_READY: imr <= din;
                    default: ;
                endcase
            end
        end else if (rd) begin
            if (!a0 && ocw3[2]) begin                                // polled read
                if (c_ok) begin
                    if (!ltim && (!master || !slave_m[c_lvl])) n_irr = n_irr & ~c_mk;
                    if (!aeoi) n_isr = n_isr | c_mk;
                    n_pend = 1'b1;
                end
                ocw3 <= ocw3 & 8'hFB;
            end
        end else if (inta) begin
            if (is_x86) begin
                if (xph) xph <= 1'b0;
                else begin
                    xph <= 1'b1; xvec <= inta_d; xslv <= ack_slave; xlvl <= c_lvl;
                    if (c_ok) begin
                        if (!ltim && (!master || !slave_m[c_lvl])) n_irr = n_irr & ~c_mk;
                        if (!aeoi) n_isr = n_isr | c_mk;
                        n_pend = 1'b1;
                    end
                end
            end else begin
                case (iseq)
                    2'd0: begin
                        if (c_ok) begin
                            if (!ltim && (!master || !slave_m[c_lvl])) n_irr = n_irr & ~c_mk;
                            n_isr = n_isr | c_mk;
                        end
                        iseq <= 2'd1;
                    end
                    2'd1: iseq <= 2'd2;
                    default: begin
                        iseq <= 2'd0;
                        if (aeoi && c_ok) n_isr = n_isr & ~c_mk;
                        n_pend = 1'b1;
                    end
                endcase
            end
        end
        irr <= n_irr; isr <= n_isr; pend <= n_pend;
    end
end

assign int_o = int_q;

endmodule
