// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
#include "Vuart_equivalence_lab.h"
#include "verilated.h"
#include <iostream>
#include <stdexcept>
#include <string>
unsigned checks=0,cases=0;
void need(bool b,const std::string&s){checks++;if(!b)throw std::runtime_error(s);}
struct Lab{
 VerilatedContext c;Vuart_equivalence_lab d{&c};
 void equal(){++checks;if(!d.equivalent)throw std::runtime_error("UART cycle equivalence");}
 void cycle(){d.clk=0;d.eval();equal();c.timeInc(1);d.clk=1;d.eval();equal();c.timeInc(1);d.clk=0;d.eval();equal();}
 Lab(){d.sin=1;d.cts_n=d.dsr_n=d.ri_n=d.dcd_n=1;reset();}
 void reset(){d.bus_reset=1;cycle();d.bus_reset=0;cycle();cases++;}
 void tick(unsigned n=1){for(unsigned i=0;i<n;i++){d.tick1843=1;cycle();d.tick1843=0;cycle();}}
 unsigned io(bool w,unsigned a,unsigned v=0,unsigned stall=0){
  d.write=w;d.address=a;d.wdata=v;d.valid=1;d.rsp_ready=0;d.eval();need(d.ready,"UART ready");cycle();d.valid=0;
  unsigned r=d.rdata|(unsigned(d.error)<<8),op=d.operations;
  for(unsigned i=0;i<stall;i++){tick();need(d.rsp_valid&&(d.rdata|(unsigned(d.error)<<8))==r&&d.operations==op,"held reply one side effect");}
  need(d.rsp_valid,"UART response");d.rsp_ready=1;cycle();d.rsp_ready=0;return r;
 }
 void wr(unsigned a,unsigned v){need(io(true,a,v)==0,"valid write");}
 unsigned rd(unsigned a,unsigned stall=0){return io(false,a,0,stall);}
 void config(unsigned f,unsigned div=1,bool loop=true){d.cts_n=d.dsr_n=d.ri_n=d.dcd_n=1;reset();wr(3,f|128);wr(0,div&255);wr(1,div>>8);wr(3,f);wr(4,loop?31:0);cycle();cycle();rd(6);}
 void line(bool v,unsigned ticks){d.sin=v;cycle();cycle();tick(ticks);}
 static bool parity(unsigned v,unsigned bits,unsigned f){unsigned p=0;for(unsigned i=0;i<bits;i++)p^=(v>>i)&1;return (f&32)?!(f&16):(f&16)?p:!p;}
 void send(unsigned v,unsigned f,bool badparity=false,bool badstop=false){unsigned bits=5+(f&3);line(0,16);for(unsigned i=0;i<bits;i++)line((v>>i)&1,16);if(f&8)line(parity(v,bits,f)^badparity,16);line(!badstop,16);line(1,32);}
};
int main(){try{
 Lab l;need(l.rd(5)==0x60&&l.rd(2)==1&&l.rd(3)==0&&l.rd(4)==0,"reset status");
 need(l.rd(7)==511,"original8250 has no scratch");l.wr(7,0xa5);need(l.rd(7)==511,"scratch write cannot create register");need(l.io(true,5,31)==256&&l.io(true,6,15)==256,"factory-test writes explicit boundary");
 l.wr(2,255);need(l.rd(2)==1,"no FIFO control");l.wr(1,255);need(l.rd(1)==15,"IER reserved bits zero");l.wr(4,255);need(l.rd(4)==31,"MCR reserved bits zero");
 // Every byte at each length, parity selection and stop setting, through real TX/RX.
 unsigned formats=0,characters=0;
 for(unsigned bits=0;bits<4;bits++)for(unsigned par:{0U,8U,24U,40U,56U})for(unsigned stop:{0U,4U}){
  unsigned f=bits|par|stop;formats++;l.config(f);
  for(unsigned v=0;v<256;v++){
   l.wr(0,v);need((l.rd(5)&0x60)==0x40,"original TSRE independent of holding register");
   l.tick(256);need((l.rd(5)&0x7f)==0x61,"loopback clean status");need(l.rd(0,3)==(v&((1U<<(5+bits))-1)),"all formats loopback data");need(!(l.rd(5)&1),"RBR read clears DR");characters++;
   need(l.d.sout==1,"loopback isolates external SOUT");
  }
 }
 // Decode external SOUT independently of receiver, including 1.5/2 stop lengths.
 for(unsigned f:{0U,4U,3U,7U,11U,27U,43U,59U}){
  l.config(f,1,false);unsigned v=0xa6,bits=5+(f&3);l.wr(0,v);l.tick(15);need(l.d.sout,"initial start delay");l.tick();need(!l.d.sout,"start bit");l.tick(16);
  for(unsigned b=0;b<bits;b++){need(l.d.sout==bool((v>>b)&1),"external serialized data");l.tick(16);}
  if(f&8){need(l.d.sout==Lab::parity(v,bits,f),"external parity");l.tick(16);}
  need(l.d.sout,"stop mark");unsigned stop=(f&4)?(bits==5?24:32):16;l.tick(stop-1);need(!(l.d.lsr_probe&64),"stop duration not early");l.tick();need(l.d.lsr_probe&64,"shift empty at end stop");
 }
 // External bit driver bypasses transmitter; exact format and error expectations.
 for(unsigned f=0;f<64;f++){
  l.config(f,1,false);l.send(0x95,f);need(l.rd(5)==0x61&&l.rd(0)==(0x95&((1U<<(5+(f&3)))-1)),"external receive formats");
  if(f&8){l.send(0x37,f,true);need((l.rd(5,13)&0x1e)==4,"external parity error sampled and cleared");need((l.rd(5)&30)==0,"LSR read clears errors once");l.rd(0);}
 }
 l.config(3,1,false);l.line(0,4);l.line(1,180);need(!(l.rd(5)&1),"false start rejected");
 l.send(0x11,3);l.send(0x22,3);need((l.rd(5)&3)==3&&l.rd(0)==0x22,"overrun destroys previous RBR on original8250");
 l.send(0x55,3,false,true);need((l.rd(5)&8)==8&&l.rd(0)==0x55,"first stop framing error");
 l.config(3,1,false);l.line(0,160);need((l.rd(5)&0x18)==0x18,"full frame break and framing flags");unsigned r=l.d.received;l.rd(0);l.line(0,500);need(l.d.received==r&&!(l.rd(5)&1),"one RBR per continuous break");l.line(1,8);l.send(0x69,3);need(l.rd(0)==0x69,"half bit mark break recovery");
 // Modem mapping is the chip's internal mapping, not the erroneous TR loop table.
 for(unsigned v=0;v<16;v++){
  l.config(3);l.wr(4,16|v);l.cycle();l.cycle();unsigned upper=((v&8)?128:0)|((v&4)?64:0)|((v&1)?32:0)|((v&2)?16:0);need((l.rd(6)&240)==upper,"National loop modem mapping");need(l.d.dtr_n==!(v&1)&&l.d.rts_n==!(v&2)&&l.d.out1_n==!(v&4)&&l.d.out2_n==!(v&8),"original modem outputs retained in loopback");
 }
 l.config(3,1,false);l.d.cts_n=l.d.dsr_n=l.d.ri_n=l.d.dcd_n=0;for(int i=0;i<5;i++)l.cycle();need(l.rd(6,11)==0xfb&&l.rd(6)==0xf0,"assert edges except RI trailing");l.d.ri_n=1;for(int i=0;i<5;i++)l.cycle();need(l.rd(6)==0xb4&&l.rd(6)==0xb0,"RI trailing only clears on MSR read");
 l.config(3);l.wr(1,2);need(l.d.irq&&l.d.irq4&&l.rd(2,12)==2,"THRE IRQ and gated IRQ4");need(!l.d.irq&&l.rd(2)==1,"IIR acknowledges THRE once");l.wr(1,0);l.wr(1,2);need(l.d.irq,"reenable empty THRE interrupt");l.wr(4,16);l.cycle();need(l.d.irq&&!l.d.irq4,"OUT2 gates PC1512 IRQ4");
 l.config(3);l.wr(4,16);l.cycle();l.wr(1,15);l.wr(0,0x53);l.tick(256);need(l.rd(2)==4,"RX before THRE/modem");l.rd(0);need(!l.d.irq,"original IRQ low between serviced sources");l.tick();need(l.d.irq&&l.rd(2)==2,"THRE next priority");l.tick();need(l.rd(2)==0,"modem last priority");l.rd(6);l.tick();need(l.rd(2)==1,"no pending source");
 l.config(11,1,false);l.wr(1,5);l.send(0xa5,11,true);need(l.rd(2)==6,"line status highest priority");l.rd(5);l.tick();need(l.rd(2)==4,"RBR independent of error acknowledgement");l.rd(0);
 // An accepted response is a snapshot; subsequent events survive behind it.
 l.config(3,1,false);l.send(0x11,3);l.line(0,16);for(unsigned b=0;b<8;b++)l.line((0x22>>b)&1,16);l.line(1,8);
 l.d.valid=1;l.d.write=0;l.d.address=0;l.d.tick1843=1;l.cycle();l.d.valid=0;l.d.tick1843=0;
 need(l.d.rdata==0x11&&l.d.rsp_valid,"coincident RBR read samples old byte");l.tick(64);need(l.d.rdata==0x11&&l.d.rsp_valid,"held RBR response stable across arrival");l.d.rsp_ready=1;l.cycle();l.d.rsp_ready=0;need(l.rd(5)==0x61&&l.rd(0)==0x22,"coincident arrival survives RBR clear without overrun");
 l.config(3,1,false);l.line(0,16);for(unsigned b=0;b<8;b++)l.line((0x55>>b)&1,16);l.line(0,8);
 l.d.valid=1;l.d.write=0;l.d.address=5;l.d.tick1843=1;l.cycle();l.d.valid=0;l.d.tick1843=0;need(l.d.rdata==0x60,"LSR samples before coincident framing error");l.line(1,32);need(l.d.rdata==0x60,"new error cannot change held LSR");l.d.rsp_ready=1;l.cycle();l.d.rsp_ready=0;need((l.rd(5)&8)==8,"new framing error survives accepted LSR clear");
 l.config(3,1,false);l.d.valid=1;l.d.write=0;l.d.address=6;l.cycle();l.d.valid=0;l.d.cts_n=0;for(int i=0;i<6;i++)l.cycle();need(l.d.rdata==0&&l.d.rsp_valid,"held MSR snapshot");l.d.rsp_ready=1;l.cycle();l.d.rsp_ready=0;need(l.rd(6)==0x11,"new modem edge survives held MSR response");
 l.config(4,1,false);l.line(0,119);need((l.rd(5)&0x18)==8,"1.5 stop break threshold not early");l.tick();need((l.rd(5)&16)==16,"1.5 stop full frame break boundary");
 l.config(3,12);l.wr(0,0xa5);l.tick(191);need(l.d.lsr_probe&64,"divisor12 start not early");l.tick();need(!(l.d.lsr_probe&64),"divisor12 start");l.tick(1920);need(l.rd(0)==0xa5,"9600 baud loopback");
 l.config(3,65535);l.tick(65534);need(!l.d.baud_tick,"maximum divisor not early");l.d.tick1843=1;l.d.eval();need(l.d.baud_tick,"maximum divisor endpoint");l.cycle();l.d.tick1843=0;
 l.config(3,0);l.wr(0,0x33);l.tick(500);need((l.d.lsr_probe&0x60)==0x40,"zero divisor stops clock explicit policy");
 l.config(3,1,false);l.wr(3,67);need(!l.d.sout,"external break output");l.wr(0,0x5a);l.tick(256);need(l.d.transmitted==1,"break does not stop transmitter engine");
 // System reset retains divisor latches and an already accepted response.
 l.config(3,12);l.d.valid=1;l.d.write=0;l.d.address=3;l.cycle();l.d.valid=0;l.d.system_reset=1;l.cycle();l.d.system_reset=0;need(l.d.rsp_valid&&l.d.rdata==3,"warm reset drains accepted reply");l.d.rsp_ready=1;l.cycle();l.d.rsp_ready=0;l.wr(3,128);need(l.rd(0)==12&&l.rd(1)==0,"master reset preserves divisor latches");
 l.reset();unsigned ticks=0;for(unsigned i=0;i<625000;i++){l.d.eval();ticks+=l.d.clock_tick;l.cycle();}need(ticks==24000,"exact nominal1843200Hz enable");
 // Skip every break threshold with changing formats, then keep SIN low
 // beyond both saturation limits. External behavior must stay identical.
 l.config(0,1,false);l.line(0,100);l.wr(3,15);l.line(0,85);l.wr(3,0);l.line(0,600);
 l.wr(3,15);l.line(0,300);l.line(1,8);l.send(0x55,3);
 // Deterministic raw bus, reset, modem and tick contention.
 l.config(3,1,false);uint32_t random=0x82501640;
 for(unsigned i=0;i<400000;i++){
  random^=random<<13;random^=random>>17;random^=random<<5;
  l.d.valid=(random&15)==1;l.d.write=(random>>4)&1;l.d.address=(random>>5)&7;l.d.wdata=random>>16;
  l.d.rsp_ready=(random&3)!=0;l.d.tick1843=(i&1)==0;
  l.d.sin=(random>>8)&1;l.d.cts_n=(random>>9)&1;l.d.dsr_n=(random>>10)&1;
  l.d.ri_n=(random>>11)&1;l.d.dcd_n=(random>>12)&1;
  l.d.bus_reset=(random&0x3fff)==0;l.d.system_reset=(random&0x1fff)==2;l.cycle();
 }
 std::cout<<"{\"passed\":true,\"cases\":"<<cases<<",\"property_checks\":"<<checks<<",\"formats\":"<<formats<<",\"equivalence_random_cycles\":400000,\"loopback_characters\":"<<characters<<"}\n";return 0;
 }catch(const std::exception&e){std::cerr<<e.what()<<'\n';return 2;}}
