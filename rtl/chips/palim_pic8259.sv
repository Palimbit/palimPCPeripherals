// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// Intel 8259A interrupt controller in 8086 mode, modelled by function. No
// MCS-80 vectoring. palim_pic8259 is the single controller: ICW1 with
// SNGL=0 (cascade) is rejected. palim_pic8259_core with
// CASCADE=1 adds cascade operation (master or slave, ICW3, CAS0-2) after the
// Intel 8259A data sheet, 231468-003; see docs/pic8259.md.
// IRQs enter this block already synchronized to clk. INTA requests are complete
// transactions; inta_end marks the physical pulse release (AEOI trailing edge).
module palim_pic8259(
 input wire clk,bus_reset,system_reset,input wire [7:0] irq,
 input wire valid,output wire ready,input wire write,address,inta,input wire [7:0] wdata,
 output wire rsp_valid,input wire rsp_ready,output wire [7:0] rdata,output wire error,rsp_inta,
 input wire inta_end,output wire interrupt_request,
 output wire [7:0] irr,isr,imr,output wire initialized,output wire [1:0] ack_phase,
 output wire [31:0] operations,acknowledges
);
 /* verilator lint_off UNUSEDSIGNAL */
 wire [2:0] cas_out;wire cas_drive,rsp_drive; // Without cascade: 0, 0, second-pulse flag.
 /* verilator lint_on UNUSEDSIGNAL */
 palim_pic8259_core #(.CASCADE(0)) chip(.*,.sp(1'b1),.cas_in(3'd0),.cas_out(cas_out),
  .cas_drive(cas_drive),.rsp_drive(rsp_drive));
endmodule

// CASCADE=0: exactly palim_pic8259 (sp and cas_in ignored, cas_out/cas_drive 0).
// CASCADE=1: ICW1 SNGL=0 is accepted and followed by ICW3.
//  - Role: ICW4 BUF=1 selects it by ICW4 M/S; BUF=0 by the input sp, the
//    SP/EN pin used as a static strap (1 master, 0 slave). EN is not modelled.
//  - Master: ICW3 bit n set means a slave on IRn. When the first INTA selects
//    such an input (or the default level 7 with a slave on IR7), cas_drive goes
//    high with cas_out = n until the release (inta_end) of the second pulse,
//    and the master does not supply the vector (rsp_drive 0).
//  - Slave: ICW3 bits 2-0 are its ID. It freezes its highest request at the
//    first INTA; on the second INTA, if cas_in equals its ID, it sets that ISR
//    bit and supplies the vector (rsp_drive 1). interrupt_request is its INT.
//  - SFNM (ICW4 bit 4) is accepted in a master only: a request on an input
//    with a slave is not blocked by that input's own ISR bit.
// rsp_drive comes with every response: 1 only for an INTA response that puts
// rdata on the data bus (the second pulse of a single chip, of a master on a
// non-cascaded input, or of the addressed slave).
/* verilator lint_off DECLFILENAME */
module palim_pic8259_core #(parameter integer CASCADE=0)(
 input wire clk,bus_reset,system_reset,input wire [7:0] irq,
 input wire valid,output wire ready,input wire write,address,inta,input wire [7:0] wdata,
 output reg rsp_valid,input wire rsp_ready,output reg [7:0] rdata,output reg error,rsp_inta,
 input wire inta_end,output wire interrupt_request,
 output reg [7:0] irr,isr,imr,output reg initialized,output reg [1:0] ack_phase,
 output reg [31:0] operations,acknowledges,
 input wire sp,input wire [2:0] cas_in,output reg [2:0] cas_out,output reg cas_drive,
 output reg rsp_drive
);
 reg [7:0] previous_irq;
 reg [4:0] vector_base;
 reg [2:0] lowest,selected;
 reg selected_valid,level_mode,auto_eoi,rotate_auto,special_mask,read_isr,poll;
 // Poll command: the priority resolved at the WR of the OCW3 is frozen until
 // the RD that returns it (data sheet p.16, "frozen from WR to RD").
 reg poll_found;reg [2:0] poll_winner;
 // The poll read acknowledges: INT falls for a clock before it shows a request
 // that waits, so an edge triggered master sees it.
 reg polled;
 reg [2:0] init_state;
 reg cascade_mode,buffered,buffer_master,sfnm;reg [7:0] icw3;
 wire slave=cascade_mode && !(buffered ? buffer_master:sp);
 wire [7:0] slave_inputs=cascade_mode && !slave ? icw3:8'h00;
 wire [7:0] fully_nested=sfnm ? slave_inputs:8'h00;
 wire addressed=cas_in==icw3[2:0];
 wire drive=ack_phase==1 && (slave ? addressed:!cas_drive);
 wire [7:0] requests=level_mode ? irq : ((irr | (irq & ~previous_irq)) & irq);
 // Special mask mode: the non-specific EOI skips the masked levels (p.15), and
 // every request that is not masked interrupts, whatever is in service (p.16).
 wire [7:0] service_mask=isr & (special_mask ? ~imr:8'hff);
 reg found,blocked;reg [2:0] winner;integer i;reg [2:0] j;
 always @*begin
  found=0;blocked=0;winner=7;
  for(i=0;i<8;i=i+1)begin
   j=lowest+3'd1+3'(i); // three bits: wraps modulo 8
   if(service_mask[j] && !fully_nested[j])blocked=1;
   if(!found && (special_mask || !blocked) && requests[j] && !imr[j])begin winner=j;found=1;end
   if(service_mask[j])blocked=1;
  end
 end
 function automatic [3:0] highest(input [7:0] bits,input [2:0] bottom);
  integer n;reg [2:0] k;begin highest=0;
   for(n=7;n>=0;n=n-1)begin k=bottom+3'd1+3'(n);if(bits[k])highest={1'b1,k};end
  end
 endfunction
 wire [3:0] eoi_level=highest(service_mask,lowest);
 // ICW4: SFNM only in a cascade master (BUF ? M/S : sp).
 wire sfnm_allowed=cascade_mode && (wdata[3] ? wdata[2]:sp);
 assign interrupt_request=initialized && ack_phase==0 && found && !polled && !bus_reset && !system_reset;
 assign ready=!rsp_valid && !bus_reset && !system_reset;
 wire accept=valid && ready;
 always @(posedge clk)begin
  previous_irq<=irq;polled<=0;
  if(bus_reset || system_reset)begin
   irr<=0;isr<=0;imr<=8'hff;initialized<=0;init_state<=0;ack_phase<=0;
   vector_base<=0;lowest<=7;selected<=7;selected_valid<=0;
   level_mode<=0;auto_eoi<=0;rotate_auto<=0;special_mask<=0;read_isr<=0;poll<=0;poll_found<=0;poll_winner<=0;
   previous_irq<=irq;
   cascade_mode<=0;buffered<=0;buffer_master<=0;sfnm<=0;icw3<=8'h07;cas_out<=0;cas_drive<=0;
  end else begin
   if(initialized)irr<=requests;else irr<=0;
   if(inta_end && ack_phase==2)begin
    ack_phase<=0;cas_drive<=0;cas_out<=0;
    if(auto_eoi && selected_valid)begin isr[selected]<=0;if(rotate_auto)lowest<=selected;end
   end
   if(accept)begin
    if(inta)begin
     if(!initialized || ack_phase==2)begin end // Error response; no state mutation.
     else if(ack_phase==0)begin
      selected<=winner;selected_valid<=found;ack_phase<=1;
      if(found && !slave)begin isr[winner]<=1;irr[winner]<=0;end
      if(slave_inputs[winner])begin cas_out<=winner;cas_drive<=1;end
     end else begin
      ack_phase<=2;
      if(slave && addressed && selected_valid)begin isr[selected]<=1;irr[selected]<=0;end
      if(slave && !addressed)selected_valid<=0;
     end
    end else if(write)begin
     if(!address && wdata[4])begin
      irr<=0;isr<=0;imr<=0;initialized<=0;ack_phase<=0;lowest<=7;
      special_mask<=0;read_isr<=0;poll<=0;auto_eoi<=0;rotate_auto<=0;
      level_mode<=wdata[3];init_state<=wdata[0] && (wdata[1] || CASCADE!=0) ? 3'd1:3'd7;
      cascade_mode<=CASCADE!=0 && !wdata[1];icw3<=8'h07;cas_out<=0;cas_drive<=0;
     end else if(address && init_state==1)begin vector_base<=wdata[7:3];init_state<=cascade_mode ? 3'd3:3'd2;end
     else if(address && init_state==3)begin icw3<=wdata;init_state<=2;end
     else if(address && init_state==2)begin
      init_state<=0;auto_eoi<=wdata[1];initialized<=wdata[0] && (!wdata[4] || sfnm_allowed);
      buffered<=wdata[3];buffer_master<=wdata[2];sfnm<=wdata[4];
     end else if(initialized && address)imr<=wdata;
     else if(initialized && wdata[3])begin
      if(wdata[6])special_mask<=wdata[5];
      if(wdata[1])read_isr<=wdata[0];
      if(wdata[2])begin poll<=1;poll_found<=found;poll_winner<=winner;end
     end else if(initialized)case(wdata[7:5])
      0:rotate_auto<=0;
      1,5:if(eoi_level[3])begin isr[eoi_level[2:0]]<=0;if(wdata[7])lowest<=eoi_level[2:0];end
      2:begin end
      3,7:begin isr[wdata[2:0]]<=0;if(wdata[7])lowest<=wdata[2:0];end
      4:rotate_auto<=1;
      6:lowest<=wdata[2:0];
     endcase
    end else if(initialized && !address && poll)begin
     poll<=0;if(poll_found)begin isr[poll_winner]<=1;irr[poll_winner]<=0;polled<=1;end
    end
   end
  end
  if(bus_reset)begin rsp_valid<=0;rdata<=0;error<=0;rsp_inta<=0;rsp_drive<=0;operations<=0;acknowledges<=0;end
  else begin
   if(rsp_valid && rsp_ready)rsp_valid<=0;
   if(accept)begin
    rsp_valid<=1;rsp_inta<=inta;rdata<=0;error<=0;rsp_drive<=0;
    if(inta)begin
     acknowledges<=acknowledges+1'b1;rdata<=drive ? {vector_base,selected}:8'hff;
     rsp_drive<=initialized && drive;
     if(!initialized || ack_phase==2)error<=1;
    end else begin
     operations<=operations+1'b1;
     if(write)begin
      if(!address && wdata[4])begin if((!wdata[1] && CASCADE==0) || !wdata[0])error<=1;end
      else if(address && init_state==1)begin end
      else if(address && init_state==3)begin end
      else if(address && init_state==2)begin if(!wdata[0] || (wdata[4] && !sfnm_allowed))error<=1;end
      else if(!initialized)error<=1;
     end else if(!initialized)begin rdata<=8'hff;error<=1;end
     else if(address)rdata<=imr;
     else if(poll)rdata<=poll_found ? {1'b1,4'b0,poll_winner}:8'b0;
     else rdata<=read_isr ? isr:irr;
    end
   end
  end
 end
endmodule
/* verilator lint_on DECLFILENAME */
