// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// National Semiconductor NS16450 / INS8250A universal asynchronous
// receiver/transmitter, written from the NS16450, INS8250A, NS16C450,
// INS82C50A data sheet (National Semiconductor Data Communications / LAN /
// UARTs Handbook, 1990, printed pages 4-19 to 4-35; "p." below).
//
// Host side: the byte bus of the other palim_ components (one accepted request,
// held response). address is A2 A1 A0; the access is a read or a write of the
// register of the Register Addresses table (p.4-26) and Table II (p.4-29).
// reset is MR (p.4-27, Table I p.4-28).
//
// Clocks: xin_tick is one service-clock pulse per XIN cycle (1.8432 MHz on a
// PC serial port; palim_ns16450_xin derives it from the service clock).
// baudout is one service-clock pulse per BAUDOUT cycle, XIN / divisor, the 16x
// clock of the transmitter (p.4-26). rclk_tick is RCLK, the 16x clock of the
// receiver (p.4-27); a PC card ties BAUDOUT to RCLK.
//
// Serial and modem pins keep the chip's polarity: sin and sout are the line
// levels (1 = marking); cts_n, dsr_n, dcd_n, ri_n, rts_n, dtr_n, out1_n and
// out2_n are active low. intr is INTR, active high. All inputs are synchronous
// to clk; the board synchronizes asynchronous lines. INTR gating by OUT 2, as
// on PC serial cards, is board logic.
module palim_ns16450(
    input wire clk,reset,
    input wire valid,output wire ready,input wire write,
    input wire [2:0] address,input wire [7:0] wdata,
    output reg rsp_valid,input wire rsp_ready,output reg [7:0] rdata,
    input wire xin_tick,output reg baudout,input wire rclk_tick,
    input wire sin,output wire sout,
    input wire cts_n,dsr_n,dcd_n,ri_n,
    output wire rts_n,dtr_n,out1_n,out2_n,
    output wire intr,
    output wire [7:0] lsr_probe,iir_probe   // observers: LSR and IIR as a read would return them now
);
    // ---- Registers -------------------------------------------------------
    // MR clears every register except the Receiver Buffer, the Transmitter
    // Holding Register and the Divisor Latches (p.4-27), so these four only
    // have a power-up value.
    reg [7:0] rbr,thr,dll,dlm;
    initial begin rbr=0;thr=0;dll=0;dlm=0;end
    reg [3:0] ier;       // bits 7-4 always 0 (p.4-32)
    reg [7:0] lcr;
    reg [4:0] mcr;       // bits 7-5 permanently 0 (p.4-32)
    reg [7:0] scr;
    reg dr,oe,pe,fe,bi,thre,temt;   // LSR bits 0-6; bit 7 permanently 0 (p.4-31)
    reg [3:0] delta;     // MSR bits 3-0: DDCD, TERI, DDSR, DCTS
    reg [3:0] lines_q;   // MSR bits 7-4 as last seen
    reg thre_int,thre_cond_q;

    wire dlab=lcr[7];
    wire loop=mcr[4];
    wire [1:0] wls=lcr[1:0];        // 00 = 5 bits ... 11 = 8 bits (p.4-29)
    wire stb=lcr[2],pen=lcr[3],eps=lcr[4],stick=lcr[5],brk=lcr[6];
    wire [2:0] last_bit={1'b1,wls}; // index of the last data bit: 4..7
    wire [7:0] data_mask=8'hff>>(3'd3-{1'b0,wls});

    // ---- Host bus ----------------------------------------------------------
    wire accept=valid && ready;
    assign ready=!rsp_valid;
    wire rd=accept && !write,wr=accept && write;
    wire wr_thr=wr && address==3'd0 && !dlab;
    wire wr_dll=wr && address==3'd0 && dlab;
    wire wr_dlm=wr && address==3'd1 && dlab;
    wire rd_rbr=rd && address==3'd0 && !dlab;
    wire rd_iir=rd && address==3'd2;
    wire rd_lsr=rd && address==3'd5;
    wire rd_msr=rd && address==3'd6;

    // ---- MODEM status (p.4-32, p.4-33) ------------------------------------
    // MSR bits 7-4 are the complements of DCD, RI, DSR, CTS; in loop mode
    // they are OUT 2, OUT 1, DTR, RTS of the MCR.
    wire [3:0] lines=loop ? {mcr[3],mcr[2],mcr[0],mcr[1]} : {!dcd_n,!ri_n,!dsr_n,!cts_n};
    // DCTS, DDSR and DDCD on any change; TERI when RI goes from low to high,
    // that is when MSR bit 6 goes from 1 to 0.
    wire [3:0] change={lines[3]^lines_q[3],lines_q[2] && !lines[2],lines[1]^lines_q[1],lines[0]^lines_q[0]};

    // ---- Interrupts (Table V p.4-31, 8.5 and 8.6 p.4-32) ---------------------
    wire rls_int=ier[2] && (oe || pe || fe || bi);
    wire rda_int=ier[0] && dr;
    wire thr_int=ier[1] && thre_int;
    wire ms_int=ier[3] && delta!=4'd0;
    wire [7:0] iir=rls_int ? 8'h06 : rda_int ? 8'h04 : thr_int ? 8'h02 : ms_int ? 8'h00 : 8'h01;
    assign intr=rls_int || rda_int || thr_int || ms_int;
    assign iir_probe=iir;
    // "this bit causes the UART to issue an interrupt to the CPU when the
    // Transmit Holding Register Empty Interrupt enable is set high" (p.4-31):
    // the THRE interrupt is raised when THRE and its enable become both 1.
    wire thre_cond=thre && ier[1];

    // ---- Modem outputs (p.4-27, p.4-32) -------------------------------------
    // Loop mode holds DTR, RTS, OUT 1 and OUT 2 inactive (high).
    assign dtr_n=loop || !mcr[0];
    assign rts_n=loop || !mcr[1];
    assign out1_n=loop || !mcr[2];
    assign out2_n=loop || !mcr[3];

    // ---- Baud generator (8.3 p.4-31) ---------------------------------------
    // A 16-bit counter of XIN cycles; BAUDOUT = XIN / divisor. Loading either
    // latch loads the counter at once. A divisor of 0 ("not recommended")
    // counts 65536 XIN cycles.
    reg [15:0] bcount;
    always @(posedge clk)begin
        baudout<=0;
        if(reset)bcount<={dlm,dll};
        else if(wr_dll)bcount<={dlm,wdata};
        else if(wr_dlm)bcount<={wdata,dll};
        else if(xin_tick)begin
            if(bcount==16'd1)begin bcount<={dlm,dll};baudout<=1;end
            else bcount<=bcount-16'd1;
        end
    end

    // ---- Transmitter ---------------------------------------------------------
    // Timing in BAUDOUT cycles (Transmitter Timing, p.4-25; p.4-23): with the
    // transmitter idle, THRE returns 16 cycles after the write of THR (tSI) when
    // the character moves to the shift register, and the start bit begins 8
    // cycles later, 24 after the write (tIRS). With a character waiting in THR
    // at the end of the stop bits, the next start bit follows at once and THRE
    // returns 8 cycles into it (tSTI). Each bit is 16 cycles; 1.5 stop bits are
    // 24 (p.4-29, p.4-30).
    localparam [2:0] TX_IDLE=3'd0,TX_WAIT=3'd1,TX_PRE=3'd2,TX_START=3'd3,TX_DATA=3'd4,TX_PARITY=3'd5,TX_STOP=3'd6;
    reg [2:0] tx_state;
    reg [4:0] tx_count;      // BAUDOUT cycles within the current step
    reg [2:0] tx_bit;
    reg [7:0] tsr;
    reg tx_line;             // serial data out of the shift register
    reg tx_load;             // move THR to the shift register 8 cycles into this start bit
    wire [7:0] tx_data=tsr & data_mask;
    // PEN=1: EPS selects an even (1) or odd (0) number of 1s in data and parity;
    // stick parity sends and checks the parity bit as the complement of EPS
    // (p.4-30).
    wire tx_parity=stick ? !eps : (eps ? ^tx_data : !(^tx_data));
    wire [4:0] stop_cycles=!stb ? 5'd15 : (wls==2'd0 ? 5'd23 : 5'd31); // last cycle index
    always @(posedge clk)begin
        if(reset)begin
            tx_state<=TX_IDLE;tx_count<=0;tx_bit<=0;tsr<=0;tx_line<=1;tx_load<=0;thre<=1;temt<=1;
        end else begin
            if(baudout)begin
                tx_count<=tx_count+5'd1;
                case(tx_state)
                    TX_WAIT: if(tx_count==5'd15)begin tsr<=thr;thre<=1;tx_state<=TX_PRE;tx_count<=0;end
                    TX_PRE: if(tx_count==5'd7)begin tx_state<=TX_START;tx_line<=0;tx_count<=0;end
                    TX_START:begin
                        if(tx_load && tx_count==5'd7)begin tsr<=thr;thre<=1;tx_load<=0;end
                        if(tx_count==5'd15)begin tx_state<=TX_DATA;tx_bit<=0;tx_line<=tsr[0];tx_count<=0;end
                    end
                    TX_DATA: if(tx_count==5'd15)begin
                        tx_count<=0;
                        if(tx_bit==last_bit)begin
                            if(pen)begin tx_state<=TX_PARITY;tx_line<=tx_parity;end
                            else begin tx_state<=TX_STOP;tx_line<=1;end
                        end else begin tx_bit<=tx_bit+3'd1;tx_line<=tsr[tx_bit+3'd1];end
                    end
                    TX_PARITY: if(tx_count==5'd15)begin tx_state<=TX_STOP;tx_line<=1;tx_count<=0;end
                    TX_STOP: if(tx_count==stop_cycles)begin
                        tx_count<=0;
                        if(!thre)begin tx_state<=TX_START;tx_line<=0;tx_load<=1;end
                        else begin tx_state<=TX_IDLE;temt<=1;end
                    end
                    default:;
                endcase
            end
            // A write of THR in the same clock as a transfer keeps both
            // characters: the transfer takes the previous THR.
            if(wr_thr)begin
                thr<=wdata;thre<=0;temt<=0;
                // Also when the stop bits end in this clock with THR empty.
                if(tx_state==TX_IDLE || (baudout && tx_state==TX_STOP && tx_count==stop_cycles && thre))begin
                    tx_state<=TX_WAIT;tx_count<=0;
                end
            end
        end
    end
    // Break forces SOUT to spacing and has no effect on the transmitter logic
    // (p.4-30). Loop mode sets SOUT to marking and loops the shift register
    // output into the receiver (p.4-32).
    assign sout=loop || (!brk && tx_line);
    wire rx_in=loop ? tx_line : sin;

    // ---- Receiver --------------------------------------------------------------
    // RCLK is 16x the bit rate. A start bit found at an RCLK is sampled again
    // 8 RCLKs later ("8 CLKS", Receiver Timing p.4-25); a 1 there is a false
    // start (p.4-19). Each further bit is sampled 16 RCLKs after the previous
    // sample. Only the first stop bit is checked (p.4-30). At the stop sample
    // the character goes to RBR and DR, OE, PE, FE and BI are set (p.4-31).
    localparam [2:0] RX_IDLE=3'd0,RX_START=3'd1,RX_DATA=3'd2,RX_PARITY=3'd3,RX_STOP=3'd4,RX_MARK=3'd5;
    reg [2:0] rx_state;
    reg [3:0] rx_count;
    reg [2:0] rx_bit;
    reg [7:0] rsr;
    reg rx_parity,rx_zero;
    wire [7:0] rx_data=rsr & data_mask;
    wire rx_expect=stick ? !eps : (eps ? ^rx_data : !(^rx_data));
    reg rx_done,rx_pe,rx_fe,rx_bi;   // one-clock result of a stop sample
    reg [7:0] rx_char;
    always @(posedge clk)begin
        rx_done<=0;
        if(reset)begin
            rx_state<=RX_IDLE;rx_count<=0;rx_bit<=0;rsr<=0;rx_parity<=0;rx_zero<=0;rx_pe<=0;rx_fe<=0;rx_bi<=0;rx_char<=0;
        end else if(rclk_tick)begin
            rx_count<=rx_count+4'd1;
            case(rx_state)
                RX_IDLE: if(!rx_in)begin rx_state<=RX_START;rx_count<=0;end
                RX_START: if(rx_count==4'd7)begin
                    rx_count<=0;
                    if(rx_in)rx_state<=RX_IDLE;   // false start
                    else begin rx_state<=RX_DATA;rx_bit<=0;rsr<=0;rx_zero<=1;end
                end
                RX_DATA: if(rx_count==4'd15)begin
                    rsr[rx_bit]<=rx_in;rx_zero<=rx_zero && !rx_in;
                    if(rx_bit==last_bit)rx_state<=pen ? RX_PARITY : RX_STOP;
                    else rx_bit<=rx_bit+3'd1;
                end
                RX_PARITY: if(rx_count==4'd15)begin
                    rx_parity<=rx_in;rx_zero<=rx_zero && !rx_in;rx_state<=RX_STOP;
                end
                RX_STOP: if(rx_count==4'd15)begin
                    rx_done<=1;rx_char<=rx_data;
                    rx_pe<=pen && rx_parity!=rx_expect;
                    // FE: the stop bit is a 0 (p.4-31). BI: the input stayed
                    // spacing for the whole character, start to stop (p.4-31).
                    rx_fe<=!rx_in;
                    rx_bi<=rx_zero && !rx_in;
                    rx_count<=0;
                    if(rx_in)rx_state<=RX_IDLE;
                    // After a break the input must be marking for half a bit
                    // time before the receiver restarts (p.4-31).
                    else if(rx_zero)rx_state<=RX_MARK;
                    // After a framing error the receiver takes the 0 as the
                    // next start bit (p.4-31): this sample counts as its start
                    // sample and the data bits follow.
                    else begin rx_state<=RX_DATA;rx_bit<=0;rsr<=0;rx_zero<=1;end   // resynchronize
                end
                RX_MARK:begin
                    if(!rx_in)rx_count<=0;
                    else if(rx_count==4'd7)begin rx_state<=RX_IDLE;rx_count<=0;end
                end
                default:;
            endcase
        end
    end

    // ---- Register file, status and interrupts ---------------------------------
    assign lsr_probe={1'b0,temt,thre,bi,fe,pe,oe,dr};
    always @(posedge clk)begin
        if(reset)begin
            rsp_valid<=0;rdata<=0;
            ier<=0;lcr<=0;mcr<=0;scr<=0;
            dr<=0;oe<=0;pe<=0;fe<=0;bi<=0;
            delta<=0;lines_q<=lines;thre_int<=0;thre_cond_q<=0;
        end else begin
            if(rsp_valid && rsp_ready)rsp_valid<=0;
            if(accept)begin
                rsp_valid<=1;
                case(address)
                    3'd0: rdata<=dlab ? dll : rbr;
                    3'd1: rdata<=dlab ? dlm : {4'd0,ier};
                    3'd2: rdata<=iir;
                    3'd3: rdata<=lcr;
                    3'd4: rdata<={3'd0,mcr};
                    3'd5: rdata<=lsr_probe;
                    3'd6: rdata<={lines,delta};
                    default: rdata<=scr;
                endcase
            end
            if(wr)case(address)
                3'd0: if(dlab)dll<=wdata;   // THR is written by the transmitter block
                3'd1: if(dlab)dlm<=wdata;else ier<=wdata[3:0];
                3'd3: lcr<=wdata;
                3'd4: mcr<=wdata[4:0];
                3'd7: scr<=wdata;
                default:;   // IIR, LSR and MSR are not written (p.4-31: LSR writes are for factory test)
            endcase
            // Reading RBR resets DR; reading LSR resets OE, PE, FE and BI;
            // reading MSR resets the delta bits (p.4-31, p.4-32). An event in
            // the same clock as the read is kept.
            if(rd_rbr)dr<=0;
            if(rd_lsr)begin oe<=0;pe<=0;fe<=0;bi<=0;end
            if(rx_done)begin
                rbr<=rx_char;dr<=1;
                if(dr && !rd_rbr)oe<=1;   // the previous character was not read
                if(rx_pe)pe<=1;
                if(rx_fe)fe<=1;
                if(rx_bi)bi<=1;
            end
            lines_q<=lines;
            delta<=(rd_msr ? 4'd0 : delta) | change;
            // THRE interrupt: reset by reading IIR when it is the indicated
            // interrupt, or by writing THR (Table V p.4-31).
            thre_cond_q<=thre_cond;
            if(thre_cond && !thre_cond_q)thre_int<=1;
            else if(wr_thr || (rd_iir && iir==8'h02) || !ier[1])thre_int<=0;
        end
    end
endmodule
