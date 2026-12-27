`timescale 1ns/1ps
// IEEE 1149.1 style Test Access Port: 16-state controller, 4-bit instruction
// register, IDCODE and BYPASS registers. The boundary-scan and memory-BIST data
// registers live outside and are controlled through the sel/capture/shift/update
// strobes. Shift registers move on rising TCK; TDO and all update latches
// change on falling TCK.
module jtag_tap #(
    parameter [31:0] IDCODE = 32'h14D42001   // bit 0 must be 1
) (
    input  wire tck, tms, tdi, trst_n,
    output reg  tdo,
    output reg  tdo_en,        // high only while shifting; drives the pad enable
    // data-register strobes, valid between two rising TCK edges
    output wire capture_dr, shift_dr, update_dr,
    output wire sel_bsr, sel_bist, extest,
    input  wire bsr_so, bist_so
);
    localparam [3:0] TLR = 4'hF, RTI = 4'hC,
        SEL_DR = 4'h7, CAP_DR = 4'h6, SH_DR = 4'h2, EX1_DR = 4'h1,
        PAU_DR = 4'h3, EX2_DR = 4'h0, UPD_DR = 4'h5,
        SEL_IR = 4'h4, CAP_IR = 4'hE, SH_IR = 4'hA, EX1_IR = 4'h9,
        PAU_IR = 4'hB, EX2_IR = 4'h8, UPD_IR = 4'hD;

    localparam [3:0] I_EXTEST = 4'b0000, I_SAMPLE = 4'b0001,
        I_IDCODE = 4'b0010, I_BIST = 4'b1000;   // everything else is BYPASS

    // ---- TAP controller ---------------------------------------------------
    reg [3:0] state;
    always @(posedge tck or negedge trst_n) begin
        if (!trst_n) state <= TLR;
        else case (state)
            TLR:    state <= tms ? TLR    : RTI;
            RTI:    state <= tms ? SEL_DR : RTI;
            SEL_DR: state <= tms ? SEL_IR : CAP_DR;
            CAP_DR: state <= tms ? EX1_DR : SH_DR;
            SH_DR:  state <= tms ? EX1_DR : SH_DR;
            EX1_DR: state <= tms ? UPD_DR : PAU_DR;
            PAU_DR: state <= tms ? EX2_DR : PAU_DR;
            EX2_DR: state <= tms ? UPD_DR : SH_DR;
            UPD_DR: state <= tms ? SEL_DR : RTI;
            SEL_IR: state <= tms ? TLR    : CAP_IR;
            CAP_IR: state <= tms ? EX1_IR : SH_IR;
            SH_IR:  state <= tms ? EX1_IR : SH_IR;
            EX1_IR: state <= tms ? UPD_IR : PAU_IR;
            PAU_IR: state <= tms ? EX2_IR : PAU_IR;
            EX2_IR: state <= tms ? UPD_IR : SH_IR;
            UPD_IR: state <= tms ? SEL_DR : RTI;
        endcase
    end
    assign capture_dr = (state == CAP_DR);
    assign shift_dr   = (state == SH_DR);
    assign update_dr  = (state == UPD_DR);

    // ---- Instruction register ----------------------------------------------
    reg [3:0] ir_shift, ir;
    always @(posedge tck or negedge trst_n) begin
        if (!trst_n)              ir_shift <= 4'b0001;
        else if (state == CAP_IR) ir_shift <= 4'b0001;   // the standard fixes the low bits to 01
        else if (state == SH_IR)  ir_shift <= {tdi, ir_shift[3:1]};
    end
    always @(negedge tck or negedge trst_n) begin
        if (!trst_n)              ir <= I_IDCODE;
        else if (state == TLR)    ir <= I_IDCODE;
        else if (state == UPD_IR) ir <= ir_shift;
    end
    wire sel_id = (ir == I_IDCODE);
    assign extest   = (ir == I_EXTEST);
    assign sel_bsr  = extest || (ir == I_SAMPLE);
    assign sel_bist = (ir == I_BIST);

    // ---- IDCODE and BYPASS -------------------------------------------------
    reg [31:0] id_shift;
    reg        bypass;
    always @(posedge tck or negedge trst_n) begin
        if (!trst_n) begin
            id_shift <= IDCODE;
            bypass   <= 1'b0;
        end else if (capture_dr) begin
            id_shift <= IDCODE;
            bypass   <= 1'b0;
        end else if (shift_dr) begin
            id_shift <= {tdi, id_shift[31:1]};
            bypass   <= tdi;
        end
    end

    // ---- TDO ----------------------------------------------------------------
    wire dr_so = sel_bsr ? bsr_so : sel_bist ? bist_so : sel_id ? id_shift[0] : bypass;
    always @(negedge tck or negedge trst_n) begin
        if (!trst_n) begin
            tdo    <= 1'b0;
            tdo_en <= 1'b0;
        end else begin
            tdo    <= (state == SH_IR) ? ir_shift[0] : dr_so;
            tdo_en <= (state == SH_IR) || shift_dr;
        end
    end
endmodule
