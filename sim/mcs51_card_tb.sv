// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// Differential bench on a real program: palim_mcs51 and the external
// reference 8051 (module jt8051) each run the firmware of a sound card DSP
// behind their own copy of the card's host mailbox (module sb_card_bridge of
// palimSoundBlasterPro2). Reference, mailbox and firmware come from outside
// this repository at run time. A host script (+script, one word a step)
// resets the DSP, writes commands, reads answers, serves DMA requests and
// acknowledges interrupts; each side writes what its host saw to a file and
// tools/test_mcs51_card.py compares the two.
// Step word: [31:28] 1 write a DSP byte when the DSP takes it, 2 read a DSP
// byte when there is one, 3 wait [23:0] microseconds, 4 write [7:0] to port
// base + [11:8], 5 set the ADC sample, 6 send [7:0] on the MIDI input, 7 wait
// until the card has asked for [7:0] interrupts since the start, 0 end.
`timescale 1ns/1ps
module mcs51_card_side #(parameter REFERENCE=0)(input wire clk,input wire start,input wire pro2,output reg done);
 reg [7:0] rom[0:4095];reg [31:0] script[0:4095];
 reg [1023:0] romfile,scriptfile,logfile;integer fd,i,step=0,wait_n=0,now=0;
 initial begin
  for(i=0;i<4096;i=i+1)script[i]=32'd0;
  if($value$plusargs("rom=%s",romfile))$readmemh(romfile,rom);
  if($value$plusargs("script=%s",scriptfile))$readmemh(scriptfile,script);
  if(!$value$plusargs(REFERENCE?"reference=%s":"core=%s",logfile))logfile=REFERENCE?"reference.log":"core.log";
  fd=$fopen(logfile,"w");done=0;
 end
 // host side of the mailbox
 reg [15:0] io_addr=0;reg io_read=0,io_write=0;reg [7:0] io_wdata=0,adc=8'h80,dma_count=0;
 wire [7:0] io_rdata,dma_rdata,p2in;wire io_selected,mcu_reset,dma_req,irq,pcm_valid,overrun;wire signed [15:0] pcm;
 reg dma_ack=0;reg midi_rx=1;
 wire [7:0] p0,p1,p2,p3,movx_wdata,to_dsp;wire movx_read,movx_write;
 wire [7:0] p1_pins=(pro2&&!p2[4])?adc:8'hFF;
 wire mic_less=pro2||adc<p1;
 sb_card_bridge bridge(.clk(clk),.reset_n(start),.enabled(1'b1),.io_base(16'h0220),.io_addr(io_addr),
  .io_read(io_read),.io_write(io_write),.io_wdata(io_wdata),.io_selected(io_selected),.io_rdata(io_rdata),
  .mcu_reset(mcu_reset),.p1_out(p1),.p2_out(p2),.p3_out(p3),.p2_in(p2in),.mic_less_than_dac(mic_less),
  .movx_read(movx_read),.movx_write(movx_write),.movx_wdata(movx_wdata),.movx_rdata(to_dsp),.dma_req(dma_req),
  .dma_ack(dma_ack),.dma_data(dma_count),.dma_from_device(1'b0),.dma_rdata(dma_rdata),.irq(irq),.pcm(pcm),
  .pcm_valid(pcm_valid),.mailbox_overrun(overrun));
 // twelve oscillator periods of 12 MHz to the machine cycle, at 48 MHz
 reg [1:0] div=0;reg [3:0] osc=0;
 wire cen=!mcu_reset&&div==2'd3;
 wire mc_en=cen&&osc==4'd11;
 always @(posedge clk)begin div<=mcu_reset?2'd0:div+2'd1;if(mcu_reset)osc<=0;else if(cen)osc<=osc==4'd11?4'd0:osc+4'd1;end
 wire [15:0] rom_addr;reg [7:0] rom_q;
 always @(posedge clk)rom_q<=rom[rom_addr[11:0]];
 wire [7:0] p3_pins={p3[7:2],1'b1,midi_rx};
 generate if(REFERENCE)begin:cpu
  wire [7:0] ram_dout;wire [6:0] ram_addr;wire ram_we,x_wr,x_acc;wire [15:0] x_addr;
  reg [7:0] ram[0:127];reg [7:0] ram_q=0,x_q=0;integer j;
  initial for(j=0;j<128;j=j+1)ram[j]=8'h00;
  always @(posedge clk)if(cen)begin
   ram_q<=ram[ram_addr];
   if(ram_we)ram[ram_addr]<=ram_dout;
   if(x_acc&&!x_wr)x_q<=to_dsp;
  end
  assign movx_read=cen&&x_acc&&!x_wr,movx_write=cen&&x_acc&&x_wr;
  jt8051 u(.rst(mcu_reset),.clk(clk),.cen(cen),.int0n(p3[2]),.int1n(p3[3]),.p0_i(8'hFF),.p1_i(p1_pins),.p2_i(p2in),
   .p3_i(p3_pins),.p0_o(p0),.p1_o(p1),.p2_o(p2),.p3_o(p3),.rom_data(mcu_reset?8'hFF:rom_q),.rom_addr(rom_addr),
   .ram_din(ram_q),.ram_dout(ram_dout),.ram_addr(ram_addr),.ram_we(ram_we),.x_din(x_q),.x_dout(movx_wdata),
   .x_addr(x_addr),.x_wr(x_wr),.x_acc(x_acc));
 end else begin:cpu
  // A pin is the AND of its latch and what the card drives. MOVX on the bus
  // signals: one strobe to the mailbox when RD or WR falls
  wire bus_rd,bus_wr;wire [15:0] bus_addr;reg rd_q=0,wr_q=0;reg [7:0] x_q=0;wire [7:0] p3_o;
  always @(posedge clk)begin rd_q<=bus_rd;wr_q<=bus_wr;if(movx_read)x_q<=to_dsp;end
  assign movx_read=bus_rd&&!rd_q,movx_write=bus_wr&&!wr_q;
  assign p3=p3_o|8'hC0;
  palim_mcs51 u(.clk(clk),.reset(mcu_reset),.mc_en(mc_en),.rom_addr(rom_addr),.rom_data(rom_q),
   .p0_i(bus_rd?(movx_read?to_dsp:x_q):p0),.p1_i(p1_pins&p1),.p2_i(p2in&p2),.p3_i({p3_o[7:1],p3_o[0]&midi_rx}),
   .p0_o(p0),.p1_o(p1),.p2_o(p2),.p3_o(p3_o),.bus_addr(bus_addr),.bus_wdata(movx_wdata),.bus_rd(bus_rd),.bus_wr(bus_wr));
 end endgenerate

 // the host: one step of the script at a time; a DMA request is served and an interrupt acknowledged on the way
 reg [7:0] p1q=8'hFF;reg p20q=1,p34q=1,irq_q=0,tx_q=1,dreq_q=0;integer usec=0,sub=0,dma_wait=0,irq_wait=0,phase=0;
 integer rxk=0,rxc=0,irqs=0;reg [7:0] rxbyte=0;
 wire [31:0] s=script[step];
 always @(posedge clk)if(start)begin
  now<=now+1;
  io_read<=0;io_write<=0;dma_ack<=0;
  p1q<=p1;p20q<=p2[0];irq_q<=irq;tx_q<=p3[1];dreq_q<=dma_req;p34q<=p3[4];
  if(!mcu_reset)begin
   if(p1!==p1q)$fdisplay(fd,"DAC %02x %0d",p1,now);
   if(p2[0]!==p20q)$fdisplay(fd,"MUTE %b %0d",p2[0],now);
   if(p3[1]!==tx_q)$fdisplay(fd,"TXD %b %0d",p3[1],now);
  end
  if(irq&&!irq_q)irqs<=irqs+1;
  if(overrun)begin $fdisplay(fd,"OVERRUN %0d",now);end
  // DMA: acknowledge 96 clocks after the request, with a counting byte
  if(dma_req&&!dma_ack)begin
   dma_wait<=dma_wait+1;
   if(dma_wait==95)begin dma_ack<=1;dma_wait<=0;$fdisplay(fd,"DMA %02x %0d",dma_count,now);dma_count<=dma_count+8'd1;end
  end else dma_wait<=0;
  // MIDI input: 31250 bit/s is 1536 clocks to the bit
  if(rxk!=0)begin
   rxc<=rxc+1;
   if(rxc==1535)begin
    rxc<=0;rxk<=rxk==10?0:rxk+1;
    midi_rx<=rxk<=8?rxbyte[rxk-1]:1'b1;
   end
  end
  if(sub!=0)sub<=sub-1;
  else if(irq&&phase==0&&irq_wait<200)begin
   // interrupt: read the status port 200 clocks after the request
   irq_wait<=irq_wait+1;
   if(irq_wait==0)$fdisplay(fd,"IRQ %0d",now);
   if(irq_wait==199)begin io_addr<=16'h022E;io_read<=1;irq_wait<=0;sub<=3;end
  end else case(s[31:28])
   4'd1:case(phase)
    0:begin io_addr<=16'h022C;io_read<=1;phase<=1;end
    1:begin if(io_selected&&!io_rdata[7])begin io_write<=1;io_wdata<=s[7:0];phase<=2;sub<=24;$fdisplay(fd,"CMD %02x %0d",s[7:0],now);end else begin phase<=0;sub<=24;end end
    default:begin phase<=0;step<=step+1;end
   endcase
   4'd2:case(phase)
    0:begin io_addr<=16'h022E;io_read<=1;phase<=1;wait_n<=wait_n+1;end
    1:begin if(io_selected&&io_rdata[7])begin io_addr<=16'h022A;io_read<=1;phase<=2;end
            else if(wait_n>20000)begin $fdisplay(fd,"READ timeout %0d",now);phase<=0;step<=step+1;wait_n<=0;end
            else begin phase<=0;sub<=24;end end
    default:begin $fdisplay(fd,"READ %02x %0d",io_rdata,now);phase<=0;step<=step+1;wait_n<=0;sub<=24;end
   endcase
   4'd3:begin sub<=s[23:0]*48;step<=step+1;end
   4'd4:begin io_addr<=16'h0220+{12'd0,s[11:8]};io_wdata<=s[7:0];io_write<=1;step<=step+1;sub<=3;end
   4'd5:begin adc<=s[7:0];step<=step+1;end
   4'd6:begin rxbyte<=s[7:0];rxk<=1;rxc<=0;midi_rx<=0;step<=step+1;end
   4'd7:begin wait_n<=wait_n+1;if(irqs>=s[7:0]||wait_n>2000000)begin step<=step+1;wait_n<=0;if(irqs<s[7:0])$fdisplay(fd,"IRQ timeout %0d",now);end end
   default:if(!done)begin done<=1;$fclose(fd);end
  endcase
 end
endmodule

module mcs51_card_tb;
 reg clk=0,start=0;integer pro2=0;
 always #5 clk=~clk;
 wire done_a,done_b;
 mcs51_card_side #(.REFERENCE(0)) a(.clk(clk),.start(start),.pro2(pro2!=0),.done(done_a));
 mcs51_card_side #(.REFERENCE(1)) b(.clk(clk),.start(start),.pro2(pro2!=0),.done(done_b));
 initial begin
  if(!$value$plusargs("pro2=%d",pro2))pro2=0;
  repeat(8)@(posedge clk);
  start<=1;
  wait(done_a&&done_b);
  $finish;
 end
endmodule
