// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
`timescale 1ns/1ps
// palim_ds1287 with COMPACT=1 against COMPACT=0, clock by clock. Both get the
// same strobes, in clocks with busy low; in every such clock ad_out, irq, uip,
// sqw and address must be equal. The countdown chain of both is moved close to
// the next update so that a second takes a few ticks. Times lie around every
// carry of the calendar, or are raw bytes; modes, rates, alarms, daylight
// saving, SET, the divider codes and resets are random.
// +rounds, +seed.
module ds1287_compact_tb;
 reg clk=0;always #5 clk=!clk;
 reg reset=0,tick=0,as=0,rd=0,wr=0;reg [7:0] d=0;
 wire [7:0] q0,q1;wire i0,i1,u0,u1,s0,s1,busy;wire [5:0] a0,a1;
 palim_ds1287 #(.COMPACT(0)) dut0(.clk(clk),.reset(reset),.tick32768(tick),.as_strobe(as),.rd_strobe(rd),.wr_strobe(wr),.ad_in(d),.ad_out(q0),
  .image_address(a0),.image_data(),.irq(i0),.uip(u0),.sqw(s0),.address(a0),.busy());
 palim_ds1287 #(.COMPACT(1)) dut1(.clk(clk),.reset(reset),.tick32768(tick),.as_strobe(as),.rd_strobe(rd),.wr_strobe(wr),.ad_in(d),.ad_out(q1),
  .image_address(a1),.image_data(),.irq(i1),.uip(u1),.sqw(s1),.address(a1),.busy(busy));
 integer rounds,seed,round=0,n,div=0,gap=40,compared=0,updates=0,alarms=0,longest=0,held=0,k;reg [31:0] r;reg was=0;
 function automatic [31:0] rnd(input integer x);begin rnd=$urandom(seed);seed=seed+1;end endfunction
 always @(negedge clk)begin div=div+1;tick=0;if(div>=gap)begin div=0;tick=1;end end
 always @(posedge clk)begin
  #4;
  if(!busy)begin
   held=0;compared=compared+1;
   if({q0,i0,u0,s0,a0}!=={q1,i1,u1,s1,a1})begin
    $display("FAIL round %0d index %0d data %h/%h irq %b/%b uip %b/%b sqw %b/%b A %h B %h",round,a0,q0,q1,i0,i1,u0,u1,s0,s1,dut0.direct.reg_a,dut0.direct.reg_b);$fatal(1);end
  end else begin held=held+1;if(held>longest)longest=held;end
  if(dut0.direct.uf&&!was)updates=updates+1;was=dut0.direct.uf;
 end
 task idle;begin @(negedge clk);#1;while(busy)begin @(negedge clk);#1;end end endtask
 task out(input [7:0] i,input [7:0] v);begin idle;d=i;as=1;@(posedge clk);#1 as=0;idle;d=v;wr=1;@(posedge clk);#1 wr=0;end endtask
 task in(input [7:0] i);begin idle;d=i;as=1;@(posedge clk);#1 as=0;idle;rd=1;@(posedge clk);#1 rd=0;end endtask
 task near;input integer ticks;begin idle;dut0.direct.phase=-ticks;dut1.compact.chip.phase=-ticks;end endtask
 function automatic [7:0] e(input integer v,input bin);e=bin?8'(v):8'((v/10)*16+v%10);endfunction
 function automatic [7:0] pick(input [31:0] x,input integer top,input integer low);pick=x[0]?8'(top):x[1]?8'(low):x[2]?8'(top-1):8'(low+x[30:8]%(top-low+1));endfunction
 reg [7:0] b;reg bin;
 // One update at hh:59:59 of the given day.
 task second(input integer hh,dd,mm,yy,ww);begin
  out(0,e(59,bin));out(2,e(59,bin));if(dut0.direct.ram[4]!==e(hh,bin))out(4,e(hh,bin));out(6,8'(ww));out(7,e(dd,bin));out(8,e(mm,bin));out(9,e(yy,bin));
  near(1);repeat(gap*11)@(negedge clk);
 end endtask
 integer h,mo;
 initial begin:guard integer last;last=-1;forever begin #400000000;if(round==last)begin $display("FAIL stuck");$fatal(1);end last=round;end end
 initial begin
  if(!$value$plusargs("rounds=%d",rounds))rounds=4000;
  if(!$value$plusargs("seed=%d",seed))seed=1;
  repeat(4)@(negedge clk);
  for(n=0;n<64;n=n+1)in(8'(n));
  // Every month end in every kind of year, both data modes; then the October
  // change twice in one night, and each rate over two of its periods.
  for(k=0;k<2;k=k+1)begin
   bin=k[0];out(10,8'h26);out(11,{5'b0,bin,2'b10});
   for(h=0;h<100;h=h+(h<24||h>95?1:9))for(mo=1;mo<=12;mo=mo+1)if(h<24||mo==2)for(n=28;n<32;n=n+1)begin
    second(23,n,mo,h,3);for(integer j=6;j<10;j=j+1)in(8'(j));
   end
   out(11,{5'b0,bin,2'b11});
   for(n=24;n<32;n=n+1)begin
    second(1,n,10,90,1);in(4);second(1,n,10,90,1);in(4);second(1,n,10,90,1);in(4);
    second(1,n-23,4,90,1);in(4);second(1,n-23,4,90,2);in(4);
   end
  end
  out(11,8'h48);
  for(n=0;n<16;n=n+1)begin out(10,8'h20|8'(n));idle;dut0.direct.phase=15'h7fc0;dut1.compact.chip.phase=15'h7fc0;
   repeat(n<3||n>9?600:n<8?200:900)begin @(negedge clk);repeat(gap)@(negedge clk);if(n%3==0)in(12);end in(12);end
  // SET cleared 0 to 9 ticks after the time of the rise of UIP.
  out(10,8'h26);
  for(n=0;n<10;n=n+1)begin
   out(11,8'h82);idle;dut0.direct.phase=15'(n);dut1.compact.chip.phase=15'(n);out(11,8'h02);
   if(u0!==(dut0.direct.phase<8))begin $display("FAIL SET cleared at %0d: UIP %b",n,u0);$fatal(1);end
   in(10);repeat(gap*12)@(negedge clk);in(0);
  end
  for(round=0;round<rounds;round=round+1)begin
   r=rnd(0);gap=36+r[3:0];
   // Half the rounds with daylight saving on.
   b={1'b1,r[4]&&r[5],r[7:6],r[8],r[11:9]};bin=b[2];if(round<64)b[3:0]=4'(round);bin=b[2];
   if(r[12])out(11,b);
   // A round in eight writes the time without SET.
   if(r[15:13]!=0&&!r[12])out(11,b);
   r=rnd(0);
   if(r[2:0]==0)for(n=0;n<10;n=n+1)begin k=rnd(0);if(n!=8&&(n!=4||b[1]))out(8'(n),k[7:0]);end
   else begin
    mo=r[4:3]==0?(b[0]?4:2):r[4:3]==1?(b[0]?10:12):1+rnd(0)%12;
    out(0,e(pick(rnd(0),59,0),bin));out(2,e(pick(rnd(0),59,0),bin));
    k=rnd(0);h=(b[0]&&k[1:0]!=0)?1:(k[2]?(k[3]?23:11):k[31:8]%24);
    out(4,b[1]?e(h,bin):{h>=12,7'(e(h%12==0?12:h%12,bin))});
    k=rnd(0);out(6,b[0]&&k[1:0]!=0?8'd1:8'(1+k[31:8]%7));
    k=rnd(0);out(7,e(k[2:0]==0?1:k[2:0]==1?7:k[2:0]==2?8:k[2:0]==3?24+k[4]:k[2:0]<7?28+k[5:4]:1+k[31:8]%31,bin));
    out(8,e(mo,bin));k=rnd(0);out(9,e(k[0]?99:k[31:8]%100,bin));
   end
   // Alarm bytes: don't care, or close to the time.
   for(n=1;n<6;n=n+2)begin k=rnd(0);out(8'(n),k[0]?{2'b11,k[7:2]}:k[1]?e(k[31:8]%60,bin):dut0.direct.ram[n-1]);end
   k=rnd(0);out(8'(14+k[5:0]%50),k[15:8]);
   k=rnd(0);out(10,{k[9]&&k[8]&&k[7]?k[6:4]:3'b010,k[3:0]}|{k[10],7'b0});
   if(rnd(0)%4!=0)out(11,b&8'h7f);
   for(k=0;k<1+round%4;k=k+1)begin
    r=rnd(0);near(1+r[2:0]);
    for(n=0;n<2+r[8:5];n=n+1)begin
     r=rnd(0);
     case(r[3:0])
      0:in(12);
      1:begin idle;repeat(r[10:4])@(negedge clk);end
      2:out({r[15:14],r[13:8]|6'd16},r[31:24]);
      3:if(r[6:4]==0)out(11,r[15:8]|8'(bin<<2));
      4:if(r[6:4]==0)out(10,r[15:8]);
      5:if(r[7:4]==0)begin idle;reset=1;d=8'(r[31:24]);as=r[8];wr=r[9];rd=r[10];@(posedge clk);#1 as=0;wr=0;rd=0;repeat(r[13:11])@(negedge clk);reset=0;end
      6:in(8'd10);7:out(13,r[15:8]);8:out(12,r[15:8]);
      default:in(8'(r[31:8]%10));
     endcase
    end
    // The rest of the chain up to after the update, then every byte.
    repeat(gap*17)@(negedge clk);
    for(n=0;n<14;n=n+1)in(8'(n));
   end
   if(dut0.direct.af)alarms=alarms+1;
   if(round%64==0)for(n=0;n<64;n=n+1)in(8'(n));
  end
  if(updates<rounds/2)begin $display("FAIL only %0d updates",updates);$fatal(1);end
  $display("PASS compact DS1287: %0d clocks compared, %0d updates in %0d rounds, longest busy %0d clocks",compared,updates,rounds,longest);$finish;
 end
endmodule
