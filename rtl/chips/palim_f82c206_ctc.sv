// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// OPTi F82C206 counter/timer subsystem (CTC, ports 040h-043h, 206 p.33-38):
// three counters on the common TMRCLK, GATE0 and GATE1 tied high inside the
// chip, GATE2 from its pin, OUT0 to IR0 of INTC1, OUT1 and OUT2 to pins.
// wr and rd_end are one clk wide at the end of a CPU write or read of
// address a; rdata is the byte a read of address a returns.
module palim_f82c206_ctc(
    input wire clk,reset,tick,gate2,
    input wire wr,rd_end,input wire [1:0] a,input wire [7:0] wdata,
    output wire [7:0] rdata,
    output wire out0,out1,out2
);
    wire ctl=wr && a==2'b11;
    // Control word (SC != 11, RW != 00), counter latch (RW = 00) or read-back
    // (SC = 11): 206 p.35-36 tables 4-28 to 4-30.
    wire readback=ctl && wdata[7:6]==2'b11;
    wire [2:0] cw_sel,lc_sel,ls_sel;
    genvar i;
    generate for(i=0;i<3;i=i+1) begin : sel
        assign cw_sel[i]=ctl && wdata[7:6]==i && wdata[5:4]!=2'b00;
        assign lc_sel[i]=(ctl && wdata[7:6]==i && wdata[5:4]==2'b00) || (readback && !wdata[5] && wdata[i+1]);
        assign ls_sel[i]=readback && !wdata[4] && wdata[i+1];
    end endgenerate
    wire [7:0] r0,r1,r2;
    palim_f82c206_counter c0(.clk(clk),.reset(reset),.tick(tick),.gate(1'b1),
        .cw_wr(cw_sel[0]),.cw(wdata[5:0]),.latch_count(lc_sel[0]),.latch_status(ls_sel[0]),
        .data_wr(wr && a==2'b00),.wdata(wdata),.data_rd(rd_end && a==2'b00),.rdata(r0),.out(out0));
    palim_f82c206_counter c1(.clk(clk),.reset(reset),.tick(tick),.gate(1'b1),
        .cw_wr(cw_sel[1]),.cw(wdata[5:0]),.latch_count(lc_sel[1]),.latch_status(ls_sel[1]),
        .data_wr(wr && a==2'b01),.wdata(wdata),.data_rd(rd_end && a==2'b01),.rdata(r1),.out(out1));
    palim_f82c206_counter c2(.clk(clk),.reset(reset),.tick(tick),.gate(gate2),
        .cw_wr(cw_sel[2]),.cw(wdata[5:0]),.latch_count(lc_sel[2]),.latch_status(ls_sel[2]),
        .data_wr(wr && a==2'b10),.wdata(wdata),.data_rd(rd_end && a==2'b10),.rdata(r2),.out(out2));
    // The control register is write only (206 p.35); its read returns FFh.
    assign rdata=a==2'b00 ? r0:a==2'b01 ? r1:a==2'b10 ? r2:8'hFF;
endmodule
