// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// MIDI interface card on the ISA bus: an MPU-401 in UART mode
// (palim_mpu401_uart; see docs/mpu401_uart.md) with its address decode and
// interrupt line.
//
// Settings, taken while reset is high:
// - enable 0: no card. Nothing is decoded and the interrupt line is not
//   driven.
// - base_300: the two ports at 300h-301h instead of 330h-331h.
// The card decodes A15-A1 of its base: base+0 DATAPORT, base+1
// STATPORT/COMMAND (Roland MPU-401 Technical Reference Manual p.7: A0
// selects the port). Its DSR* output is the interrupt (TRM p.7), on IRQ 2 of
// the slot, IRQ9 of the AT. The card drives the eight data lines on every
// read of its ports.
module palim_isa_mpu401 #(
    parameter integer CLOCK_HZ=80_000_000,
    // 1: the MIDI IN receiver.
    parameter integer MIDI_IN=0
)(
    input wire clk,reset,
    input wire enable,base_300,
    // Address decode of the card for the board: word address, lanes, M/IO.
    input wire probe_mio,
    input wire [23:1] probe_a,
    input wire [1:0] probe_be,
    output wire [1:0] probe_hit,
    // 8-bit I/O cycle from the ISA bus; io_selected: the card decodes io_port.
    input wire io_valid,io_write,
    input wire [15:0] io_port,
    input wire [7:0] io_wdata,
    output wire io_selected,io_ready,
    output reg io_rsp_valid,
    output reg [7:0] io_rdata,
    output wire [7:0] io_driven,
    output wire irq9,
    // MIDI line levels, 1 while idle.
    output wire midi_out,
    input wire midi_in
);
    reg enable_q,base_300_q;
    always @(posedge clk) if(reset) begin enable_q<=enable; base_300_q<=base_300; end
    // A15-A1 of the base: 330h or 300h.
    wire [15:1] base=base_300_q ? 15'h0180 : 15'h0198;
    function automatic decoded(input [15:1] port);
        decoded=enable_q && port==base;
    endfunction
    // Both bytes of the probed word share A15-A1.
    wire probe_word=decoded(probe_a[15:1]);
    assign probe_hit=(!probe_mio && probe_a[23:16]==0) ? {2{probe_word}} & probe_be : 2'b00;
    assign io_selected=decoded(io_port[15:1]);
    assign io_ready=1'b1;
    assign io_driven=8'hff;

    wire strobe=io_valid && io_selected;
    wire [7:0] rdata;
    wire irq;
    palim_mpu401_uart #(.CLOCK_HZ(CLOCK_HZ),.RX(MIDI_IN)) mpu(.clk(clk),.reset(reset),
        .rd(strobe && !io_write),.wr(strobe && io_write),.a0(io_port[0]),.wdata(io_wdata),
        .rdata(rdata),.irq(irq),.midi_out(midi_out),.midi_in(midi_in));
    always @(posedge clk) begin
        io_rsp_valid<=!reset && strobe;
        if(strobe) io_rdata<=rdata;
    end
    assign irq9=enable_q && irq;
endmodule
