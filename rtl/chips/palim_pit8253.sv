// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// Intel 8253 programmable interval timer: three palim_pit_channel counters
// with a 1.193 MHz count clock made from the 48 MHz system clock. One byte
// request is accepted at a time and its response is held. Not an 8254.
module palim_pit8253(
    input wire clk,reset,input wire valid,output wire ready,input wire write,
    input wire [1:0] address,input wire [7:0] wdata,
    output reg rsp_valid,input wire rsp_ready,output reg [7:0] rdata,output reg error,
    input wire gate2,output wire [2:0] out,output reg tick,
    output reg [31:0] operations
);
    reg [23:0] phase;reg pit_clock;
    wire [24:0] sum={1'b0,phase}+25'd715909;
    wire edge_enable=sum>=25'd14400000;
    wire rise=edge_enable && !pit_clock,fall=edge_enable && pit_clock;
    wire accept=valid && ready;
    assign ready=!rsp_valid;
    wire [7:0] rd[0:2];wire [2:0] bad;
    // The channels expose their live count for tests; this top does not read it.
    /* verilator lint_off UNUSEDSIGNAL */
    wire [15:0] counts[0:2];
    /* verilator lint_on UNUSEDSIGNAL */
    genvar c;
    generate for(c=0;c<3;c=c+1)begin: counters
        palim_pit_channel counter(.clk(clk),.reset(reset),.rise(rise),.fall(fall),.gate(c==2 ? gate2:1'b1),
            .control(accept && write && address==3 && wdata[7:6]==c),
            .write_count(accept && write && address==c),.read_count(accept && !write && address==c),
            .data(wdata),.rdata(rd[c]),.out(out[c]),.count(counts[c]),.bad_count(bad[c]));
    end endgenerate
    always @(posedge clk)begin
        if(reset)begin phase<=0;pit_clock<=0;tick<=0;rsp_valid<=0;rdata<=0;error<=0;operations<=0;end
        else begin
            tick<=fall;
            phase<=24'(edge_enable ? sum-25'd14400000:sum);
            if(edge_enable)pit_clock<=!pit_clock;
            if(rsp_valid && rsp_ready)rsp_valid<=0;
            if(accept)begin
                rsp_valid<=1;operations<=operations+1'b1;
                rdata<=address==3 ? 8'hff:rd[address];
                error<=(!write && address==3) || (write && address==3 && wdata[7:6]==3) || (write && address!=3 && bad[address]);
            end
        end
    end
endmodule
