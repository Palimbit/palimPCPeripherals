// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// National INS8250 UART, modelled by function. No FIFO or scratch register.
// Silicon timing is not modelled; writes to the factory-test registers
// (LSR, MSR) are rejected.
module palim_uart8250(
 input wire clk,bus_reset,system_reset,tick1843,
 input wire valid,output wire ready,input wire write,input wire [2:0] address,input wire [7:0] wdata,
 output reg rsp_valid,input wire rsp_ready,output reg [7:0] rdata,output reg error,
 input wire sin,cts_n,dsr_n,ri_n,dcd_n,
 output wire sout,dtr_n,rts_n,out1_n,out2_n,irq,irq4,
 output reg [31:0] operations,transmitted,received,
 output wire baud_tick,output wire [7:0] lsr_probe,msr_probe
);
 // Power-up values only: like the real part, a reset leaves these four registers as they were.
 /* verilator lint_off PROCASSINIT */
 reg [7:0] dll=0,dlm=0,thr=0,rbr=0;
 /* verilator lint_on PROCASSINIT */
 reg [7:0] lcr;reg [3:0] ier;reg [4:0] mcr;
 reg thr_full,dr,thre_irq;reg [3:0] errors,delta,modem_old;
 reg [15:0] divide_count;
 wire [15:0] divisor={dlm,dll};
 assign baud_tick=tick1843 && divisor!=0 && divide_count==1;
 assign ready=!rsp_valid && !bus_reset && !system_reset;
 wire accept=valid && ready;
 wire read_rbr=accept && !write && address==0 && !lcr[7];
 wire read_lsr=accept && !write && address==5;
 wire read_msr=accept && !write && address==6;
 wire write_thr=accept && write && address==0 && !lcr[7];
 wire divisor_write=accept && write && lcr[7] && address<=1;
 // Only external pins cross an asynchronous boundary. Internal loopback is direct.
 reg [4:0] pin_meta,pin_sync;
 always @(posedge clk)begin
  if(bus_reset)begin pin_meta<=5'b11111;pin_sync<=5'b11111;end
  else begin pin_meta<={dcd_n,ri_n,dsr_n,cts_n,sin};pin_sync<=pin_meta;end
 end
 assign dtr_n=!mcr[0];assign rts_n=!mcr[1];assign out1_n=!mcr[2];assign out2_n=!mcr[3];
 // The INS8250 keeps its MCR-driven modem outputs during loopback.
 wire [3:0] modem=mcr[4] ? {mcr[3],mcr[2],mcr[0],mcr[1]}:~pin_sync[4:1];
 wire [3:0] changes={(modem[3]^modem_old[3]),(modem_old[2] && !modem[2]),(modem[1]^modem_old[1]),(modem[0]^modem_old[0])};
 assign msr_probe={modem,delta};
 reg tx_busy,tx_bit,tx_parity;reg [7:0] tx_data;reg [4:0] tx_ticks;
 reg [3:0] tx_index;reg [3:0] tx_format;reg [3:0] tx_start;
 wire [3:0] tx_bits=4'd5+{2'b0,tx_format[1:0]};
 assign sout=mcr[4] ? 1'b1:lcr[6] ? 1'b0:tx_bit;
 wire receive_pin=mcr[4] ? (lcr[6] ? 1'b0:tx_bit):pin_sync[0];
 assign lsr_probe={1'b0,!tx_busy,!thr_full,errors,dr};
 wire [2:0] iir=ier[2] && |errors ? 3'd6:ier[0] && dr ? 3'd4:ier[1] && thre_irq ? 3'd2:ier[3] && |delta ? 3'd0:3'd1;
 reg irq_gap;
 // The chip drops INTR between serviced sources. The gap here is one
 // 1.8432MHz enable; this functional approximation is not a silicon measurement.
 wire service_irq=(read_lsr && iir==6)||(read_rbr && iir==4)||(read_msr && iir==0)||
                  (accept && !write && address==2 && iir==2)||(write_thr && iir==2);
 assign irq=!iir[0] && !irq_gap;assign irq4=irq && mcr[3];
 // Length is the captured LCR encoding 0..3 for 5..8 bits.
 // XOR the five mandatory bits and only the selected optional bits.
 function automatic parity_bit(input [7:0] v,input [1:0] length,input [1:0] mode); // mode is LCR[5:4]
  reg p;begin
   p=(^v[4:0]) ^ (length!=0 && v[5]) ^ (length[1] && v[6]) ^ ((&length) && v[7]);
   parity_bit=mode[1] ? !mode[0] : mode[0] ? p:!p;
  end
 endfunction
 // 16x receiver: qualify start at its centre, then sample bit centres.
 reg [2:0] rx_state;reg [3:0] rx_ticks;reg [2:0] rx_index;
 // Captured LCR without the stop-bit field, which the receiver does not use:
 // {LCR[5:4] parity mode, LCR[3] parity enable, LCR[1:0] length}.
 reg [4:0] rx_format;reg [7:0] rx_data;reg rx_parity_bad;
 // The longest legal frame is 192 enables. Saturation at 255 preserves
 // every break threshold even if LCR changes while SIN stays low; no wrap.
 reg [7:0] low_ticks;reg [3:0] mark_ticks;reg break_seen;
 // Start, 5 to 8 data bits and optional parity, at 16 enables each, plus the stop time.
 wire [3:0] frame_bits=4'd6+{2'b0,lcr[1:0]}+{3'b0,lcr[3]};
 wire [8:0] break_length={1'b0,frame_bits,4'b0}+(lcr[2] ? (lcr[1:0]==0 ? 9'd24:9'd32):9'd16);
 wire break_event=baud_tick && !receive_pin && !break_seen && {1'b0,low_ticks}==break_length-9'd1;
 wire rx_event=baud_tick && rx_state==4 && rx_ticks==0;
 wire [3:0] new_errors={break_event,rx_event && !receive_pin,rx_event && rx_parity_bad,rx_event && dr && !read_rbr};
 always @(posedge clk)begin
  if(tick1843 && divisor!=0)divide_count<=divide_count<=1 ? divisor:divide_count-1'b1;
  if(divisor_write)begin
   if(address==0)begin dll<=wdata;divide_count<={dlm,wdata};end
   else begin dlm<=wdata;divide_count<={wdata,dll};end
  end
  if(bus_reset || system_reset)begin
   lcr<=0;ier<=0;mcr<=0;thr_full<=0;dr<=0;errors<=0;delta<=0;modem_old<=0;thre_irq<=1;irq_gap<=0;
   tx_busy<=0;tx_bit<=1;tx_parity<=0;tx_data<=0;tx_ticks<=0;tx_index<=0;tx_format<=0;tx_start<=0;
   rx_state<=0;rx_ticks<=0;rx_index<=0;rx_format<=0;rx_data<=0;rx_parity_bad<=0;
   low_ticks<=0;mark_ticks<=0;break_seen<=0;divide_count<=divisor;
  end else begin
   modem_old<=modem;delta<=(read_msr ? 4'b0:delta)|changes;
   errors<=(read_lsr ? 4'b0:errors)|new_errors;
   if(baud_tick)irq_gap<=0;
   if(service_irq)irq_gap<=1;
   if(read_rbr)dr<=0;
   if(accept && !write && address==2 && iir==2)thre_irq<=0;
   if(accept && write)case(address)
    0:if(!lcr[7])begin thr<=wdata;thr_full<=1;thre_irq<=0;tx_start<=0;end
    1:if(!lcr[7])begin ier<=wdata[3:0];if(!ier[1] && wdata[1] && !thr_full)thre_irq<=1;end
    3:lcr<=wdata;
    4:mcr<=wdata[4:0];
    default:begin end
   endcase
   if(baud_tick)begin
    if(!tx_busy)begin
     tx_bit<=1;
     if(thr_full && !write_thr)begin
      if(tx_start==15)begin
       tx_busy<=1;tx_bit<=0;tx_data<=thr;thr_full<=0;thre_irq<=1;tx_start<=0;
       tx_format<=lcr[3:0];tx_parity<=parity_bit(thr,lcr[1:0],lcr[5:4]);tx_index<=0;tx_ticks<=15;
      end else tx_start<=tx_start+1'b1;
     end
    end else if(tx_ticks!=0)tx_ticks<=tx_ticks-1'b1;
    else begin
     tx_ticks<=15;
     if(tx_index<tx_bits)begin tx_bit<=tx_data[0];tx_data<={1'b0,tx_data[7:1]};tx_index<=tx_index+1'b1;end
     else if(tx_index==tx_bits && tx_format[3])begin tx_bit<=tx_parity;tx_index<=tx_index+1'b1;end
     else if(tx_index==tx_bits+{3'b0,tx_format[3]})begin
      tx_bit<=1;tx_index<=tx_index+1'b1;tx_ticks<=tx_format[2] ? (tx_format[1:0]==0 ? 5'd23:5'd31):5'd15;
     end else begin tx_busy<=0;tx_bit<=1;transmitted<=transmitted+1'b1;end
    end
    if(receive_pin)begin
     low_ticks<=0;if(mark_ticks!=8)mark_ticks<=mark_ticks+1'b1;
     if(mark_ticks==7)break_seen<=0;
    end else begin mark_ticks<=0;if(low_ticks!=255)low_ticks<=low_ticks+1'b1;if(break_event)break_seen<=1;end
    if(break_seen)begin rx_state<=0;end
    else case(rx_state)
     0:if(!receive_pin)begin rx_state<=1;rx_ticks<=7;rx_format<={lcr[5:3],lcr[1:0]};rx_data<=0;rx_parity_bad<=0;end
     1:if(rx_ticks!=0)rx_ticks<=rx_ticks-1'b1;else if(receive_pin)rx_state<=0;else begin rx_state<=2;rx_ticks<=15;rx_index<=0;end
     2:if(rx_ticks!=0)rx_ticks<=rx_ticks-1'b1;else begin
      rx_data[rx_index[2:0]]<=receive_pin;rx_ticks<=15;
      if(rx_index=={1'b1,rx_format[1:0]})rx_state<=rx_format[2] ? 3:4;else rx_index<=rx_index+1'b1;
     end
     3:if(rx_ticks!=0)rx_ticks<=rx_ticks-1'b1;else begin rx_parity_bad<=receive_pin!=parity_bit(rx_data,rx_format[1:0],rx_format[4:3]);rx_ticks<=15;rx_state<=4;end
     4:if(rx_ticks!=0)rx_ticks<=rx_ticks-1'b1;else begin
      rbr<=rx_data;dr<=1;received<=received+1'b1;
      // Consume the remaining half stop bit. A zero framing-error character
      // waits for mark or the break detector, preventing repeated break data.
      rx_state<=(!receive_pin && rx_data==0) ? 6:5;rx_ticks<=7;
     end
     5:if(rx_ticks!=0)rx_ticks<=rx_ticks-1'b1;else rx_state<=0;
     6:if(receive_pin && mark_ticks>=7)rx_state<=0;
     default:rx_state<=0;
    endcase
   end
  end
  if(bus_reset)begin rsp_valid<=0;rdata<=0;error<=0;operations<=0;transmitted<=0;received<=0;end
  else begin
   if(rsp_valid && rsp_ready)rsp_valid<=0;
   if(accept)begin
    rsp_valid<=1;rdata<=0;error<=0;operations<=operations+1'b1;
    if(write)begin if(address==5 || address==6)error<=1;end
    else case(address)
     0:rdata<=lcr[7] ? dll:rbr;
     1:rdata<=lcr[7] ? dlm:{4'b0,ier};
     2:rdata<={5'b0,iir};
     3:rdata<=lcr;
     4:rdata<={3'b0,mcr};
     5:rdata<=lsr_probe;
     6:rdata<=msr_probe;
     default:begin rdata<=8'hff;error<=1;end
    endcase
   end
  end
 end
endmodule
