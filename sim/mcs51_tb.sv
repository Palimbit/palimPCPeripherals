// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// Trace bench of palim_mcs51. Runs the program of +rom for +cycles machine
// cycles of +period clocks and writes to +trace one line for each instruction:
// the machine cycle, the address of the next instruction, the registers, the
// port latches, the timers and a sum of the internal and external RAM.
// tools/test_mcs51.py compares the lines with the model of the manual.
// +ext gives the levels outside the pins for each machine cycle, P3 to P0 in
// one word; a pin is the AND of its latch and that level. External data
// memory answers MOVX on the bus signals. +serial=N sends on RXD the bytes of
// +rxdata, N clocks to the bit, and writes to the trace every frame seen on TXD.
`timescale 1ns/1ps
module mcs51_tb;
 reg clk=0,reset=1;
 always #5 clk=~clk;
 integer period,cycles,fd,n=0,phase=0,since=0,worst=0,serial=0,lost=0;reg started=0;
 reg [1023:0] romfile,tracefile,extfile,rxfile;
 reg [7:0] rom[0:65535];reg [7:0] xram[0:65535];reg [31:0] ext[0:262143];reg [8:0] rxdata[0:255];
 reg [15:0] rom_addr_q;reg [31:0] e=32'hFFFFFFFF;
 wire [15:0] rom_addr,bus_addr;wire [7:0] bus_wdata,p0_o,p1_o,p2_o,p3_o;wire bus_rd,bus_wr;
 reg mc_en=0;reg rxd=1;
 wire [7:0] rom_data=rom[rom_addr_q];
 wire [7:0] p0_i=bus_rd?xram[bus_addr]:p0_o&e[7:0];
 wire [7:0] p3_i=p3_o&e[31:24]&{7'h7F,rxd};
 palim_mcs51 dut(.clk(clk),.reset(reset),.mc_en(mc_en),.rom_addr(rom_addr),.rom_data(rom_data),
  .p0_i(p0_i),.p1_i(p1_o&e[15:8]),.p2_i(p2_o&e[23:16]),.p3_i(p3_i),.p0_o(p0_o),.p1_o(p1_o),.p2_o(p2_o),.p3_o(p3_o),
  .bus_addr(bus_addr),.bus_wdata(bus_wdata),.bus_rd(bus_rd),.bus_wr(bus_wr));

 function [31:0] mix(input [15:0] a,input [7:0] v);
  mix=(({16'd0,a}*32'd257+{24'd0,v}+32'd1)*32'd2654435761);
 endfunction
 reg [31:0] hash=0,xhash=0;reg fin_q=0,take_q=0;
 wire [7:0] psw={dut.cy,dut.ac,dut.store[10'h1D0][5:3],dut.ov,dut.store[10'h1D0][1],dut.par};
 wire [7:0] tcon={dut.tf1,dut.tr1,dut.tf0,dut.tr0,dut.ie1,dut.it1,dut.ie0,dut.it0};
 wire [15:0] next_pc=take_q?dut.pc:dut.pc-16'd1;
 integer i;
 initial begin
  if(!$value$plusargs("period=%d",period))period=48;
  if(!$value$plusargs("cycles=%d",cycles))cycles=1000;
  if(!$value$plusargs("serial=%d",serial))serial=0;
  for(i=0;i<65536;i=i+1)begin rom[i]=8'hFF;xram[i]=i*37+11+(i>>8);end
  for(i=0;i<262144;i=i+1)ext[i]=32'hFFFFFFFF;
  for(i=0;i<256;i=i+1)rxdata[i]=9'h000;
  if($value$plusargs("rom=%s",romfile))$readmemh(romfile,rom);
  if($value$plusargs("ext=%s",extfile))$readmemh(extfile,ext);
  if($value$plusargs("rxdata=%s",rxfile))$readmemh(rxfile,rxdata);
  if(!$value$plusargs("trace=%s",tracefile))tracefile="trace.txt";
  fd=$fopen(tracefile,"w");
  repeat(4)@(posedge clk);
  // the pins are high from the first clock of reset on
  if({p0_o,p1_o,p2_o,p3_o}!==32'hFFFFFFFF)$fdisplay(fd,"RESET ports %h",{p0_o,p1_o,p2_o,p3_o});
  reset<=0;
 end
 always @(posedge clk)begin
  rom_addr_q<=rom_addr;
  mc_en<=0;
  if(!reset)begin
   phase<=phase+1;
   if(phase==period-1)begin phase<=0;mc_en<=1;n<=n+1;end
   if(mc_en)e<=ext[n];
  end
  if(bus_wr&&dut.go)begin
   xhash<=xhash^mix(bus_addr,xram[bus_addr])^mix(bus_addr,bus_wdata);
   xram[bus_addr]<=bus_wdata;
  end
  if(dut.we&&!dut.wa[8])hash<=hash^mix({8'd0,dut.wa[7:0]},dut.store[{2'b00,dut.wa[7:0]}])^mix({8'd0,dut.wa[7:0]},dut.sum);
  fin_q<=dut.fin;take_q<=dut.int_take;
  if(fin_q)$fdisplay(fd,"%0d %04x %02x %02x %02x %02x %02x %02x %02x %02x %02x %02x %02x %02x %02x %02x %02x %02x %02x %02x %08x %08x %0d",
   n,next_pc,dut.store[10'h1E0],dut.store[10'h1F0],psw,dut.store[10'h181],dut.store[10'h182],dut.store[10'h183],
   dut.p0,dut.p1,dut.p2,dut.p3,tcon,dut.store[10'h189],dut.store[10'h18A],dut.store[10'h18C],dut.store[10'h18B],
   dut.store[10'h18D],dut.store[10'h1A8],dut.store[10'h1B8],hash,xhash,take_q);
  // clocks from one end of machine cycle to the next: the longest tells how many a machine cycle needs
  since<=dut.go?0:since+1;
  if(dut.go)begin started<=1;if(started&&since>worst)worst<=since;end
  if(mc_en&&dut.tick_pend&&!dut.go)lost<=lost+1;
  if(n>cycles)begin
   $fdisplay(fd,"END worst %0d lost %0d",worst+1,lost);
   $fclose(fd);
   $finish;
  end
 end

 // Serial line: frames of one start bit, +bits data bits (8 or 9) and a stop bit
 integer rxn=0,rxk=0,rxc=0,txc=0,txk=0,rxcount=0,rxstart=0,bits=8;
 initial begin
  if(!$value$plusargs("rxcount=%d",rxcount))rxcount=0;
  if(!$value$plusargs("rxstart=%d",rxstart))rxstart=0;
  if(!$value$plusargs("bits=%d",bits))bits=8;
 end
 reg [10:0] txs=0;reg txbusy=0;reg txd_q=1;
 always @(posedge clk)if(serial!=0&&!reset)begin
  rxc<=rxc+1;
  if(rxc==serial-1)begin
   rxc<=0;
   if(rxk==0)begin if(rxn<rxcount&&n>rxstart)begin rxd<=0;rxk<=1;end end
   else if(rxk<=bits)begin rxd<=rxdata[rxn][rxk-1];rxk<=rxk+1;end
   else if(rxk==bits+1)begin rxd<=1;rxk<=rxk+1;end
   else if(rxk<bits+30)rxk<=rxk+1;
   else begin rxk<=0;rxn<=rxn+1;end
  end
  txd_q<=p3_o[1];
  if(!txbusy)begin if(txd_q&&!p3_o[1])begin txbusy<=1;txc<=serial/2;txk<=0;txs<=0;end end
  else begin
   txc<=txc+1;
   if(txc==serial-1)begin
    txc<=0;txs[txk]<=p3_o[1];txk<=txk+1;
    if(txk==bits+1)begin txbusy<=0;$fdisplay(fd,"T %0d %03x",n,txs|(11'd1<<txk)&{11{p3_o[1]}});end
   end
  end
 end
endmodule
