// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// VL16C451: one 16C450-class asynchronous communications element and a
// bidirectional Centronics printer port in one 68-pin package. Written from
// the Silicon Logic LD1107/16C451 data sheet, a part "pin to pin and
// functionally compatible to VL16C451" (printed pages 2-3 to 2-20; "p." below),
// and, where that sheet is silent, from the Texas Instruments TL16C451 data
// sheet (SLLS053C; "TI p." below). docs/vl16c451.md lists every reading.
//
// Pins keep their names and polarity. csa_n and csp_n are CSA~ and CSP~, the
// chip selects of the UART and of the printer port (p.2-6); a is A2 A1 A0;
// ior_n and iow_n are the read and write strobes; reset_n is RESET~ (p.2-6).
// d_out is the data bus as the chip drives it while rdout, the RDOUT pin
// (p.2-6), is high. A read acts once, in the clock where the strobe is first
// seen low; a write acts when IOW~ rises, with the address and data of the
// last clock in which it was low (data setup and hold are given to that edge,
// T15 and T16, p.2-16).
//
// xtal1_tick is one clk-wide pulse per cycle of XTAL1 (1.8432 MHz in the baud
// table, p.2-12). sin and sout are line levels (1 = mark); the modem lines
// are active low. ints is the INTS pin and ints_oe its three-state enable
// (p.2-6); intp_n and intp_oe are INTP~ (p.2-7). pd_out and pd_oe are
// PD7-PD0 as driven and pd_in the levels on those pins. STROBE~, AUTOFDXT~,
// INIT~ and SLCTIN~ are open drain: *_out is 0 when the chip pulls the pin
// low and *_in is the level on the pin. All inputs are synchronous to clk;
// the board synchronizes asynchronous lines.
module palim_vl16c451(
    input wire clk,reset_n,
    input wire csa_n,csp_n,
    input wire [2:0] a,
    input wire ior_n,iow_n,
    input wire [7:0] d_in,output wire [7:0] d_out,output wire rdout,
    input wire xtal1_tick,
    input wire sin,output wire sout,
    input wire cts_n,dsr_n,cd_n,ri_n,
    output wire rts_n,dtr_n,
    output wire ints,ints_oe,
    input wire biden,enirq_n,
    input wire [7:0] pd_in,output wire [7:0] pd_out,output wire pd_oe,
    output wire strobe_n_out,autofdxt_n_out,init_n_out,slctin_n_out,
    input wire strobe_n_in,autofdxt_n_in,init_n_in,slctin_n_in,
    input wire error_n,slct,busy,pe,ack_n,
    output wire intp_n,intp_oe,
    output wire [7:0] lsr_probe,isr_probe,   // observers: LSR and ISR as a read would return them now
    output wire baud_probe                   // observer: the internal 16x clock, one clk per cycle
);
    // ---- Registers ---------------------------------------------------------
    // The reset table (p.2-12) lists IER, ISR, LCR, MCR, LSR, MSR and the
    // printer control register. The receive and transmit holding registers,
    // the divisor latches and the scratchpad are not in it and keep their
    // contents (TI p.14: "no effect"); they only have a power-up value here.
    reg [7:0] rhr,thr,dll,dlm,spr;
    initial begin rhr=0;thr=0;dll=0;dlm=0;spr=0;end
    reg [3:0] ier;       // bits 7-4 are 0 (p.2-8)
    reg [7:0] lcr;
    reg [4:0] mcr;       // bits 7-5 are 0 (p.2-10)
    reg dr,oe,perr,fe,bi,thre,temt;   // LSR bits 0-6; bit 7 is 0 (p.2-10)
    reg [3:0] delta;     // MSR bits 3-0
    reg [3:0] lines_q;
    reg thre_int,thre_cond_q;
    reg [7:0] pdr;       // printer port register (p.2-11)
    reg [5:0] con;       // printer control register bits 5-0 (p.2-11, p.2-12)
    reg [7:0] iosel;     // I/O select register (p.2-12)
    reg irq_latch,ack_q;

    wire dlab=lcr[7];
    wire loop=mcr[4];
    wire [1:0] wls=lcr[1:0];
    wire stb=lcr[2],pen=lcr[3],eps=lcr[4],force_par=lcr[5],brk=lcr[6];
    wire [2:0] last_bit={1'b1,wls};          // index of the last data bit: 4..7
    wire [7:0] data_mask=8'hff>>(3'd3-{1'b0,wls});

    // ---- Bus cycles ----------------------------------------------------------
    // CSA~ low with CSP~ high selects the UART; CSP~ low with CSA~ high
    // selects the printer port (p.2-6). Both low selects nothing.
    wire sel_a=!csa_n && csp_n;
    wire sel_p=!csp_n && csa_n;
    wire rd_level=(sel_a || sel_p) && !ior_n && iow_n;
    wire wr_level=(sel_a || sel_p) && !iow_n && ior_n;
    reg rd_q,wr_q,wr_p;
    reg [2:0] wa;
    reg [7:0] wd,d_hold;
    wire rd_start=rd_level && !rd_q;
    wire wr_end=wr_q && !wr_level;
    wire rd_ua=rd_start && sel_a,rd_pp=rd_start && sel_p;
    wire wr_ua=wr_end && !wr_p,wr_pp=wr_end && wr_p;
    always @(posedge clk)begin
        rd_q<=rd_level;
        wr_q<=reset_n && wr_level;
        if(wr_level)begin wr_p<=sel_p;wa<=a;wd<=d_in;end
    end
    wire wr_thr=wr_ua && wa==3'd0 && !dlab;
    wire wr_dll=wr_ua && wa==3'd0 && dlab;
    wire wr_dlm=wr_ua && wa==3'd1 && dlab;
    wire rd_rhr=rd_ua && a==3'd0 && !dlab;
    wire rd_isr=rd_ua && a==3'd2;
    wire rd_lsr=rd_ua && a==3'd5;
    wire rd_msr=rd_ua && a==3'd6;
    wire rd_status=rd_pp && a[1:0]==2'd1;

    // ---- Modem status (p.2-10) ------------------------------------------------
    // MSR bits 7-4 are the complements of CD~, RI~, DSR~ and CTS~. In loop-back
    // mode the modem inputs are disabled and the lower four bits of the MCR
    // take their place (p.2-10): RTS on bit 4 and DTR on bit 5 (p.2-10), MCR
    // bits 2 and 3 on bits 6 and 7 (TI p.20).
    wire [3:0] lines=loop ? {mcr[3],mcr[2],mcr[0],mcr[1]} : {!cd_n,!ri_n,!dsr_n,!cts_n};
    // Bits 0, 1 and 3 on any change; bit 2 when RI~ goes from low to high.
    wire [3:0] change={lines[3]^lines_q[3],lines_q[2] && !lines[2],lines[1]^lines_q[1],lines[0]^lines_q[0]};

    // ---- Interrupts (p.2-8, p.2-9) ----------------------------------------------
    // Priority 1 line status, 2 received data ready, 3 transmitter holding
    // register empty, 4 modem status; ISR bit 0 is 0 while one is pending and
    // bits 7-3 are 0.
    wire ls_int=ier[2] && (oe || perr || fe || bi);
    wire rx_int=ier[0] && dr;
    wire tx_int=ier[1] && thre_int;
    wire ms_int=ier[3] && delta!=4'd0;
    wire [7:0] isr=ls_int ? 8'h06 : rx_int ? 8'h04 : tx_int ? 8'h02 : ms_int ? 8'h00 : 8'h01;
    // INTS is three state and enabled by MCR bit 3 (p.2-6, p.2-9).
    assign ints=ls_int || rx_int || tx_int || ms_int;
    assign ints_oe=mcr[3];
    assign isr_probe=isr;
    wire thre_cond=thre && ier[1];

    // ---- Modem outputs (p.2-5, p.2-9) ---------------------------------------------
    // MCR bit 0 drives DTR~ low and bit 1 RTS~ low. Loop-back mode holds both
    // high (TI p.20).
    assign dtr_n=loop || !mcr[0];
    assign rts_n=loop || !mcr[1];

    // ---- Baud rate generator (p.2-12, p.2-17) ----------------------------------------
    // XTAL1 divided by the divisor latch, 1 to 2^16-1, gives the 16x clock.
    // Loading either latch loads the counter (TI p.22). With a divisor of 0,
    // outside the range of p.2-17, the generator stands still.
    reg [15:0] bcount;
    reg baud;
    initial begin bcount=0;baud=0;end
    assign baud_probe=baud;
    always @(posedge clk)begin
        baud<=0;
        if(wr_dll)bcount<={dlm,wd};
        else if(wr_dlm)bcount<={wd,dll};
        else if(xtal1_tick && {dlm,dll}!=16'd0)begin
            if(bcount<=16'd1)begin bcount<={dlm,dll};baud<=1;end
            else bcount<=bcount-16'd1;
        end
    end

    // ---- Transmitter ------------------------------------------------------------------
    // Timing in cycles of the 16x clock (p.2-16, p.2-20). A write to an idle
    // transmitter is taken at the next 16x clock; the character moves to the
    // shift register and the holding register empties 16 cycles later (T31, 16
    // to 24), and the start bit begins 8 cycles after that, 24 from the same
    // point (T30, 24 to 40). With a character waiting at the end of the stop
    // bits the next start bit follows at once and the holding register empties
    // 8 cycles into it (T33, 8). A bit is 16 cycles; 1 1/2 stop bits are 24.
    localparam [2:0] TX_IDLE=3'd0,TX_WAIT=3'd1,TX_PRE=3'd2,TX_START=3'd3,TX_DATA=3'd4,TX_PARITY=3'd5,TX_STOP=3'd6;
    reg [2:0] tx_state;
    reg [4:0] tx_count;
    reg [2:0] tx_bit;
    reg [7:0] tsr;
    reg tx_line,tx_load;
    wire [7:0] tx_data=tsr & data_mask;
    // LCR bit 4: 0 odd, 1 even parity; LCR bit 5 forces the parity bit to 1
    // (bit 4 = 0) or to 0 (bit 4 = 1) (p.2-9).
    wire tx_parity=force_par ? !eps : (eps ? ^tx_data : !(^tx_data));
    wire [4:0] stop_last=!stb ? 5'd15 : (wls==2'd0 ? 5'd23 : 5'd31);
    wire stop_end=baud && tx_state==TX_STOP && tx_count==stop_last;
    // A write is taken "whenever the transmitter holding register or
    // transmitter shift register is empty"; with both full the chip "will not
    // accept any data for transmission" (p.2-8, p.2-10).
    wire tsr_empty=tx_state==TX_IDLE || tx_state==TX_WAIT;
    wire thr_load=wr_thr && (thre || tsr_empty);
    always @(posedge clk)begin
        if(!reset_n)begin
            tx_state<=TX_IDLE;tx_count<=0;tx_bit<=0;tsr<=0;tx_line<=1;tx_load<=0;thre<=1;temt<=1;
        end else begin
            if(baud)begin
                tx_count<=tx_count+5'd1;
                case(tx_state)
                    TX_WAIT: if(tx_count==5'd16)begin tsr<=thr;thre<=1;tx_state<=TX_PRE;tx_count<=0;end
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
                    TX_STOP: if(tx_count==stop_last)begin
                        tx_count<=0;
                        if(!thre)begin tx_state<=TX_START;tx_line<=0;tx_load<=1;end
                        else begin tx_state<=TX_IDLE;temt<=1;end
                    end
                    default:;
                endcase
            end
            if(thr_load)begin
                thr<=wd;thre<=0;temt<=0;
                if(tx_state==TX_IDLE || (stop_end && thre))begin tx_state<=TX_WAIT;tx_count<=0;end
            end
        end
    end
    // LCR bit 6 forces SOUT low (p.2-9); it acts on the serial output only
    // (TI p.18). SOUT is high during reset and in loop-back mode, where the
    // transmitter output goes to the receiver input instead of SIN (p.2-5,
    // p.2-6, p.2-10).
    assign sout=!reset_n || loop || (!brk && tx_line);
    wire rx_in=loop ? tx_line : sin;

    // ---- Receiver ------------------------------------------------------------------------
    // "On the falling edge of the start bit, the receiver internal counter
    // will start to count 7 1/2 clocks (16x clock) which is the center of the
    // start bit. The start bit is valid if the SIN is still low at the mid-bit
    // sample" (p.2-8): the edge is seen at a 16x clock, half a cycle after it
    // on average, and the start bit is sampled 7 cycles later. Every further
    // bit is sampled 16 cycles after the previous one. At the stop sample the
    // character goes to the receive holding register (T43, p.2-17).
    localparam [2:0] RX_IDLE=3'd0,RX_START=3'd1,RX_DATA=3'd2,RX_PARITY=3'd3,RX_STOP=3'd4;
    reg [2:0] rx_state;
    reg [3:0] rx_count;
    reg [2:0] rx_bit;
    reg [7:0] rsr;
    reg rx_prev,rx_par,rx_zero;
    wire [7:0] rx_data=rsr & data_mask;
    wire rx_expect=force_par ? !eps : (eps ? ^rx_data : !(^rx_data));
    reg rx_done,rx_pe,rx_fe,rx_bi;
    reg [7:0] rx_char;
    always @(posedge clk)begin
        rx_done<=0;
        if(!reset_n)begin
            rx_state<=RX_IDLE;rx_count<=0;rx_bit<=0;rsr<=0;rx_prev<=1;rx_par<=0;rx_zero<=0;
            rx_pe<=0;rx_fe<=0;rx_bi<=0;rx_char<=0;
        end else if(baud)begin
            rx_prev<=rx_in;
            rx_count<=rx_count+4'd1;
            case(rx_state)
                RX_IDLE: if(rx_prev && !rx_in)begin rx_state<=RX_START;rx_count<=0;end
                RX_START: if(rx_count==4'd6)begin
                    rx_count<=0;
                    if(rx_in)rx_state<=RX_IDLE;   // not a start bit
                    else begin rx_state<=RX_DATA;rx_bit<=0;rsr<=0;rx_zero<=1;end
                end
                RX_DATA: if(rx_count==4'd15)begin
                    rsr[rx_bit]<=rx_in;rx_zero<=rx_zero && !rx_in;
                    if(rx_bit==last_bit)rx_state<=pen ? RX_PARITY : RX_STOP;
                    else rx_bit<=rx_bit+3'd1;
                end
                RX_PARITY: if(rx_count==4'd15)begin
                    rx_par<=rx_in;rx_zero<=rx_zero && !rx_in;rx_state<=RX_STOP;
                end
                RX_STOP: if(rx_count==4'd15)begin
                    rx_done<=1;rx_char<=rx_data;
                    rx_pe<=pen && rx_par!=rx_expect;
                    // Framing error: no valid stop bit. Break: SIN low for
                    // one character time frame (p.2-10). The next start bit
                    // needs a new falling edge.
                    rx_fe<=!rx_in;
                    rx_bi<=rx_zero && !rx_in;
                    rx_state<=RX_IDLE;
                end
                default:;
            endcase
        end
    end

    // ---- Printer port (p.2-11 to p.2-14) ----------------------------------------------------
    // Direction of PD7-PD0, table of p.2-13: control bit 5 = 1 is output mode;
    // with it 0 the port is in input mode when BIDEN is high or the I/O select
    // register holds AAh, and in output mode otherwise. Reset sets output
    // mode with PD7-PD0 = 0 (p.2-6, p.2-12).
    wire pd_input=!con[5] && (biden || iosel==8'haa);
    assign pd_oe=!reset_n || !pd_input;
    assign pd_out=pdr;
    // Control bits 0, 1 and 3 set to 1 pull STROBE~, AUTOFDXT~ and SLCTIN~
    // low; bit 2 at 0 pulls INIT~ low (p.2-11, p.2-12).
    assign strobe_n_out=!con[0];
    assign autofdxt_n_out=!con[1];
    assign init_n_out=con[2];
    assign slctin_n_out=!con[3];
    // Status (p.2-11): bit 7 is 1 with BUSY low, bit 2 is 0 from the falling
    // edge of ACK~ until the register is read, bits 1-0 are 1.
    wire [7:0] status={!busy,ack_n,pe,slct,error_n,!irq_latch,2'b11};
    // Command (p.2-11): the levels on the control pins and the interrupt
    // mask; bits 7-5 are 1.
    wire [7:0] command={3'b111,con[4],!slctin_n_in,init_n_in,!autofdxt_n_in,!strobe_n_in};
    // INTP~ (p.2-6, p.2-7): with ENIRQ~ low it is the ACK~ input; with ENIRQ~
    // high it is latched low at the falling edge of ACK~ until the status
    // register is read. Control bit 4 enables the output.
    assign intp_n=enirq_n ? !irq_latch : ack_n;
    assign intp_oe=con[4];

    // ---- Register file and status ----------------------------------------------------------
    assign lsr_probe={1'b0,temt,thre,bi,fe,perr,oe,dr};
    reg [7:0] rmux;
    always @*begin
        if(sel_p)case(a[1:0])
            2'd0: rmux=pd_oe ? pdr : pd_in;
            2'd1: rmux=status;
            2'd2: rmux=command;
            default: rmux=8'hff;
        endcase else case(a)
            3'd0: rmux=dlab ? dll : rhr;
            3'd1: rmux=dlab ? dlm : {4'd0,ier};
            3'd2: rmux=isr;
            3'd3: rmux=lcr;
            3'd4: rmux={3'd0,mcr};
            3'd5: rmux=lsr_probe;
            3'd6: rmux={lines,delta};
            default: rmux=spr;
        endcase
    end
    assign d_out=rd_start ? rmux : d_hold;
    assign rdout=rd_level;
    always @(posedge clk)begin
        if(rd_start)d_hold<=rmux;
        ack_q<=ack_n;
        if(!reset_n)begin
            ier<=0;lcr<=0;mcr<=0;
            dr<=0;oe<=0;perr<=0;fe<=0;bi<=0;
            delta<=0;lines_q<=lines;thre_int<=0;thre_cond_q<=0;
            pdr<=0;con<=0;iosel<=0;irq_latch<=0;
        end else begin
            if(wr_ua)case(wa)
                3'd0: if(dlab)dll<=wd;   // the transmitter block loads THR
                3'd1: if(dlab)dlm<=wd;else ier<=wd[3:0];
                3'd3: lcr<=wd;
                3'd4: mcr<=wd[4:0];
                3'd7: spr<=wd;
                default:;   // ISR, LSR and MSR are read only (p.2-8)
            endcase
            if(wr_pp)case(wa[1:0])
                2'd0: pdr<=wd;
                2'd1: iosel<=wd;
                2'd2: con<=wd[5:0];
                default:;
            endcase
            // Reading the receive holding register resets bit 0 of the LSR,
            // reading the LSR its error bits (TI p.19), reading the MSR its
            // change bits (p.2-10). An event in the same clock is kept.
            if(rd_rhr)dr<=0;
            if(rd_lsr)begin oe<=0;perr<=0;fe<=0;bi<=0;end
            if(rx_done)begin
                rhr<=rx_char;dr<=1;
                if(dr && !rd_rhr)oe<=1;
                if(rx_pe)perr<=1;
                if(rx_fe)fe<=1;
                if(rx_bi)bi<=1;
            end
            lines_q<=lines;
            delta<=(rd_msr ? 4'd0 : delta) | change;
            // The transmitter interrupt is raised when the holding register
            // empties with its enable set, and reset by a write of the
            // holding register or a read of the ISR that shows it (T29, T34,
            // p.2-16, p.2-17, p.2-20; TI p.17).
            thre_cond_q<=thre_cond;
            if(thre_cond && !thre_cond_q)thre_int<=1;
            else if(thr_load || (rd_isr && isr==8'h02) || !ier[1])thre_int<=0;
            if(rd_status)irq_latch<=0;
            if(ack_q && !ack_n)irq_latch<=1;
        end
    end
endmodule
