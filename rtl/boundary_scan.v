`timescale 1ns/1ps
// Boundary-scan register. Shift order: TDI -> output cells -> input cells -> TDO.
// Input cells only observe. Output cells can drive the pins during EXTEST.
module boundary_scan #(parameter NI = 4, parameter NO = 4) (
    input  wire          tck, trst_n, tdi,
    input  wire          sel, capture_dr, shift_dr, update_dr, extest,
    output wire          so,
    input  wire [NI-1:0] pin_in,      // from the input pads
    input  wire [NO-1:0] core_out,    // from the chip logic
    output wire [NO-1:0] pin_out      // to the output pads
);
    reg [NI+NO-1:0] sr;
    reg [NO-1:0]    hold;
    always @(posedge tck or negedge trst_n) begin
        if (!trst_n)                sr <= {(NI+NO){1'b0}};
        else if (sel && capture_dr) sr <= {core_out, pin_in};
        else if (sel && shift_dr)   sr <= {tdi, sr[NI+NO-1:1]};
    end
    // The hold stage keeps the pins steady while new data is shifting.
    always @(negedge tck or negedge trst_n) begin
        if (!trst_n)               hold <= {NO{1'b0}};
        else if (sel && update_dr) hold <= sr[NI+NO-1:NI];
    end
    assign so      = sr[0];
    assign pin_out = extest ? hold : core_out;
endmodule
