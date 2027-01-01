`timescale 1ns/1ps
`default_nettype none

// AXI4-Lite RAM for the SoC: code, stack and data of the software baseline.
// Byte writes are supported (wstrb), because compiled C uses sb / sh.
// Same structure as notes/examples/axil_regs4.sv, with a memory array
// instead of four registers.
module axil_ram #(
    parameter int    ADDR_W    = 17,         // 2^17 bytes = 128 KB
    parameter string INIT_FILE = ""          // hex file, one 32-bit word per line
) (
    input  logic              clk,
    input  logic              rst,

    input  logic              s_axil_awvalid,
    output logic              s_axil_awready,
    input  logic [ADDR_W-1:0] s_axil_awaddr,

    input  logic              s_axil_wvalid,
    output logic              s_axil_wready,
    input  logic [31:0]       s_axil_wdata,
    input  logic [3:0]        s_axil_wstrb,

    output logic              s_axil_bvalid,
    input  logic              s_axil_bready,
    output logic [1:0]        s_axil_bresp,

    input  logic              s_axil_arvalid,
    output logic              s_axil_arready,
    input  logic [ADDR_W-1:0] s_axil_araddr,

    output logic              s_axil_rvalid,
    input  logic              s_axil_rready,
    output logic [31:0]       s_axil_rdata,
    output logic [1:0]        s_axil_rresp
);

    localparam int WORDS = 1 << (ADDR_W - 2);      // 32-bit words

    logic [31:0] mem [WORDS];

    initial begin
        if (INIT_FILE != "")
            $readmemh(INIT_FILE, mem);
    end

    typedef enum logic [1:0] {S_IDLE, S_WRESP, S_RRESP} state_t;
    state_t state;

    logic wr_fire, rd_fire;

    // Address bits [1:0] are the byte offset; wstrb already says which bytes to write
    logic unused_ok;
    assign unused_ok = &{1'b0, s_axil_awaddr[1:0], s_axil_araddr[1:0]};

    // Handshakes: accept AW and W together; writes win over reads
    assign s_axil_awready = (state == S_IDLE) && s_axil_awvalid && s_axil_wvalid;
    assign s_axil_wready  = s_axil_awready;
    assign wr_fire = s_axil_awready;                   // both transfer on this edge

    assign s_axil_arready = (state == S_IDLE) && s_axil_arvalid && !wr_fire;   // writes win
    assign rd_fire = s_axil_arready;

    always_ff @(posedge clk) begin
        if (rst) begin
            state        <= S_IDLE;            // mem is not reset: it holds the program
            s_axil_rdata <= '0;
        end else begin
            case (state)
                S_IDLE: begin
                    if (wr_fire) begin
                        for (int i = 0; i < 4; i++)         // one byte lane per wstrb bit (sb / sh)
                            if (s_axil_wstrb[i])
                                mem[s_axil_awaddr[ADDR_W-1:2]][8*i +: 8] <= s_axil_wdata[8*i +: 8];
                        state <= S_WRESP;
                    end else if (rd_fire) begin
                        s_axil_rdata <= mem[s_axil_araddr[ADDR_W-1:2]]; // whole word
                        state <= S_RRESP;
                    end
                end
                S_WRESP:   if (s_axil_bready) state <= S_IDLE;   // B handshake done
                S_RRESP:   if (s_axil_rready) state <= S_IDLE;   // R handshake done
                default: state <= S_IDLE;
            endcase
        end
    end

    // Response channels (derived from the state)
    assign s_axil_bvalid = (state == S_WRESP);
    assign s_axil_rvalid = (state == S_RRESP);
    assign s_axil_bresp  = 2'b00;            // OKAY
    assign s_axil_rresp  = 2'b00;
endmodule

`default_nettype wire
