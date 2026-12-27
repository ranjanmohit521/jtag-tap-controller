`timescale 1ns/1ps
// Self-checking test of a two-chip JTAG chain. Everything is driven through
// TCK/TMS/TDI and read from TDO; only the state-machine check looks inside.
module tb_jtag;
    localparam [3:0] EXTEST = 0, SAMPLE = 1, IDCODE = 2, BIST = 8, BYPASS = 15;
    reg tck = 0, tms = 1, tdi = 1, trst_n = 1, clk = 0, rst_n = 1;
    wire tdo, tdo_en;
    reg [3:0] a_in = 0;
    wire [3:0] a_out, b_in, b_out;
    reg [2:0] net_flt = 0; reg [1:0] net_i = 0, net_j = 0;
    reg flt_en = 0, flt_val = 0; reg [3:0] flt_addr = 0; reg [2:0] flt_bit = 0;
    board dut (.*);

    real half = 18.5;
    always #5 clk = ~clk;

    integer errors = 0, checks = 0;
    task check(input ok, input [8*36-1:0] what);
        begin
            checks = checks + 1;
            if (!ok) begin
                errors = errors + 1;
                if (errors <= 10) $display("  FAIL %0s at %0t", what, $time);
            end
        end
    endtask

    // ---- Reference state machine, written from the 1149.1 state diagram ----
    // 0 TLR 1 RTI 2 SelDR 3 CapDR 4 ShDR 5 Ex1DR 6 PauDR 7 Ex2DR 8 UpdDR
    // 9 SelIR 10 CapIR 11 ShIR 12 Ex1IR 13 PauIR 14 Ex2IR 15 UpdIR
    integer ref_s = 0;
    reg [31:0] seen = 0;
    function integer nxt(input integer s, input m);
        case (s)
            0: nxt = m ? 0 : 1;    1: nxt = m ? 2 : 1;    2: nxt = m ? 9 : 3;
            3, 4: nxt = m ? 5 : 4; 5: nxt = m ? 8 : 6;    6: nxt = m ? 7 : 6;
            7: nxt = m ? 8 : 4;    8, 15: nxt = m ? 2 : 1; 9: nxt = m ? 0 : 10;
            10, 11: nxt = m ? 12 : 11; 12: nxt = m ? 15 : 13;
            13: nxt = m ? 14 : 13; default: nxt = m ? 15 : 11;
        endcase
    endfunction
    function [3:0] code(input integer s);
        case (s)
            0: code = 4'hF; 1: code = 4'hC; 2: code = 4'h7; 3: code = 4'h6;
            4: code = 4'h2; 5: code = 4'h1; 6: code = 4'h3; 7: code = 4'h0;
            8: code = 4'h5; 9: code = 4'h4; 10: code = 4'hE; 11: code = 4'hA;
            12: code = 4'h9; 13: code = 4'hB; 14: code = 4'h8; default: code = 4'hD;
        endcase
    endfunction

    reg q;                          // TDO sampled just before rising TCK
    task tick(input m, input d);
        begin
            tms = m; tdi = d;
            #(half) q = tdo;
            tck = 1;
            seen[{ref_s[3:0], m}] = 1'b1;
            ref_s = nxt(ref_s, m);
            #(half) check(dut.a.u_tap.state == code(ref_s), "TAP state");
            check(tdo === q, "TDO moved on rising TCK");
            tck = 0;
            #0.1 check(tdo_en == (ref_s == 4 || ref_s == 11), "TDO enable");
        end
    endtask

    // Scans start and end in Run-Test/Idle. pause > 0 visits Pause once midway.
    reg [255:0] rd;
    integer pause = 0;
    task shift_bits(input integer n, input [255:0] d);
        integer k;
        begin
            rd = 0;
            for (k = 0; k < n; k = k + 1) begin
                tick(k == n - 1 || (pause > 0 && k == n / 2 - 1), d[k]);
                rd[k] = q;
                if (pause > 0 && k == n / 2 - 1 && k != n - 1) begin
                    repeat (pause) tick(0, 1);
                    tick(1, 0); tick(0, 0);
                end
            end
            tick(1, 0); tick(0, 0);
        end
    endtask
    task ir(input [3:0] ia, input [3:0] ib);     // chip B is nearest TDO
        begin
            tick(1, 0); tick(1, 0); tick(0, 0); tick(0, 0);
            shift_bits(8, {ia, ib});
            check(rd[7:0] == 8'h11, "IR capture value");
        end
    endtask
    task dr(input integer n, input [255:0] d);
        begin tick(1, 0); tick(0, 0); tick(0, 0); shift_bits(n, d); end
    endtask

    // Length of the selected registers, found by timing a pattern through them.
    task dr_len(output integer len);
        integer k;
        begin
            dr(160, 256'b1 << 80);
            len = -1;
            for (k = 80; k < 160; k = k + 1) if (rd[k] && len < 0) len = k - 80;
        end
    endtask

    task run_bist(output reg [17:0] res);
        integer n;
        begin
            ir(BIST, BYPASS);
            dr(19, 256'd2);                      // B's bypass bit, then start
            dr(19, 256'd0);
            check(rd[3:1] == 3'b001, "BIST busy after start");
            n = 0;
            while (rd[1] && n < 3000) begin dr(19, 256'd0); n = n + 1; end
            res = rd[18:1];
        end
    endtask

    // Pins must hold still while new EXTEST data shifts through the chip.
    reg hold_pins = 0;
    always @(a_out or b_out)
        if (hold_pins) check(ref_s == 8, "pins move only in Update-DR");

    integer i, j, k, p, v, len, want, hit, total;
    reg [17:0] res;
    reg [3:0] pat;
    reg bad;

    // Net k carries code k+1, one bit per pattern, then the complement.
    task test_wiring(output reg failed);
        begin
            failed = 0;
            ir(SAMPLE, SAMPLE);
            for (p = 0; p < 7; p = p + 1) begin
                for (k = 0; k < 4; k = k + 1) pat[k] = (((k + 1) >> (p % 3)) & 1) ^ (p >= 3);
                // capture of the previous pattern comes out as the next goes in
                dr(16, {240'd0, pat, 4'd0, 8'd0});
                if (p == 0) ir(EXTEST, EXTEST);
                else if (rd[3:0] != prev) failed = 1;
                prev = pat;
            end
        end
    endtask
    reg [3:0] prev = 0;

    initial begin
        #10 trst_n = 0; rst_n = 0;
        #30 trst_n = 1; rst_n = 1; #0.1;

        // 1. State machine: random walk against the reference, then reset by TMS
        for (i = 0; i < 20000; i = i + 1) tick($urandom_range(1), 1);
        check(&seen, "all 32 transitions visited");
        for (i = 0; i < 16; i = i + 1) begin
            while (ref_s != i) tick($urandom_range(1), 1);
            repeat (5) tick(1, 1);
            check(ref_s == 0 && dut.a.u_tap.state == 4'hF, "five TMS ones reset");
        end
        $display("TAP state machine : %0d/32 transitions, reset from 16/16 states", $countones(seen));

        // 2. IDCODE is selected by reset, with no instruction loaded
        tick(0, 0);
        dr(64, 0);
        check(rd[63:0] == {32'h14D42001, 32'h14D43001}, "IDCODE after reset");
        ir(BYPASS, BYPASS); ir(IDCODE, IDCODE); pause = 3; dr(64, 0); pause = 0;
        check(rd[63:0] == {32'h14D42001, 32'h14D43001}, "IDCODE with a pause");
        ir(BYPASS, BYPASS); #3 trst_n = 0; ref_s = 0; #5 trst_n = 1; tick(0, 0); dr(64, 0);
        check(rd[63:0] == {32'h14D42001, 32'h14D43001}, "IDCODE after TRST");
        $display("IDCODE            : both chips read");

        // 3. Every opcode selects a register of the right length
        for (i = 0; i < 16; i = i + 1) begin
            ir(i[3:0], BYPASS); dr_len(len);
            want = (i == 0 || i == 1) ? 8 : (i == 2) ? 32 : (i == 8) ? 18 : 1;
            check(len == want + 1, "register length");
        end
        ir(BYPASS, BYPASS); dr(10, 10'h3FF);
        check(rd[9:0] == 10'h3FC, "BYPASS captures 0");
        $display("Instructions      : 16/16 opcodes decoded");

        // The opcode sweep shifted ones into BIST, so let that test finish.
        ir(BIST, BYPASS); dr(19, 0); while (rd[1]) dr(19, 0);

        // 4. SAMPLE watches the pins without disturbing them
        for (i = 0; i < 16; i = i + 1) begin
            a_in = i[3:0]; ir(SAMPLE, SAMPLE); dr(16, {$urandom});
            check(rd[15:0] == {~a_in, a_in, a_in, ~a_in}, "SAMPLE data");
            check(a_out == ~a_in && b_out == a_in, "pins free during SAMPLE");
        end
        // 5. PRELOAD then EXTEST drives the pins; leaving it frees them
        for (i = 0; i < 16; i = i + 1) begin
            ir(SAMPLE, SAMPLE); dr(16, {240'd0, i[3:0], 4'd0, ~i[3:0], 4'd0});
            check(a_out == ~a_in, "PRELOAD must not drive pins");
            ir(EXTEST, EXTEST);
            check(a_out == i[3:0] && b_out == ~i[3:0], "EXTEST drives pins");
            hold_pins = 1; dr(16, {240'd0, ~i[3:0], 4'd5, i[3:0], 4'd10}); hold_pins = 0;
            check(a_out == ~i[3:0] && b_out == i[3:0], "EXTEST update");
            ir(BYPASS, BYPASS);
            check(a_out == ~a_in, "pins released");
        end
        $display("Boundary scan     : SAMPLE, PRELOAD and EXTEST on 16/16 patterns");

        // 6. Board wiring faults between the chips
        test_wiring(bad); check(!bad, "good board passes");
        hit = 0; total = 0;
        for (v = 1; v <= 4; v = v + 1)
            for (i = 0; i < 4; i = i + 1)
                for (j = (v < 3) ? 3 : i + 1; j < 4; j = j + 1) begin
                    net_flt = v; net_i = i; net_j = j;
                    test_wiring(bad); total = total + 1; hit = hit + bad;
                end
        net_flt = 0;
        check(hit == total, "wiring faults detected");
        $display("Wiring faults     : %0d/%0d detected with EXTEST", hit, total);

        // 7. Memory BIST over JTAG, with TCK slower, similar to and faster than clk
        hit = 0; total = 0;
        for (k = 0; k < 3; k = k + 1) begin
            half = (k == 0) ? 18.5 : (k == 1) ? 5.3 : 1.7;
            flt_en = 0; run_bist(res);
            check(res == 18'b10, "good memory passes");
            flt_en = 1;
            for (i = 0; i < 256; i = i + 1) begin
                {flt_val, flt_addr, flt_bit} = i[7:0];
                run_bist(res);
                total = total + 1;
                if (res[2:0] == 3'b110 && res[6:3] == flt_addr && res[14:7] == (8'd1 << flt_bit)) hit = hit + 1;
            end
        end
        check(hit == total, "stuck cells located");
        $display("Memory BIST       : %0d/%0d stuck cells found and located", hit, total);

        // 8. A JTAG reset in the middle of a test does not lose it
        half = 1.7;
        ir(BIST, BYPASS); dr(19, 256'd2);
        repeat (5) tick(1, 1);
        tick(0, 0); ir(BIST, BYPASS); dr(19, 0);
        check(rd[1], "still busy after TAP reset");
        dr(19, 256'd2);                          // a second start is ignored
        while (rd[1]) dr(19, 0);
        check(rd[3:2] == 2'b11, "result kept after TAP reset");
        #20000 dr(19, 0);
        check(rd[3:1] == 3'b110, "no extra test was queued");

        $display("%0d checks, %0d errors", checks, errors);
        if (errors == 0) $display("ALL TESTS PASSED"); else $display("TESTS FAILED");
        $finish;
    end
endmodule
