// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// Differential bench: palim_mcs51 and an external reference 8051 (module
// jt8051, given to the simulator from outside this repository and used only
// through its ports) run the same program with the same levels on the pins.
// Each writes its events to a file: port latch changes (P), internal RAM
// writes below 80h (W) and external data accesses (X), with the time in
// oscillator periods. tools/test_mcs51_reference.py compares the two files.
// The reference takes one enable for each oscillator period, here one clock
// in four; palim_mcs51 takes mc_en every twelve of them, +phase periods late.
// The reference sees the levels of +ext +lead machine cycles ahead, for the
// machine cycles it runs ahead after reset.
`timescale 1ns/1ps
module mcs51_reference_tb;
 reg clk=0,reset=1;
 always #5 clk=~clk;
 integer cycles,fa,fb,n=0,osc=0,div=0,phase=0,lead=0,i;
 reg [1023:0] romfile,extfile,afile,bfile;
 reg [7:0] rom[0:65535];reg [31:0] ext[0:262143];reg [31:0] e=32'hFFFFFFFF,eb=32'hFFFFFFFF;
 initial begin
  if(!$value$plusargs("cycles=%d",cycles))cycles=1000;
  if(!$value$plusargs("phase=%d",phase))phase=0;
  if(!$value$plusargs("lead=%d",lead))lead=0;
  for(i=0;i<65536;i=i+1)rom[i]=8'hFF;
  for(i=0;i<262144;i=i+1)ext[i]=32'hFFFFFFFF;
  if($value$plusargs("rom=%s",romfile))$readmemh(romfile,rom);
  if($value$plusargs("ext=%s",extfile))$readmemh(extfile,ext);
  if(!$value$plusargs("core=%s",afile))afile="core.events";
  if(!$value$plusargs("reference=%s",bfile))bfile="reference.events";
  fa=$fopen(afile,"w");fb=$fopen(bfile,"w");
  repeat(8)@(posedge clk);
  reset<=0;
 end
 // one oscillator period is four clocks; the levels on the pins change at a machine cycle
 wire cen=!reset&&div==3;
 reg mc_en=0;
 always @(posedge clk)if(!reset)begin
  div<=div==3?0:div+1;
  mc_en<=0;
  if(cen)begin
   osc<=osc+1;
   if((osc+1)%12==phase)begin mc_en<=1;n<=n+1;end
  end
  if(mc_en)begin e<=ext[n];eb<=ext[n+lead];end
  if(n>cycles)begin $fclose(fa);$fclose(fb);$finish;end
 end

 // ---- palim_mcs51
 wire [15:0] a_rom_addr,a_bus_addr;wire [7:0] a_wdata,a0,a1,a2,a3;wire a_rd,a_wr;
 reg [15:0] a_rom_q;reg [7:0] a_xram[0:65535];reg [7:0] a0q=8'hFF,a1q=8'hFF,a2q=8'hFF,a3q=8'hFF;
 wire [7:0] a_p0=a_rd?a_xram[a_bus_addr]:a0&e[7:0];
 wire [7:0] a_p3=a3&e[31:24];
 palim_mcs51 core(.clk(clk),.reset(reset),.mc_en(mc_en),.rom_addr(a_rom_addr),.rom_data(rom[a_rom_q]),
  .p0_i(a_p0),.p1_i(a1&e[15:8]),.p2_i(a2&e[23:16]),.p3_i(a_p3),.p0_o(a0),.p1_o(a1),.p2_o(a2),.p3_o(a3),
  .bus_addr(a_bus_addr),.bus_wdata(a_wdata),.bus_rd(a_rd),.bus_wr(a_wr));
 always @(posedge clk)begin
  a_rom_q<=a_rom_addr;
  a0q<=a0;a1q<=a1;a2q<=a2;a3q<=a3;
  if(reset)begin end
  else begin
  if(a0!==a0q)$fdisplay(fa,"P0 %02x %0d",a0,osc);
  if(a1!==a1q)$fdisplay(fa,"P1 %02x %0d",a1,osc);
  if(a2!==a2q)$fdisplay(fa,"P2 %02x %0d",a2,osc);
  if((a3|8'hC0)!==(a3q|8'hC0))$fdisplay(fa,"P3 %02x %0d",a3|8'hC0,osc);
  if(core.we&&core.wa<9'h080)$fdisplay(fa,"W %02x %02x %0d",core.wa[7:0],core.sum,osc);
  if(core.go&&a_wr)begin $fdisplay(fa,"X w %04x %02x %0d",a_bus_addr,a_wdata,osc);a_xram[a_bus_addr]<=a_wdata;end
  if(core.go&&a_rd)$fdisplay(fa,"X r %04x %02x %0d",a_bus_addr,a_xram[a_bus_addr],osc);
  end
 end

 // ---- the reference, with its internal RAM and external data memory outside
 wire [15:0] b_rom_addr,b_x_addr;wire [7:0] b0,b1,b2,b3,b_ram_dout,b_x_dout;wire [6:0] b_ram_addr;
 wire b_ram_we,b_x_wr,b_x_acc;
 reg [7:0] b_rom_q,b_ram_q=0,b_x_q=0;reg [7:0] b_ram[0:127];reg [7:0] b_xram[0:65535];
 reg [7:0] b0q=8'hFF,b1q=8'hFF,b2q=8'hFF,b3q=8'hFF;
 wire [7:0] b_p3=b3&eb[31:24];
 jt8051 reference(.rst(reset),.clk(clk),.cen(cen),.int0n(b_p3[2]),.int1n(b_p3[3]),
  .p0_i(b0&eb[7:0]),.p1_i(b1&eb[15:8]),.p2_i(b2&eb[23:16]),.p3_i(b_p3),.p0_o(b0),.p1_o(b1),.p2_o(b2),.p3_o(b3),
  .rom_data(b_rom_q),.rom_addr(b_rom_addr),.ram_din(b_ram_q),.ram_dout(b_ram_dout),.ram_addr(b_ram_addr),
  .ram_we(b_ram_we),.x_din(b_x_q),.x_dout(b_x_dout),.x_addr(b_x_addr),.x_wr(b_x_wr),.x_acc(b_x_acc));
 initial for(i=0;i<128;i=i+1)b_ram[i]=8'h00;
 initial for(i=0;i<65536;i=i+1)begin a_xram[i]=i*37+11+(i>>8);b_xram[i]=i*37+11+(i>>8);end
 always @(posedge clk)begin
  b_rom_q<=rom[b_rom_addr];
  b0q<=b0;b1q<=b1;b2q<=b2;b3q<=b3;
  if(!reset)begin
   if(b0!==b0q)$fdisplay(fb,"P0 %02x %0d",b0,osc);
   if(b1!==b1q)$fdisplay(fb,"P1 %02x %0d",b1,osc);
   if(b2!==b2q)$fdisplay(fb,"P2 %02x %0d",b2,osc);
   if((b3|8'hC0)!==(b3q|8'hC0))$fdisplay(fb,"P3 %02x %0d",b3|8'hC0,osc);
  end
  if(cen)begin
   b_ram_q<=b_ram[b_ram_addr];
   if(b_ram_we)begin b_ram[b_ram_addr]<=b_ram_dout;$fdisplay(fb,"W %02x %02x %0d",b_ram_addr,b_ram_dout,osc);end
   if(b_x_acc&&b_x_wr)begin b_xram[b_x_addr]<=b_x_dout;$fdisplay(fb,"X w %04x %02x %0d",b_x_addr,b_x_dout,osc);end
   if(b_x_acc&&!b_x_wr)begin b_x_q<=b_xram[b_x_addr];$fdisplay(fb,"X r %04x %02x %0d",b_x_addr,b_xram[b_x_addr],osc);end
  end
 end
endmodule
