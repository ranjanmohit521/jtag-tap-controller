`timescale 1ns/1ps
// Simulation only. SRAM with one injectable stuck-at cell.
module sram_sa (
    input  wire       clk, en, we,
    input  wire [3:0] addr,
    input  wire [7:0] wdata,
    output reg  [7:0] rdata,
    input  wire       flt_en, flt_val,
    input  wire [3:0] flt_addr,
    input  wire [2:0] flt_bit
);
    reg [7:0] mem [0:15];
    reg [7:0] q;
    always @(posedge clk) if (en) begin
        if (we) mem[addr] <= wdata;
        else begin
            q = mem[addr];
            if (flt_en && addr == flt_addr) q[flt_bit] = flt_val;
            rdata <= q;
        end
    end
endmodule

// Two chips on one JTAG chain: TDI -> A -> B -> TDO. The four outputs of A are
// wired to the four inputs of B through nets that can be broken.
module board (
    input  wire       tck, tms, tdi, trst_n, clk, rst_n,
    output wire       tdo, tdo_en,
    input  wire [3:0] a_in,
    output wire [3:0] a_out, b_in, b_out,
    // net fault: 0 none, 1 stuck-0, 2 stuck-1/open, 3 short (AND), 4 short (OR)
    input  wire [2:0] net_flt,
    input  wire [1:0] net_i, net_j,
    // stuck-at cell in the memory of chip A
    input  wire       flt_en, flt_val,
    input  wire [3:0] flt_addr,
    input  wire [2:0] flt_bit
);
    reg [3:0] net;
    always @* begin
        net = a_out;
        case (net_flt)
            3'd1: net[net_i] = 1'b0;
            3'd2: net[net_i] = 1'b1;
            3'd3: begin net[net_i] = a_out[net_i] & a_out[net_j]; net[net_j] = a_out[net_i] & a_out[net_j]; end
            3'd4: begin net[net_i] = a_out[net_i] | a_out[net_j]; net[net_j] = a_out[net_i] | a_out[net_j]; end
            default: ;
        endcase
    end
    assign b_in = net;

    wire a_tdo, a_en, a_we, b_en, b_we;
    wire [3:0] a_ma, b_ma;
    wire [7:0] a_wd, a_rd, b_wd, b_rd;
    jtag_chip #(.IDCODE(32'h14D42001)) a (.tck(tck), .tms(tms), .tdi(tdi), .trst_n(trst_n),
        .tdo(a_tdo), .tdo_en(), .clk(clk), .rst_n(rst_n), .pin_in(a_in), .pin_out(a_out),
        .f_en(1'b0), .f_we(1'b0), .f_addr(4'd0), .f_wdata(8'd0), .f_rdata(),
        .m_en(a_en), .m_we(a_we), .m_addr(a_ma), .m_wdata(a_wd), .m_rdata(a_rd));
    jtag_chip #(.IDCODE(32'h14D43001)) b (.tck(tck), .tms(tms), .tdi(a_tdo), .trst_n(trst_n),
        .tdo(tdo), .tdo_en(tdo_en), .clk(clk), .rst_n(rst_n), .pin_in(b_in), .pin_out(b_out),
        .f_en(1'b0), .f_we(1'b0), .f_addr(4'd0), .f_wdata(8'd0), .f_rdata(),
        .m_en(b_en), .m_we(b_we), .m_addr(b_ma), .m_wdata(b_wd), .m_rdata(b_rd));
    sram_sa ma (.clk(clk), .en(a_en), .we(a_we), .addr(a_ma), .wdata(a_wd), .rdata(a_rd),
        .flt_en(flt_en), .flt_val(flt_val), .flt_addr(flt_addr), .flt_bit(flt_bit));
    sram_sa mb (.clk(clk), .en(b_en), .we(b_we), .addr(b_ma), .wdata(b_wd), .rdata(b_rd),
        .flt_en(1'b0), .flt_val(1'b0), .flt_addr(4'd0), .flt_bit(3'd0));
endmodule
