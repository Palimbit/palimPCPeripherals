// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// The Amstrad PC1512/PC1640 keyboard, modelled by its function: it does not
// run the 8048 keyboard firmware. The host delivers an Amstrad make code and
// a key level; no PS/2 E0/F0 prefixes or ASCII.
// Joystick bits 0-5: up, down, left, right, fire 1, fire 2. Mouse bits 0/1: M1/M2.
// REPEAT_DELAY_MS: how long a key is held before its code repeats, 1 to 1048.
// The PC1512 keyboard waits one second (PC1512 Technical Reference, 1.15.4),
// the PC1640 keyboard half a second (PC1640 Technical Reference, 1.15.4).
// Both then repeat every 83 ms.
module palim_amstrad_xt_keyboard #(parameter integer REPEAT_DELAY_MS=1000)(
 input wire clk,cold_reset,attached,clock_enable,data_enable,ack,
 input wire event_valid,output wire event_ready,input wire [6:0] event_code,input wire event_pressed,
 input wire [5:0] joystick,input wire [1:0] mouse_buttons,
 output wire clock_release,data_release,output reg qualified_reset,
 output reg [31:0] transmitted,output reg [3:0] queued,output reg input_error
);
 reg [5:0] divider;wire us_tick=divider==47;
 reg [18:0] reset_cycles;reg reset_held,aa_pending;
 reg [7:0] fifo[0:7];reg [2:0] rdptr,wrptr;
 reg [7:0] pad_seen;
 reg repeat_held,repeat_due;reg [6:0] repeat_code;reg [19:0] repeat_us;
 reg [7:0] sending;reg [2:0] bit_index;
 reg [2:0] phase;reg [2:0] phase_us;reg clock_out,data_out,ack_seen,retry_pending;
 localparam [19:0] REPEAT_DELAY_US=20'(REPEAT_DELAY_MS*1000-1);
 localparam IDLE=0,PREP=1,LOW=2,DATAUP=3,HIGH=4,WAITACK=5,WAITRELEASE=6;
 wire [7:0] pads={mouse_buttons,joystick};
 reg pad_change;reg [2:0] pad_index;integer j;
 always @*begin
  pad_change=0;pad_index=0;
  for(j=7;j>=0;j=j-1)if(pads[j]!=pad_seen[j])begin pad_change=1;pad_index=3'(j);end
 end
 function automatic [6:0] pad_code(input [2:0] n);
  case(n)0:pad_code=7'h7c;1:pad_code=7'h7b;2:pad_code=7'h7a;3:pad_code=7'h79;4:pad_code=7'h78;5:pad_code=7'h77;6:pad_code=7'h7e;default:pad_code=7'h7d;endcase
 endfunction
 function automatic repeatable(input [6:0] n);
  repeatable=n!=0 && n<=7'h74 && n!=7'h1d && n!=7'h2a && n!=7'h36 && n!=7'h38 && n!=7'h3a && n!=7'h45 && n!=7'h46 && n!=7'h52;
 endfunction
 wire active=attached && !reset_held;
 assign event_ready=active && queued<8 && !pad_change && !aa_pending;
 wire host_push=event_valid && event_ready;
 wire pad_push=active && queued<8 && pad_change && !aa_pending;
 wire repeat_push=active && queued<8 && repeat_due && !pad_change && !event_valid && !aa_pending;
 wire push=host_push || pad_push || repeat_push;
 wire pop=active && clock_enable && data_enable && !ack && phase==IDLE && phase_us==5 && us_tick && !aa_pending && !retry_pending && queued!=0;
 assign clock_release=!attached || clock_out;
 assign data_release=!attached || data_out;
 always @(posedge clk)begin
  qualified_reset<=0;
  if(cold_reset)begin
   divider<=0;reset_cycles<=0;reset_held<=0;aa_pending<=1;
   queued<=0;rdptr<=0;wrptr<=0;pad_seen<=0;repeat_held<=0;repeat_due<=0;repeat_code<=0;repeat_us<=0;
   phase<=IDLE;phase_us<=0;clock_out<=1;data_out<=1;sending<=0;bit_index<=7;ack_seen<=0;retry_pending<=0;transmitted<=0;input_error<=0;
  end else begin
   if(ack && phase!=IDLE)ack_seen<=1;
   divider<=us_tick ? 0:divider+1'b1;
   if(clock_enable)begin reset_cycles<=0;reset_held<=0;end
   else if(reset_cycles<480000)begin
    reset_cycles<=reset_cycles+1'b1;
    if(reset_cycles==479999 && !reset_held)begin
     reset_held<=1;qualified_reset<=1;queued<=0;rdptr<=0;wrptr<=0;
     aa_pending<=1;repeat_held<=0;repeat_due<=0;retry_pending<=0;ack_seen<=0;
     phase<=IDLE;phase_us<=0;clock_out<=1;data_out<=1;pad_seen<=pads;
    end
   end
   if(us_tick)begin
    if(repeat_held && !repeat_due)begin
     if(repeat_us==0)repeat_due<=1;else repeat_us<=repeat_us-1'b1;
    end
   end
   if(!reset_held && !(!clock_enable && reset_cycles==479999))begin
    case({push,pop})2'b10:queued<=queued+1'b1;2'b01:queued<=queued-1'b1;default:begin end endcase
    if(push)begin
     fifo[wrptr]<=host_push ? {!event_pressed,event_code}:pad_push ? {!pads[pad_index],pad_code(pad_index)}:{1'b0,repeat_code};wrptr<=wrptr+1'b1;
     if(pad_push)pad_seen[pad_index]<=pads[pad_index];
     if(repeat_push)begin repeat_due<=0;repeat_us<=20'd82999;end
     if(host_push)begin
      if(event_code>=7'h77)input_error<=1;
      if(event_pressed)begin repeat_code<=event_code;repeat_held<=repeatable(event_code);repeat_due<=0;repeat_us<=REPEAT_DELAY_US;end
      else if(event_code==repeat_code)begin repeat_held<=0;repeat_due<=0;end
     end
    end
    if(attached && (!clock_enable || !data_enable))phase_us<=0;
    if(attached && (!clock_enable || !data_enable) && phase!=IDLE)begin
     retry_pending<=!ack_seen;phase<=IDLE;clock_out<=1;data_out<=1;
    end
    if(attached && clock_enable && data_enable)begin
     if(phase==IDLE)begin
      clock_out<=1;data_out<=1;
      if(ack)phase_us<=0;else if(us_tick && phase_us!=5)phase_us<=phase_us+1'b1;
      if(us_tick && phase_us==5 && !ack && (aa_pending || retry_pending || pop))begin
       sending<=aa_pending ? 8'haa:retry_pending ? sending:fifo[rdptr];
       if(aa_pending)aa_pending<=0;else if(retry_pending)retry_pending<=0;else rdptr<=rdptr+1'b1;
       bit_index<=7;ack_seen<=0;phase<=PREP;phase_us<=0;data_out<=aa_pending ? 1'b1:retry_pending ? sending[7]:fifo[rdptr][7];
      end
     end else if(phase==WAITACK)begin
      if(ack)phase<=WAITRELEASE;
     end else if(phase==WAITRELEASE)begin
      if(!ack)begin phase<=IDLE;phase_us<=0;transmitted<=transmitted+1'b1;end
     end else if(us_tick)begin
      if(phase_us==4)begin
       phase_us<=0;
       case(phase)
        PREP:begin clock_out<=0;phase<=LOW;end
        LOW:begin data_out<=1;phase<=DATAUP;end
        DATAUP:begin clock_out<=1;phase<=HIGH;end
        HIGH:if(bit_index==0)begin phase<=(ack || ack_seen) ? WAITRELEASE:WAITACK;end
             else begin bit_index<=bit_index-1'b1;data_out<=sending[bit_index-1'b1];phase<=PREP;end
        default:phase<=IDLE;
       endcase
      end else phase_us<=phase_us+1'b1;
     end
    end
   end
  end
 end
endmodule
