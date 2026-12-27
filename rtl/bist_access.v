`timescale 1ns/1ps
// JTAG data register that starts the memory BIST and reads its result.
//
//   shift in : bit 0 = 1 starts a test (ignored while one is running)
//   shift out: {fail_elem, fail_bits, fail_addr, fail, done, busy}, bit 0 first
//
// TCK and the memory clock are unrelated. A request toggle crosses to clk and
// comes back as an acknowledge once the test has finished. The wide result bus
// is only read after that, when it has stopped changing, so the two toggles are
// the only signals that need synchronizers.
module bist_access #(parameter AW = 4, parameter DW = 8) (
    input  wire          tck, trst_n, tdi,
    input  wire          sel, capture_dr, shift_dr, update_dr,
    output wire          so,
    input  wire          clk, rst_n,
    output wire          bist_start,
    input  wire          bist_done, bist_fail,
    input  wire [AW-1:0] bist_fail_addr,
    input  wire [DW-1:0] bist_fail_bits,
    input  wire [2:0]    bist_fail_elem
);
    localparam W = AW + DW + 6;

    // ---- TCK side. The request uses the system reset, so a JTAG reset does
    //      not disturb a test that is already running.
    reg         req, ran;
    reg  [1:0]  ack_sync;
    reg  [W-1:0] sr;
    reg         ack;
    wire        busy = req ^ ack_sync[1];
    wire        done = ran && !busy;

    always @(posedge tck or negedge rst_n) begin
        if (!rst_n) ack_sync <= 2'b00;
        else        ack_sync <= {ack_sync[0], ack};
    end
    always @(posedge tck or negedge trst_n) begin
        if (!trst_n) sr <= {W{1'b0}};
        else if (sel && capture_dr)
            sr <= done ? {bist_fail_elem, bist_fail_bits, bist_fail_addr, bist_fail, 1'b1, 1'b0}
                       : {{(W-1){1'b0}}, busy};
        else if (sel && shift_dr)
            sr <= {tdi, sr[W-1:1]};
    end
    always @(negedge tck or negedge rst_n) begin
        if (!rst_n) begin
            req <= 1'b0;
            ran <= 1'b0;
        end else if (sel && update_dr && sr[0] && !busy) begin
            req <= ~req;
            ran <= 1'b1;
        end
    end
    assign so = sr[0];

    // ---- Memory-clock side
    reg [1:0] req_sync;
    reg       taken, running;
    assign bist_start = (req_sync[1] != taken) && !running;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            req_sync <= 2'b00;
            taken    <= 1'b0;
            running  <= 1'b0;
            ack      <= 1'b0;
        end else begin
            req_sync <= {req_sync[0], req};
            if (bist_start) begin
                taken   <= req_sync[1];
                running <= 1'b1;
            end else if (running && bist_done) begin
                running <= 1'b0;
                ack     <= taken;
            end
        end
    end
endmodule
