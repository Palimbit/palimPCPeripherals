// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
`timescale 1ns/1ps
// palim_at_dma with COMPACT=1 against COMPACT=0. Each round programs both
// pairs alike (modes, addresses, counts, commands, masks, requests), raises
// the same device requests and lets both come to rest. The transfers (channel,
// type, address, T/C), every register read and the fault flag must be equal.
// Each device drops its request after its own number of transfers.
// +rounds, +seed.
module dma_compact_tb;
 reg clk=0,reset=1;always #5 clk=!clk;
 reg [2:0] div=0;always @(posedge clk)div<=div+1'b1;wire tick=div==0;
 reg io_write=0;reg [9:0] io_address=0;reg [7:0] io_wdata=0;reg [1:0] io_valid=0;
 wire [1:0] io_ready,io_rv,io_err,hrq,tv,rr,tc,fault,word;wire [7:0] rd[0:1],mask[0:1];wire [15:0] cmd[0:1];
 wire [23:0] ta[0:1];wire [2:0] tch[0:1];wire [1:0] tty[0:1];
 reg [1:0] grant=0,rsp=0;integer lat[0:1];integer need[0:1][0:7];
 reg [40:0] log[0:1][0:65535];integer n[0:1];integer rest=0,since=0;reg [7:0] got[0:1];reg goterr[0:1];
 integer total=0,reads=0,tcs=0;
 genvar g;generate for(g=0;g<2;g=g+1)begin:u
  reg accepted=0,free=1;
  wire [7:0] dreq;genvar c;for(c=0;c<8;c=c+1)assign dreq[c]=need[g][c]>0;
  palim_at_dma #(.COMPACT(g)) dut(.clk(clk),.reset(reset),.abort(1'b0),.tick(tick),
   .io_valid(io_valid[g]),.io_ready(io_ready[g]),.io_write(io_write),.io_address(io_address),.io_wdata(io_wdata),
   .io_rsp_valid(io_rv[g]),.io_rsp_ready(1'b1),.io_rdata(rd[g]),.io_error(io_err[g]),
   .dreq(dreq),.eop_n(1'b1),.hrq(hrq[g]),.grant(grant[g]),.transfer_valid(tv[g]),.transfer_ready(free),
   .transfer_address(ta[g]),.transfer_word(word[g]),.transfer_channel(tch[g]),.transfer_type(tty[g]),
   .transfer_rsp_valid(rsp[g]),.transfer_rsp_ready(rr[g]),.transfer_error(1'b0),.busy(),.dack_n(),.tc_pulse(tc[g]),
   .fault(fault[g]),.transfers(),.io_operations(),.refresh_page(),.address_probe(),.count_probe(),.page_probe(),
   .mask_probe(mask[g]),.command_probe(cmd[g]));
  always @(posedge clk)begin
   grant[g]<=hrq[g];accepted<=rsp[g]&&rr[g];
   if(io_valid[g]&&io_ready[g])io_valid[g]<=0;
   if(io_rv[g])begin got[g]<=rd[g];goterr[g]<=io_err[g];end
   if(tv[g]&&free)begin
    if(n[g]<65536)log[g][n[g]]={12'b0,word[g],tch[g],tty[g],ta[g]};lat[g]=5+total%4;
    if(need[g][tch[g]]>0)need[g][tch[g]]=need[g][tch[g]]-1;
   end else if(lat[g]>1)begin lat[g]=lat[g]-1;if(lat[g]==1)rsp[g]<=1;end
   else if(rsp[g]&&rr[g])begin rsp[g]<=0;lat[g]=0;n[g]=n[g]+1;end
   free<=lat[g]==0;
   // T/C belongs to the transfer that has just been answered.
   if(accepted&&tc[g]&&n[g]<=65536)log[g][n[g]-1][40]=1;
   if(tc[g]&&!accepted)begin $display("FAIL late T/C %0d",g);$fatal(1);end
  end
 end endgenerate
 always @(posedge clk)since<=rsp!=0?0:since+1;
 always @(posedge clk)rest<=(hrq!=0||rsp!=0||lat[0]!=0||lat[1]!=0)?0:rest+1;
 integer round=0;
 initial begin:guard integer last;last=-1;forever begin #100000000;
  if(round==last)begin $display("FAIL round %0d stuck: hrq %b busy io %b/%b lat %0d %0d rsp %b mask %h %h cmd %h",round,hrq,io_valid,io_ready,lat[0],lat[1],rsp,mask[0],mask[1],cmd[0]);$fatal(1);end
  last=round;end end
 integer rounds,seed,k,i;reg [31:0] r;
 function automatic [31:0] rnd(input integer d);begin rnd=$urandom(seed);seed=seed+1;end endfunction
 task io(input w,input [9:0] a,input [7:0] d);begin
  @(negedge clk);io_write=w;io_address=a;io_wdata=d;io_valid=3;
  while(io_valid!=0)@(negedge clk);repeat(3)@(negedge clk);
  if(got[0]!==got[1]||goterr[0]!==goterr[1])begin $display("FAIL round %0d io %h write %b: %h/%h error %b/%b",round,a,w,got[0],got[1],goterr[0],goterr[1]);$fatal(1);end
  reads=reads+!w;
 end endtask
 function automatic [9:0] port(input integer chip,input integer r);port=chip?10'h0c0+10'(2*r):10'(r);endfunction
 task check;begin
  if(n[0]!=n[1]||fault[0]!==fault[1]||mask[0]!==mask[1]||cmd[0]!==cmd[1])begin
   $display("FAIL round %0d: transfers %0d/%0d fault %b mask %h/%h",round,n[0],n[1],fault,mask[0],mask[1]);$fatal(1);end
  for(i=0;i<n[0]&&i<65536;i=i+1)begin
   if(log[0][i]!==log[1][i])begin $display("FAIL round %0d transfer %0d: %h/%h",round,i,log[0][i],log[1][i]);$fatal(1);end
   tcs=tcs+log[0][i][40];
  end
  total=total+n[0];n[0]=0;n[1]=0;
 end endtask
 initial begin
  for(k=0;k<8;k=k+1)begin need[0][k]=0;need[1][k]=0;end
  lat[0]=0;lat[1]=0;n[0]=0;n[1]=0;
  if(!$value$plusargs("rounds=%d",rounds))rounds=2000;
  if(!$value$plusargs("seed=%d",seed))seed=1;
  repeat(4)@(negedge clk);reset=0;
  for(round=0;round<rounds;round=round+1)begin
   r=rnd(0);
   if(r[4:0]==0)begin io(1,port(r[5],13),0);end
   // The pages.
   r=rnd(0);io(1,10'h080+10'(r[3:0]),r[15:8]);io(1,10'h080+10'(r[7:4]),r[23:16]);io(0,10'h080+10'(r[27:24]),0);io(0,10'h080+10'(r[3:0]),0);
   for(k=0;k<2;k=k+1)begin
    r=rnd(0);
    // Bit 7 (DACK sense) would break the cascade of the pair: always 0.
    if(r[3:0]==0)io(1,port(k,8),{1'b0,1'b0,1'b0,r[10],1'b0,r[11]&&r[12]&&r[13],2'b0});
    else if(r[3:0]==1)io(1,port(k,8),{3'b0,r[10],4'b0});
    for(i=0;i<4;i=i+1)begin
     // A software request left on a channel that becomes a cascade never ends.
     io(1,port(k,9),8'(i));
     r=rnd(0);
     begin
      // Channel 4 always cascades, as the pair is wired.
      io(1,port(k,11),{(k==1&&i==0)?2'b11:r[11:10],r[12],r[13],r[15:14]==3?2'b01:r[15:14],2'(i)});
      if(r[19:16]!=0)io(1,port(k,12),0);
      io(1,port(k,2*i),r[24:17]);io(1,port(k,2*i),r[31:24]);
      r=rnd(0);io(1,port(k,12),0);io(1,port(k,2*i+1),{3'b0,r[4:0]});io(1,port(k,2*i+1),r[9:5]==0?8'h01:8'h00);
      if(r[15:10]==0)io(1,port(k,2*i),r[23:16]);
     end
    end
    r=rnd(0);if(r[1:0]==0)io(1,port(k,14),0);else if(r[1:0]==1)io(1,port(k,15),{4'b0,r[7:4]&r[11:8]});else io(1,port(k,10),{5'b0,1'b0,r[9:8]});
   end
   r=rnd(0);
   @(negedge clk);
   // Device requests all rise at once, or one software request goes in: the
   // two together would race by the clock an I/O access takes.
   for(k=0;k<8;k=k+1)if(r[k]&&k!=4&&r[9:8]!=0)begin i=1+(r[31:16]>>k)%25;need[0][k]=i;need[1][k]=i;end
   if(r[9:8]==0)io(1,port(r[10],9),{5'b0,1'b1,r[13:12]});
   // A channel in cascade mode holds the bus until its request goes.
   rest=0;since=0;while(rest<150&&since<3000)@(negedge clk);
   for(k=0;k<8;k=k+1)begin need[0][k]=0;need[1][k]=0;end
   rest=0;while(rest<60)@(negedge clk);
   check;
   for(k=0;k<2;k=k+1)for(i=0;i<16;i=i+1)if(i!=13||1)begin io(0,port(k,i),0);if(i<8)io(0,port(k,i),0);end
   rest=0;while(rest<60)@(negedge clk);check;
  end
  $display("PASS compact DMA pair: %0d transfers, %0d T/C, %0d register reads equal in %0d rounds",total,tcs,reads,rounds);$finish;
 end
endmodule
