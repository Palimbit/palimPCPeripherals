// SPDX-License-Identifier: GPL-3.0-or-later
// Frozen copy of rtl/chips/palim_pic8259.sv at 8152bfa (sha256 8ac7b6e0...97facf),
// module renamed to palim_pic8259_previous. Reference for the cycle equivalence tests only; do not edit.
// Original functional single 8259A for PC1512. No cascade or MCS-80 vectoring.
// IRQs enter this block already synchronized to clk. INTA requests are complete
// transactions; inta_end marks the physical pulse release (AEOI trailing edge).
module palim_pic8259_previous(
 input wire clk,bus_reset,system_reset,input wire [7:0] irq,
 input wire valid,output wire ready,input wire write,address,inta,input wire [7:0] wdata,
 output reg rsp_valid,input wire rsp_ready,output reg [7:0] rdata,output reg error,rsp_inta,
 input wire inta_end,output wire interrupt_request,
 output reg [7:0] irr,isr,imr,output reg initialized,output reg [1:0] ack_phase,
 output reg [31:0] operations,acknowledges
);
 reg [7:0] previous_irq;
 reg [4:0] vector_base;
 reg [2:0] lowest,selected;
 reg selected_valid,level_mode,auto_eoi,rotate_auto,special_mask,read_isr,poll;
 reg [2:0] init_state;
 wire [7:0] requests=level_mode ? irq : ((irr | (irq & ~previous_irq)) & irq);
 wire [7:0] service_mask=isr & (special_mask ? ~imr:8'hff);
 reg found,blocked;reg [2:0] winner;integer i;reg [2:0] j;
 always @*begin
  found=0;blocked=0;winner=7;
  for(i=0;i<8;i=i+1)begin
   j=lowest+3'd1+3'(i); // three bits: wraps modulo 8
   if(service_mask[j])blocked=1;
   if(!found && !blocked && requests[j] && !imr[j])begin winner=j;found=1;end
  end
 end
 function automatic [3:0] highest(input [7:0] bits,input [2:0] bottom);
  integer n;reg [2:0] k;begin highest=0;
   for(n=7;n>=0;n=n-1)begin k=bottom+3'd1+3'(n);if(bits[k])highest={1'b1,k};end
  end
 endfunction
 wire [3:0] eoi_level=highest(service_mask,lowest);
 assign interrupt_request=initialized && ack_phase==0 && found && !bus_reset && !system_reset;
 assign ready=!rsp_valid && !bus_reset && !system_reset;
 wire accept=valid && ready;
 always @(posedge clk)begin
  previous_irq<=irq;
  if(bus_reset || system_reset)begin
   irr<=0;isr<=0;imr<=8'hff;initialized<=0;init_state<=0;ack_phase<=0;
   vector_base<=0;lowest<=7;selected<=7;selected_valid<=0;
   level_mode<=0;auto_eoi<=0;rotate_auto<=0;special_mask<=0;read_isr<=0;poll<=0;
   previous_irq<=irq;
  end else begin
   if(initialized)irr<=requests;else irr<=0;
   if(inta_end && ack_phase==2)begin
    ack_phase<=0;
    if(auto_eoi && selected_valid)begin isr[selected]<=0;if(rotate_auto)lowest<=selected;end
   end
   if(accept)begin
    if(inta)begin
     if(!initialized || ack_phase==2)begin end // Error response; no state mutation.
     else if(ack_phase==0)begin
      selected<=winner;selected_valid<=found;ack_phase<=1;
      if(found)begin isr[winner]<=1;irr[winner]<=0;end
     end else ack_phase<=2;
    end else if(write)begin
     if(!address && wdata[4])begin
      irr<=0;isr<=0;imr<=0;initialized<=0;ack_phase<=0;lowest<=7;
      special_mask<=0;read_isr<=0;poll<=0;auto_eoi<=0;rotate_auto<=0;
      level_mode<=wdata[3];init_state<=wdata[1] && wdata[0] ? 3'd1:3'd7;
     end else if(address && init_state==1)begin vector_base<=wdata[7:3];init_state<=2;end
     else if(address && init_state==2)begin
      init_state<=0;auto_eoi<=wdata[1];initialized<=wdata[0] && !wdata[4];
     end else if(initialized && address)imr<=wdata;
     else if(initialized && wdata[3])begin
      if(wdata[6])special_mask<=wdata[5];
      if(wdata[1])read_isr<=wdata[0];
      if(wdata[2])poll<=1;
     end else if(initialized)case(wdata[7:5])
      0:rotate_auto<=0;
      1,5:if(eoi_level[3])begin isr[eoi_level[2:0]]<=0;if(wdata[7])lowest<=eoi_level[2:0];end
      2:begin end
      3,7:begin isr[wdata[2:0]]<=0;if(wdata[7])lowest<=wdata[2:0];end
      4:rotate_auto<=1;
      6:lowest<=wdata[2:0];
     endcase
    end else if(initialized && !address && poll)begin
     poll<=0;if(found)begin isr[winner]<=1;irr[winner]<=0;end
    end
   end
  end
  if(bus_reset)begin rsp_valid<=0;rdata<=0;error<=0;rsp_inta<=0;operations<=0;acknowledges<=0;end
  else begin
   if(rsp_valid && rsp_ready)rsp_valid<=0;
   if(accept)begin
    rsp_valid<=1;rsp_inta<=inta;rdata<=0;error<=0;
    if(inta)begin
     acknowledges<=acknowledges+1'b1;rdata<=ack_phase==1 ? {vector_base,selected}:8'hff;
     if(!initialized || ack_phase==2)error<=1;
    end else begin
     operations<=operations+1'b1;
     if(write)begin
      if(!address && wdata[4])begin if(!wdata[1] || !wdata[0])error<=1;end
      else if(address && init_state==1)begin end
      else if(address && init_state==2)begin if(!wdata[0] || wdata[4])error<=1;end
      else if(!initialized)error<=1;
     end else if(!initialized)begin rdata<=8'hff;error<=1;end
     else if(address)rdata<=imr;
     else if(poll)rdata<=found ? {1'b1,4'b0,winner}:8'b0;
     else rdata<=read_isr ? isr:irr;
    end
   end
  end
 end
endmodule
