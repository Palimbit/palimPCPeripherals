// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// MPU-401 MIDI interface, UART mode subset. See docs/mpu401_uart.md.
//
// Sources: the Roland MPU-401 Technical Reference Manual, version 1.5 of
// 29 May 1985 ("TRM p.", printed page), and the MIDI 1.0 Electrical
// Specification Update CA-033 of 2014 ("CA-033 p.").
//
// Host side (TRM p.7): A0 low is DATAPORT (read and write), A0 high is
// STATPORT on a read and COMPORT on a write. STATPORT bit 7 is DSR*, low
// while a byte waits in DATAPORT for the host; bit 6 is DRR*, low while the
// interface can take a byte or a command (TRM p.7, p.57). DSR* is the
// interrupt output (TRM p.7): irq is DSR* asserted. Bits 5-0 of STATPORT
// are not defined by the manual and read as 1.
//
// Commands (COMPORT):
// - $3F, UART mode: acknowledged with $FE in DATAPORT (TRM p.13); from then
//   on DATAPORT writes go to MIDI OUT and MIDI IN bytes come to DATAPORT,
//   and every command but $FF is ignored (TRM p.22).
// - $FF, RESET: clears the buffers and returns to the power-up state (TRM
//   p.37). It is acknowledged with $FE, except when it leaves UART mode
//   (TRM p.13, p.22).
// - Any other command outside UART mode is acknowledged with $FE and has
//   no other effect: the intelligent mode is not part of this subset.
//
// MIDI (CA-033 p.2): 31.25 kbaud, a start bit (0), eight data bits LSB
// first and a stop bit (1); the line idles at 1. The transmitter holds one
// byte while it sends the previous one. The receiver (RX=1) samples each
// bit in its middle and hands a byte with a valid stop bit to DATAPORT if
// DATAPORT is empty; otherwise the byte is lost (the subset has no MIDI IN
// buffer).
module palim_mpu401_uart #(
    parameter integer CLOCK_HZ=80_000_000,
    parameter integer MIDI_BAUD=31_250,
    // 1: MIDI IN receiver; 0: midi_in is not used.
    parameter integer RX=1
)(
    input wire clk,reset,
    // Host bus: one-clock read and write strobes with the select applied.
    // rdata is valid in the clock of rd; a read of DATAPORT empties it at
    // the end of that clock.
    input wire rd,wr,a0,
    input wire [7:0] wdata,
    output wire [7:0] rdata,
    output wire irq,
    // MIDI lines, 1 while idle (no current).
    output reg midi_out,
    input wire midi_in
);
    localparam integer BIT=(CLOCK_HZ+MIDI_BAUD/2)/MIDI_BAUD;
    localparam integer TW=$clog2(BIT);
    localparam [TW-1:0] BIT_LAST=TW'(BIT-1);
    localparam [TW-1:0] HALF_LAST=TW'(BIT/2-1);

    reg uart_mode;
    // DATAPORT towards the host.
    reg host_full;
    reg [7:0] host_byte;
    // Transmitter: holding byte and shift register.
    reg tx_full;
    reg [7:0] tx_hold;
    reg [8:0] tx_shift;
    reg [3:0] tx_bits;
    reg [TW-1:0] tx_time;
    // Receiver: a byte with its stop bit, offered to DATAPORT.
    wire rx_valid;
    wire [7:0] rx_byte;

    assign rdata=a0 ? {!host_full,tx_full,6'b111111} : host_byte;
    assign irq=host_full;

    always @(posedge clk) begin
        if(reset) begin
            uart_mode<=0;
            host_full<=0;
            host_byte<=8'h00;
            tx_full<=0;
            tx_bits<=0;
            tx_time<=0;
            midi_out<=1'b1;
        end else begin
            // Transmitter: 10 bit times per byte; the next start bit
            // follows the stop bit.
            if(tx_bits==0 || (tx_bits==4'd1 && tx_time==0)) begin
                tx_bits<=0;
                if(tx_full) begin
                    midi_out<=1'b0;
                    tx_shift<={1'b1,tx_hold};
                    tx_full<=0;
                    tx_bits<=4'd10;
                    tx_time<=BIT_LAST;
                end
            end else if(tx_time==0) begin
                tx_bits<=tx_bits-4'd1;
                tx_time<=BIT_LAST;
                midi_out<=tx_shift[0];
                tx_shift<={1'b1,tx_shift[8:1]};
            end else tx_time<=tx_time-1'b1;

            if(rd && !a0) host_full<=0;
            if(rx_valid && uart_mode && !host_full) begin
                host_byte<=rx_byte;
                host_full<=1;
            end
            if(wr && !a0 && uart_mode && !tx_full) begin
                tx_hold<=wdata;
                tx_full<=1;
            end
            if(wr && a0) begin
                if(wdata==8'hff) begin
                    // RESET: buffers cleared; no ACK when leaving UART mode.
                    uart_mode<=0;
                    tx_full<=0;
                    host_full<=!uart_mode;
                    host_byte<=8'hfe;
                end else if(!uart_mode) begin
                    uart_mode<=wdata==8'h3f;
                    host_full<=1;
                    host_byte<=8'hfe;
                end
            end
        end
    end

    generate if(RX!=0) begin: receiver
        reg [1:0] rx_sync;
        reg [3:0] rx_bits;
        reg [TW-1:0] rx_time;
        reg [7:0] rx_shift;
        reg rx_done;
        always @(posedge clk) begin
            rx_sync<={rx_sync[0],midi_in};
            rx_done<=0;
            if(reset) begin rx_bits<=0;rx_sync<=2'b11; end
            else if(rx_bits==0) begin
                // The line low while idle: a start bit, whose middle is half a bit later.
                if(!rx_sync[1]) begin
                    rx_bits<=4'd10;
                    rx_time<=HALF_LAST;
                end
            end else if(rx_time==0) begin
                rx_time<=BIT_LAST;
                rx_bits<=rx_bits-4'd1;
                if(rx_bits==4'd10) begin
                    if(rx_sync[1]) rx_bits<=0;
                end else if(rx_bits!=4'd1) rx_shift<={rx_sync[1],rx_shift[7:1]};
                else rx_done<=rx_sync[1];
            end else rx_time<=rx_time-1'b1;
        end
        assign rx_valid=rx_done;
        assign rx_byte=rx_shift;
    end else begin: no_receiver
        /* verilator lint_off UNUSEDSIGNAL */
        wire unused_midi_in=midi_in;
        /* verilator lint_on UNUSEDSIGNAL */
        assign rx_valid=1'b0;
        assign rx_byte=8'h00;
    end endgenerate
endmodule
