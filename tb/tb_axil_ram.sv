`timescale 1ns/1ps
`default_nettype none

// axil_ram: init file, word / half-word / byte writes, back-pressure.
//   make sim-axil_ram
module tb_axil_ram;

    localparam int ADDR_W  = 12;               // small RAM (4 KB) is enough here
    localparam int TIMEOUT = 50;

    logic              clk = 0, rst = 1;
    logic              s_axil_awvalid = 0, s_axil_awready;  logic [ADDR_W-1:0] s_axil_awaddr = 0;
    logic              s_axil_wvalid  = 0, s_axil_wready;   logic [31:0]       s_axil_wdata  = 0;
    logic [3:0]        s_axil_wstrb   = 4'hF;
    logic              s_axil_bvalid,  s_axil_bready  = 0;  logic [1:0]        s_axil_bresp;
    logic              s_axil_arvalid = 0, s_axil_arready;  logic [ADDR_W-1:0] s_axil_araddr = 0;
    logic              s_axil_rvalid,  s_axil_rready  = 0;  logic [31:0]       s_axil_rdata;
    logic [1:0]        s_axil_rresp;

    int errors = 0;

    always #5 clk = ~clk;

    axil_ram #(
        .ADDR_W    (ADDR_W),
        .INIT_FILE ("tb/data/ram_init.hex")
    ) dut (.*);

    task automatic fail(input string msg);
        $display("ERROR: %s", msg);
        $display("TEST FAILED");
        $finish;
    endtask

    task automatic write(input logic [ADDR_W-1:0] addr, input logic [31:0] data,
                         input logic [3:0] strb, input int delay = 0);
        int t;
        s_axil_awaddr <= addr;  s_axil_awvalid <= 1;
        s_axil_wdata  <= data;  s_axil_wvalid  <= 1;  s_axil_wstrb <= strb;
        t = 0;
        @(posedge clk);
        while (s_axil_awready !== 1'b1 || s_axil_wready !== 1'b1) begin
            if (++t > TIMEOUT) fail($sformatf("write %h: awready/wready never came", addr));
            @(posedge clk);
        end
        s_axil_awvalid <= 0;  s_axil_wvalid <= 0;
        t = 0;
        @(posedge clk);
        while (s_axil_bvalid !== 1'b1) begin
            if (++t > TIMEOUT) fail($sformatf("write %h: bvalid never came", addr));
            @(posedge clk);
        end
        if (s_axil_bresp !== 2'b00) begin $display("ERROR: bresp %b", s_axil_bresp); errors++; end
        repeat (delay) begin
            @(posedge clk);
            if (s_axil_bvalid !== 1'b1) fail("bvalid dropped before bready");
        end
        s_axil_bready <= 1;
        @(posedge clk);
        s_axil_bready <= 0;
    endtask

    task automatic check(input logic [ADDR_W-1:0] addr, input logic [31:0] exp,
                         input int delay = 0);
        int t;
        logic [31:0] got;
        s_axil_araddr <= addr;  s_axil_arvalid <= 1;
        t = 0;
        @(posedge clk);
        while (s_axil_arready !== 1'b1) begin
            if (++t > TIMEOUT) fail($sformatf("read %h: arready never came", addr));
            @(posedge clk);
        end
        s_axil_arvalid <= 0;
        t = 0;
        @(posedge clk);
        while (s_axil_rvalid !== 1'b1) begin
            if (++t > TIMEOUT) fail($sformatf("read %h: rvalid never came", addr));
            @(posedge clk);
        end
        got = s_axil_rdata;
        if (s_axil_rresp !== 2'b00) begin $display("ERROR: rresp %b", s_axil_rresp); errors++; end
        repeat (delay) begin
            @(posedge clk);
            if (s_axil_rvalid !== 1'b1 || s_axil_rdata !== got) fail("rvalid/rdata changed before rready");
        end
        s_axil_rready <= 1;
        @(posedge clk);
        s_axil_rready <= 0;
        if (got !== exp) begin
            $display("ERROR: read %h: got %h, expected %h", addr, got, exp);
            errors++;
        end
    endtask

    task automatic step(input string name);
        if (errors != 0) begin
            $display("TEST FAILED: %0d errors before step '%s'", errors, name);
            $finish;
        end
        $display("--- %s", name);
    endtask

    initial begin
        $dumpfile("build/tb_axil_ram.vcd");
        $dumpvars(0, tb_axil_ram);

        repeat (3) @(posedge clk);
        rst <= 0;
        @(posedge clk);

        step("1. contents from INIT_FILE");
        check(12'h000, 32'h0000_0013);
        check(12'h004, 32'hDEAD_BEEF);
        check(12'h008, 32'h0123_4567);
        check(12'h00C, 32'hCAFE_F00D);

        step("2. full-word write / read back");
        write(12'h010, 32'h1122_3344, 4'hF);
        write(12'hFFC, 32'h5566_7788, 4'hF);                 // last word
        check(12'h010, 32'h1122_3344);
        check(12'hFFC, 32'h5566_7788);
        check(12'h004, 32'hDEAD_BEEF);                       // neighbours untouched

        // PicoRV32 copies the byte (or half-word) to every lane; wstrb picks the lane.
        step("3. byte writes (sb): only the strobed byte changes");
        write(12'h004, 32'hAAAA_AAAA, 4'b0001);
        check(12'h004, 32'hDEAD_BEAA);
        write(12'h004, 32'h1111_1111, 4'b0010);
        check(12'h004, 32'hDEAD_11AA);
        write(12'h004, 32'h2222_2222, 4'b0100);
        check(12'h004, 32'hDE22_11AA);
        write(12'h004, 32'h3333_3333, 4'b1000);
        check(12'h004, 32'h3322_11AA);

        step("4. half-word writes (sh)");
        write(12'h008, 32'hBEEF_BEEF, 4'b0011);
        check(12'h008, 32'h0123_BEEF);
        write(12'h008, 32'hF00D_F00D, 4'b1100);
        check(12'h008, 32'hF00D_BEEF);

        step("5. wstrb = 0000 writes nothing");
        write(12'h00C, 32'h0000_0000, 4'b0000);
        check(12'h00C, 32'hCAFE_F00D);

        step("6. back-pressure on B and R");
        write(12'h020, 32'h9876_5432, 4'hF, 3);
        check(12'h020, 32'h9876_5432, 3);

        step("done");
        if (errors == 0) $display("TEST PASSED");
        else             $display("TEST FAILED: %0d errors", errors);
        $finish;
    end

endmodule

`default_nettype wire
