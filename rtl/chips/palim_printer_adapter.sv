// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// IBM Printer Adapter: the parallel printer port of the PC, built from
// TTL parts. Written from the IBM Printer Adapter manual (6361507; "PA"
// below, printed pages 1-10, logic diagram p.10) and the IBM Personal
// Computer Technical Reference (6025005, August 1981; "TR", p.2-65 to 2-69,
// logic diagram p.D-34). See docs/printer_adapter.md.
//
// Host side: the byte bus of the other palim_ components (one accepted
// request, held response). The board decodes the card's range and passes
// A1 A0 as address; the card does not connect A2 (PA p.10). The five
// instructions of PA p.3-5:
//   write 0  data latch (74LS374), pins 2-9
//   read  0  pins 2-9 (74LS244)
//   read  1  status: pins 11 (inverted), 10, 12, 13, 15 in bits 7-3
//   write 2  control latch (74LS174): bits 3-0 to pins 17, 16, 14, 1
//            through open-collector drivers, bit 4 IRQ enable
//   read  2  pins 17, 16, 14, 1 and the IRQ enable bit
// A write of address 1 or 3 and a read of address 3 select nothing on the
// command decoder (74LS155). Bits that no buffer drives read 1.
//
// Connector side: the levels on the pins of the 25-pin connector. All inputs
// are synchronous to clk; the board synchronizes asynchronous lines.
// reset is the RESET line of the bus: it clears the control latch and
// nothing else (PA p.10).
module palim_printer_adapter(
    input wire clk,reset,
    input wire valid,output wire ready,input wire write,
    input wire [1:0] address,input wire [7:0] wdata,
    output reg rsp_valid,input wire rsp_ready,output reg [7:0] rdata,
    output wire [7:0] data,          // pins 9-2, +Data Bit 7-0, as the latch drives them
    input wire [7:0] data_ext,       // pins 9-2 driven high by an external device (PA p.4)
    output wire strobe_n,            // pin 1, -Strobe
    output wire autofd_n,            // pin 14, -Auto Feed
    output wire init_n,              // pin 16, -Initialize Printer
    output wire slctin_n,            // pin 17, -Select Input
    input wire [3:0] ctrl_ext_low,   // an external driver pulls low pin 17, 16, 14, 1 (bits 3-0)
    input wire ack_n,                // pin 10, -Acknowledge
    input wire busy,                 // pin 11, +Busy
    input wire pe,                   // pin 12, +P.End (out of paper)
    input wire slct,                 // pin 13, +Select
    input wire error_n,              // pin 15, -Error
    output wire irq,                 // IRQ 7 as the card drives it
    output wire irq_enable           // the card drives IRQ 7
);
    // ---- Latches -----------------------------------------------------------
    // The 74LS374 has no clear input and RESET does not reach it (PA p.10):
    // the data latch only has a power-up value.
    reg [7:0] data_latch;
    initial data_latch=8'h00;
    // 74LS174: 1Q-4Q are control bits 0-3, 5Q is +IRQ EN. RESET drives CLR.
    reg [4:0] control;

    // ---- Connector pins ----------------------------------------------------
    assign data=data_latch;
    // 7405 open-collector inverters with 4.7 kohm pull-ups (PA p.4, p.10).
    // Bits 0, 1 and 3 pass through one inverter; bit 2 passes through two, so
    // pin 16 follows the latch. A pin is low when its driver or an external
    // driver pulls it low.
    assign strobe_n=!control[0] && !ctrl_ext_low[0];
    assign autofd_n=!control[1] && !ctrl_ext_low[1];
    assign init_n=control[2] && !ctrl_ext_low[2];
    assign slctin_n=!control[3] && !ctrl_ext_low[3];
    // IRQ 7: a 74LS125 enabled by -IRQ EN with pin 10 as its input (PA p.10).
    assign irq_enable=control[4];
    assign irq=irq_enable && ack_n;

    // ---- Read buffers ------------------------------------------------------
    // Read 0: the 74LS244 reads the pins, the latch ORed with external data.
    wire [7:0] port_data=data_latch | data_ext;
    // Read 1: 74LS240 (inverting) after a NOR for +SLCT and XORs with +5 V
    // for +PE and -ACK, +BUSY direct; -ERROR through a 74LS125. Bits 2-0 are
    // not driven.
    wire [7:0] port_status={!busy,ack_n,pe,slct,error_n,3'b111};
    // Read 2: 74LS240 from pins 1, 14 and 17, and from pin 16 through a 7405;
    // +IRQ EN through a 74LS125. Bits 7-5 are not driven.
    wire [7:0] port_control={3'b111,control[4],!slctin_n,init_n,!autofd_n,!strobe_n};

    // ---- Host bus ----------------------------------------------------------
    wire accept=valid && ready;
    assign ready=!rsp_valid;
    wire wr=accept && write && !reset;
    always @(posedge clk)begin
        if(wr && address==2'd0)data_latch<=wdata;          // WPA
        if(reset)control<=5'd0;
        else if(wr && address==2'd2)control<=wdata[4:0];   // WPC
    end
    always @(posedge clk)begin
        if(reset)begin rsp_valid<=1'b0;rdata<=8'hff;end
        else begin
            if(rsp_valid && rsp_ready)rsp_valid<=1'b0;
            if(accept)begin
                rsp_valid<=1'b1;
                // No buffer drives the card's data lines for a write.
                if(write)rdata<=8'hff;
                else case(address)
                    2'd0:rdata<=port_data;                 // RPA
                    2'd1:rdata<=port_status;               // RPB
                    2'd2:rdata<=port_control;              // RPC
                    default:rdata<=8'hff;
                endcase
            end
        end
    end
    wire unused=&{1'b0,wdata[7:5]};
endmodule
