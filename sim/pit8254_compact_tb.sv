// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
`timescale 1ns/1ps
// palim_pit8254 with COMPACT=1 against COMPACT=0 with the same accesses, CLK
// and GATE. Each access goes to both in the same clock. In every CLK period
// the three OUT are compared once the turn of the pulse is over, with the
// counting elements, and every byte read is compared. OUT must change a fixed number of clocks after the
// pulse when no access is under way, and at once when GATE falls in modes 2
// and 3. First every mode in binary and BCD with every small count, RW format
// and GATE pattern; then random traffic, with accesses right before, in and
// right after the clock of a pulse.
// +rounds, +seed, +common=1 (one CLK for the three counters).
module pit8254_compact_tb;
 reg clk=0;always #5 clk=!clk;
 reg reset=1,valid=0,write=0;reg [1:0] a=0;reg [7:0] d=0;reg [2:0] tick=0,gate=7;
 wire [1:0] ready,rv,err;wire [7:0] q[0:1];wire [2:0] out[0:1];wire [31:0] ops[0:1];
 genvar g;generate for(g=0;g<2;g=g+1)begin:u
  palim_pit8254 #(.COMPACT(g)) dut(.clk(clk),.reset(reset),.valid(valid),.ready(ready[g]),.write(write),.address(a),.wdata(d),
   .rsp_valid(rv[g]),.rsp_ready(1'b1),.rdata(q[g]),.error(err[g]),.clk_tick(tick),.gate(gate),.out(out[g]),.operations(ops[g]),.count_probe(),.status_probe());
 end endgenerate
 wire [15:0] ce[0:2];generate for(g=0;g<3;g=g+1)assign ce[g]={u[1].dut.compact.chip.bytes[8*g+1],u[1].dut.compact.chip.bytes[8*g]};endgenerate
 integer rounds,seed,common,round=0,n,k,compared=0,reads=0,edges=0,since[0:2],when_[0:2],quiet=0,period=40,div[0:2],skew;reg [31:0] r;
 reg [2:0] last0=0,last1=0,fell=0;
 reg [7:0] got[0:1];
 reg [7:0] ctrl[0:2];initial begin ctrl[0]=8'h30;ctrl[1]=8'h70;ctrl[2]=8'hb0;end
 function automatic [31:0] rnd(input integer x);begin rnd=$urandom(seed);seed=seed+1;end endfunction
 initial begin for(k=0;k<3;k=k+1)begin since[k]=0;when_[k]=0;div[k]=0;end end
 // CLK of the three counters, 40 to 47 clocks apart.
 always @(negedge clk)for(k=0;k<3;k=k+1)begin
  div[k]=div[k]+1;tick[k]=0;
  if(div[k]>=period&&!reset)begin tick[k]=1;div[k]=common||k==0?0:-(round*k%3);end
  if(common)begin if(k>0)begin tick[k]=tick[0];div[k]=0;end end
 end
 always @(posedge clk)begin
  for(k=0;k<3;k=k+1)since[k]<=tick[k]?0:since[k]+1;
  // Clocks without an access of either.
  quiet<=valid||!ready[1]||reset?0:quiet+1;
  if(rv[0])got[0]<=q[0];if(rv[1])got[1]<=q[1];
  #1;
  for(k=0;k<3;k=k+1)begin
   if(since[k]==period-3&&quiet>1)begin
    compared=compared+1;
    if(out[0][k]!==out[1][k])begin $display("FAIL round %0d out%0d %b/%b mode %0d gate %b",round,k,out[0][k],out[1][k],ctrl[k][3:1],gate[k]);$fatal(1);end
    if(ce[k]!==u[0].dut.count_probe[16*k+:16])begin $display("FAIL round %0d CE%0d %h/%h ctrl %b gate %b",round,k,u[0].dut.count_probe[16*k+:16],ce[k],ctrl[k],gate[k]);$fatal(1);end
   end
   if(out[1][k]!==last1[k]&&!reset)begin
    edges=edges+1;
    // With no access near, one delay for each counter (one CLK for all) .
    if(common&&quiet>40&&fell==0)begin
     if(when_[k]==0)when_[k]=since[k];
     else if(when_[k]!=since[k])begin $display("FAIL round %0d out%0d %0d clocks after the pulse, before %0d",round,k,since[k],when_[k]);$fatal(1);end
    end
   end
   last1[k]=out[1][k];
  end
 end
 // +from, +to: rounds to print.
 integer from,to;initial begin if(!$value$plusargs("from=%d",from))from=1;if(!$value$plusargs("to=%d",to))to=0;end
 always @(posedge clk)if(round>=from&&round<=to)begin
  if(tick!=0)$display("%0d tick %b gate %b ce %h %h %h out %b/%b",$time/10,tick,gate,u[0].dut.direct.counters[0].counter.ce,u[0].dut.direct.counters[1].counter.ce,u[0].dut.direct.counters[2].counter.ce,out[0],out[1]);
  if(valid)$display("%0d write %b %0d %h",$time/10,write,a,d);if(rv[1])$display("%0d read %h/%h",$time/10,got[0],q[1]);
 end
 task io(input w,input [1:0] p,input [7:0] v);begin
  @(negedge clk);#1;while(ready!=3)begin @(negedge clk);#1;end
  valid=1;write=w;a=p;d=v;@(negedge clk);valid=0;
  repeat(2)@(negedge clk);while(ready!=3)@(negedge clk);
  if(w&&p==3&&v[7:6]!=3&&v[5:4]!=0)ctrl[v[7:6]]=v;
  if(!w)begin reads=reads+1;if(got[0]!==got[1])begin $display("FAIL round %0d read %0d: %h/%h ctrl %b",round,p,got[0],got[1],ctrl[p]);$fatal(1);end end
 end endtask
 task count(input [1:0] c,input [15:0] v);begin
  if(ctrl[c][4])io(1,c,v[7:0]);if(ctrl[c][5])io(1,c,v[15:8]);end endtask
 task readall(input [1:0] c);begin io(0,c,0);if(&ctrl[c][5:4])io(0,c,0);end endtask
 task pulses(input integer x);begin repeat(x)@(posedge tick[0]);end endtask
 // Each GATE moves once the turn of the pulse before is over.
 integer m;
 task gates(input [2:0] v);for(m=0;m<3;m=m+1)if(v[m]!=gate[m])begin @(negedge clk);while(since[m]<24||since[m]>35)@(negedge clk);
  fell=3'b1<<m;gate[m]=v[m];@(negedge clk);
  for(n=0;n<3;n=n+1)if(!gate[n]&&ctrl[n][2]&&out[1][n]!==1)begin $display("FAIL round %0d OUT%0d low with GATE low",round,n);$fatal(1);end
  @(negedge clk);fell=0;end endtask
 initial begin:guard integer was;was=-1;forever begin #200000000;if(round==was)begin $display("FAIL stuck round %0d",round);$fatal(1);end was=round;end end
 integer mode,bcd,v,f,c;reg [15:0] value;
 initial begin
  if(!$value$plusargs("rounds=%d",rounds))rounds=3000;
  if(!$value$plusargs("seed=%d",seed))seed=1;
  if(!$value$plusargs("common=%d",common))common=0;
  repeat(5)@(negedge clk);reset=0;
  for(k=0;k<3;k=k+1)readall(2'(k));
  // Directed.
  for(bcd=0;bcd<2;bcd=bcd+1)for(mode=0;mode<8;mode=mode+1)for(v=0;v<12;v=v+1)begin
   round=round+1;
   value=v<8?v:v==8?(bcd?16'h0100:16'h0100):v==9?(bcd?16'h1000:16'h1000):v==10?16'h0011:16'h0010;
   for(c=0;c<3;c=c+1)begin io(1,3,{2'(c),2'b11,3'(mode),1'(bcd)});count(2'(c),value+c*(v<8));end
   gates(3'b000);pulses(2);gates(3'b111);pulses(v<8?2*v+3:20);
   for(c=0;c<3;c=c+1)io(1,3,{2'(c),6'b0});io(1,3,8'hee);for(c=0;c<3;c=c+1)readall(2'(c));for(c=0;c<3;c=c+1)readall(2'(c));for(c=0;c<3;c=c+1)readall(2'(c));
   if(v>=8&&v<10)begin
    // Across a byte or digit boundary, or to the end of a wrap.
    pulses(12);io(1,3,8'hce);for(c=0;c<3;c=c+1)readall(2'(c));for(c=0;c<3;c=c+1)readall(2'(c));for(c=0;c<3;c=c+1)readall(2'(c));
   end
   for(c=0;c<3;c=c+1)count(2'(c),16'd5);gates(3'b010);pulses(3);gates(3'b111);pulses(9);gates(3'b101);pulses(1);gates(3'b111);pulses(5);
  end
  // A second latch before the first is read, and one strobe for a count even
  // when CE wraps (moved near zero).
  for(mode=4;mode<6;mode=mode+1)begin
   round=round+1;for(c=0;c<3;c=c+1)begin io(1,3,{2'(c),2'b11,3'(mode),1'b0});count(2'(c),3);end
   gates(0);pulses(1);gates(7);pulses(2);io(1,3,8'h00);pulses(1);io(1,3,8'h00);io(1,3,8'hde);readall(0);readall(0);pulses(5);
   if(common)begin while(since[0]!=30)@(negedge clk);
   u[0].dut.direct.counters[0].counter.ce=2;u[1].dut.compact.chip.bytes[0]=2;u[1].dut.compact.chip.bytes[1]=0;end pulses(6);
  end
  // A trigger before a control word is forgotten by it.
  round=round+1;k=period;period=47;
  for(c=0;c<3;c=c+1)begin
   gates(~(3'b1<<c));pulses(2);@(negedge clk);while(since[c]!=23)@(negedge clk);gate=7;@(negedge clk);
   io(1,3,{2'(c),6'b010010});io(1,2'(c),9);pulses(3);readall(2'(c));
  end
  period=k;
  // Random.
  for(n=0;n<3;n=n+1)io(1,3,{2'(n),6'b110100});
  for(round=1000;round<1000+rounds;round=round+1)begin
   r=rnd(0);period=40+r[31:29];c=r[1:0]%3;
   // Land an access next to a pulse in one round out of four.
   if(r[3:2]==0)begin skew=r[9:7]%5;while(since[c]!=period-4+skew&&!(since[c]>period-2))@(negedge clk);end
   case(r[6:4])
    0:begin r=rnd(0);io(1,3,{2'(c),r[5:4]==0?2'b11:r[5:4],r[3:0]});r=rnd(0);if(r[0])count(2'(c),{r[3:1]==0?8'h01:8'h00,4'b0,r[2]&&ctrl[c][0]?4'(r[7:4]%10):r[7:4]});end
    1:begin r=rnd(0);if(r[1])count(2'(c),r[0]?{8'h00,4'b0,4'(r[7:4]%10)}:{4'(r[7:4]%10),4'(r[11:8]%10),4'(r[15:12]%10),4'(r[19:16]%10)});else io(1,2'(c),{4'b0,4'(r[7:4]%10)});end
    2:readall(2'(c));3:io(0,2'(c),0);
    4:io(1,3,{2'(c),2'b00,r[13:10]});
    5:io(1,3,{2'b11,r[15:10]});
    6:gates(gate^(3'b1<<c));
    default:pulses(1+r[11:10]);
   endcase
   if(round%500==499)begin @(negedge clk);reset=1;repeat(3)@(negedge clk);reset=0;ctrl[0]=8'h30;ctrl[1]=8'h70;ctrl[2]=8'hb0;for(n=0;n<3;n=n+1)io(1,3,{2'(n),6'b110100});end
  end
  if(ops[0]!==ops[1])begin $display("FAIL operations");$fatal(1);end
  $display("PASS compact 8254: %0d OUT levels, %0d edges, %0d reads equal; delays %0d %0d %0d",compared,edges,reads,when_[0],when_[1],when_[2]);$finish;
 end
endmodule
