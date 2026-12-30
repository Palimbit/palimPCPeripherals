// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// Intel 8254 programmable interval timer: three palim_pit8254_counter, the
// control word register with the counter latch and read-back commands, and
// the byte bus of palim_pit8253 (one accepted request, held response). Written
// from the 8254 data sheet (231164-005, September 1993). This is the 8254;
// palim_pit8253 is the 8253 and is a separate component.
//
// clk_tick[n] is CLK n: one service clock wide per CLK pulse. The board makes
// it; on an IBM PC AT all three are 1.19318 MHz (see docs/pit8254.md).
// gate[n] and out[n] are GATE n and OUT n. address is A1 A0.
module palim_pit8254 #(
    // 1: palim_pit8254_compact, the counters in block RAM served in turn. OUT
    // changes and responses come some clocks later (see there), the probes
    // are 0 and error does not report counts outside Figure 22.
    parameter integer COMPACT=0
)(
    input wire clk,reset,input wire valid,output wire ready,input wire write,
    input wire [1:0] address,input wire [7:0] wdata,
    output reg rsp_valid,input wire rsp_ready,output reg [7:0] rdata,output reg error,
    input wire [2:0] clk_tick,input wire [2:0] gate,output wire [2:0] out,
    output reg [31:0] operations,
    output wire [47:0] count_probe,   // the three counting elements, counter 0 in bits 15-0
    output wire [23:0] status_probe   // the three status bytes as a read-back would latch them now
);
    generate if(COMPACT!=0)begin:compact
        wire [7:0] data;wire failed,answer;
        palim_pit8254_compact chip(.clk(clk),.reset(reset),.valid(valid),.ready(ready),.write(write),.address(address),.wdata(wdata),
            .rsp_valid(answer),.rsp_ready(rsp_ready),.rdata(data),.error(failed),.clk_tick(clk_tick),.gate(gate),.out(out));
        always @*begin rsp_valid=answer;rdata=data;error=failed;end
        always @(posedge clk)if(reset)operations<=0;else if(valid && ready)operations<=operations+1'b1;
        assign count_probe=48'd0;assign status_probe=24'd0;
    end else begin:direct
    wire accept=valid && ready;
    assign ready=!rsp_valid;
    wire control_write=accept && write && address==2'd3;
    // Figure 7 (p.6): SC1 SC0 = 11 is the read-back command (Figure 10, p.8);
    // RW = 00 with a counter selected is the counter latch command (Figure 9, p.7).
    wire readback=control_write && wdata[7:6]==2'd3;
    wire [7:0] rd[0:2];wire [2:0] bad;
    wire [7:0] selected_rdata=address==2'd0 ? rd[0] : address==2'd1 ? rd[1] : address==2'd2 ? rd[2]:8'hff;
    wire selected_bad=address==2'd0 ? bad[0] : address==2'd1 ? bad[1] : address==2'd2 && bad[2];
    genvar c;
    for(c=0;c<3;c=c+1)begin: counters
        wire selected=control_write && wdata[7:6]==c;
        palim_pit8254_counter counter(.clk(clk),.reset(reset),.tick(clk_tick[c]),.gate(gate[c]),
            .control(selected && wdata[5:4]!=2'd0),
            .latch_count((selected && wdata[5:4]==2'd0) || (readback && !wdata[5] && wdata[c+1])),
            .latch_status(readback && !wdata[4] && wdata[c+1]),
            .write_count(accept && write && address==c),.read_count(accept && !write && address==c),
            .data(wdata),.rdata(rd[c]),.out(out[c]),.ce(count_probe[16*c +:16]),
            .status(status_probe[8*c +:8]),.bad_count(bad[c]));
    end
    always @(posedge clk)begin
        if(reset)begin rsp_valid<=0;rdata<=0;error<=0;operations<=0;end
        else begin
            if(rsp_valid && rsp_ready)rsp_valid<=0;
            if(accept)begin
                rsp_valid<=1;operations<=operations+1'b1;
                // A1 A0 = 11 with RD is a no-operation, the bus floats (Figure 14, p.9).
                rdata<=selected_rdata;
                // error: that read; a read-back command with D0 set ("must be 0",
                // Figure 10); a count outside Figure 22 or with a digit above 9 in BCD.
                // The access is still carried out as the chip would.
                error<=(!write && address==2'd3) || (readback && wdata[0]) || (write && selected_bad);
            end
        end
    end
    end endgenerate
endmodule
