// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// Test fixture for palim_ns16450: the UART with RCLK tied to BAUDOUT as on a
// PC serial card, XIN from palim_ns16450_xin at CLOCK_HZ or, for exact cycle
// counts, from the test (xin_external).
module ns16450_lab #(parameter int CLOCK_HZ=80_000_000)(
    input wire clk,reset,
    input wire xin_external,xin_ext_tick,
    input wire valid,output wire ready,input wire write,
    input wire [2:0] address,input wire [7:0] wdata,
    output wire rsp_valid,input wire rsp_ready,output wire [7:0] rdata,
    input wire sin,output wire sout,
    input wire cts_n,dsr_n,dcd_n,ri_n,
    output wire rts_n,dtr_n,out1_n,out2_n,
    output wire intr,output wire baudout,output wire xin_tick,
    output wire [7:0] lsr_probe,iir_probe,
    output wire [31:0] clock_hz
);
    wire generated;
    palim_ns16450_xin #(.CLOCK_HZ(CLOCK_HZ)) xin(.clk(clk),.reset(reset),.xin_tick(generated));
    assign xin_tick=xin_external ? xin_ext_tick : generated;
    assign clock_hz=CLOCK_HZ;
    palim_ns16450 uart(.clk(clk),.reset(reset),.valid(valid),.ready(ready),.write(write),.address(address),
        .wdata(wdata),.rsp_valid(rsp_valid),.rsp_ready(rsp_ready),.rdata(rdata),
        .xin_tick(xin_tick),.baudout(baudout),.rclk_tick(baudout),
        .sin(sin),.sout(sout),.cts_n(cts_n),.dsr_n(dsr_n),.dcd_n(dcd_n),.ri_n(ri_n),
        .rts_n(rts_n),.dtr_n(dtr_n),.out1_n(out1_n),.out2_n(out2_n),.intr(intr),
        .lsr_probe(lsr_probe),.iir_probe(iir_probe));
endmodule
