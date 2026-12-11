// Fujitsu MB8421 / MB8431 (and IDT7130 / IDT71321 / CY7C131) dual-port SRAM mailbox interrupts.
// Based on MAME mb8421.cpp (hap, AJR, BSD-3-Clause)
//
// The storage is not in this module: a board keeps it in its RAM (pool) blocks and reports every access here. Only the
// two mailbox flags live here:
//   left write  to the last word (2^AW - 1)      -> INTR set     right read of the last word      -> INTR clear
//   right write to the word before it (2^AW - 2) -> INTL set     left read of that word           -> INTL clear
// One access per side per clock (one-clock strobes); with both sides in the same clock the left access is applied
// first. A 16-bit pair (MB8421 + MB8431) uses the word address for both sides; the byte lane does not matter.

module mb8421sv #(
    parameter int AW = 11                   // address bits: 10 (IDT7130 / CY7C131), 11 (MB8421 / IDT71321)
) (
    input  logic          clk,
    input  logic          rst,              // device reset: both flags clear
    input  logic          l_acc,            // left-side access strobe
    input  logic          l_we,
    input  logic [AW-1:0] l_addr,
    input  logic          r_acc,            // right-side access strobe
    input  logic          r_we,
    input  logic [AW-1:0] r_addr,
    output logic          intl,             // to the left CPU
    output logic          intr              // to the right CPU
);

localparam logic [AW-1:0] A_R = '1;         // INTR mailbox
localparam logic [AW-1:0] A_L = A_R - 1'b1; // INTL mailbox

always_ff @(posedge clk) begin
    if (rst) begin
        intl <= 1'b0;
        intr <= 1'b0;
    end else begin : step
        logic nl, nr;
        nl = intl; nr = intr;
        if (l_acc) begin
            if (l_we && l_addr == A_R) nr = 1'b1;
            else if (!l_we && l_addr == A_L) nl = 1'b0;
        end
        if (r_acc) begin
            if (r_we && r_addr == A_L) nl = 1'b1;
            else if (!r_we && r_addr == A_R) nr = 1'b0;
        end
        intl <= nl;
        intr <= nr;
    end
end

endmodule
