`timescale 1ns/1ps
// Example chip: TAP, 8-cell boundary scan and a March C- tested SRAM. The
// inverter stands in for real chip logic.
module jtag_chip #(
    parameter [31:0] IDCODE = 32'h14D42001,
    parameter AW = 4, parameter DW = 8, parameter NUM_BG = 4
) (
    input  wire          tck, tms, tdi, trst_n,
    output wire          tdo, tdo_en,
    input  wire          clk, rst_n,
    input  wire [3:0]    pin_in,
    output wire [3:0]    pin_out,
    // functional memory port
    input  wire          f_en, f_we,
    input  wire [AW-1:0] f_addr,
    input  wire [DW-1:0] f_wdata,
    output wire [DW-1:0] f_rdata,
    // SRAM macro
    output wire          m_en, m_we,
    output wire [AW-1:0] m_addr,
    output wire [DW-1:0] m_wdata,
    input  wire [DW-1:0] m_rdata
);
    wire capture_dr, shift_dr, update_dr, sel_bsr, sel_bist, extest, bsr_so, bist_so;
    wire start, done, fail;
    wire [AW-1:0] fail_addr;
    wire [DW-1:0] fail_bits;
    wire [2:0]    fail_elem;

    jtag_tap #(.IDCODE(IDCODE)) u_tap (
        .tck(tck), .tms(tms), .tdi(tdi), .trst_n(trst_n), .tdo(tdo), .tdo_en(tdo_en),
        .capture_dr(capture_dr), .shift_dr(shift_dr), .update_dr(update_dr),
        .sel_bsr(sel_bsr), .sel_bist(sel_bist), .extest(extest),
        .bsr_so(bsr_so), .bist_so(bist_so));

    boundary_scan #(.NI(4), .NO(4)) u_bsr (
        .tck(tck), .trst_n(trst_n), .tdi(tdi), .sel(sel_bsr),
        .capture_dr(capture_dr), .shift_dr(shift_dr), .update_dr(update_dr),
        .extest(extest), .so(bsr_so),
        .pin_in(pin_in), .core_out(~pin_in), .pin_out(pin_out));

    bist_access #(.AW(AW), .DW(DW)) u_bist (
        .tck(tck), .trst_n(trst_n), .tdi(tdi), .sel(sel_bist),
        .capture_dr(capture_dr), .shift_dr(shift_dr), .update_dr(update_dr), .so(bist_so),
        .clk(clk), .rst_n(rst_n), .bist_start(start), .bist_done(done), .bist_fail(fail),
        .bist_fail_addr(fail_addr), .bist_fail_bits(fail_bits), .bist_fail_elem(fail_elem));

    mbist_wrapper #(.AW(AW), .DW(DW), .NUM_BG(NUM_BG)) u_mem (
        .clk(clk), .rst_n(rst_n),
        .f_en(f_en), .f_we(f_we), .f_addr(f_addr), .f_wdata(f_wdata), .f_rdata(f_rdata),
        .bist_start(start), .bist_busy(), .bist_done(done), .bist_fail(fail),
        .bist_fail_addr(fail_addr), .bist_fail_bits(fail_bits), .bist_fail_elem(fail_elem),
        .m_en(m_en), .m_we(m_we), .m_addr(m_addr), .m_wdata(m_wdata), .m_rdata(m_rdata));
endmodule
