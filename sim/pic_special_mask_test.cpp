// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// Special mask mode of palim_pic8259: every request that is not masked
// interrupts, whatever is in service, and the non-specific EOI skips the masked
// levels (Intel 8259A 231468-003, p.15-16; docs/pic8259.md). The first cases are
// those of at_pic_compact_special_mask_test.cpp. Then every ISR with every set
// of requests, random masks and rotations, against an oracle written from the
// text, in special mask mode and in normal mode.
#include "Vcpu_pic_lab.h"
#include "verilated.h"
#include <cstdint>
#include <iostream>
#include <stdexcept>
#include <string>
unsigned checks=0,cases=0;
void need(bool b,const std::string&s){checks++;if(!b)throw std::runtime_error(s);}
struct Rng{uint64_t s;unsigned next(){s^=s<<13;s^=s>>7;s^=s<<17;return unsigned(s>>11);}};
// Highest of `bits` with `bottom` as the lowest priority; 8 if there is none.
unsigned highest(unsigned bits,unsigned bottom){for(unsigned i=1;i<=8;i++)if(bits>>((bottom+i)&7)&1)return (bottom+i)&7;return 8;}
unsigned rank(unsigned level,unsigned bottom){return (level+7-bottom)&7;}
struct Lab{
 VerilatedContext c;Vcpu_pic_lab d{&c};
 void cycle(){d.clk=0;d.eval();c.timeInc(1);d.clk=1;d.eval();c.timeInc(1);d.clk=0;d.eval();}
 Lab(){d.bus_reset=1;cycle();d.bus_reset=0;}
 unsigned io(bool wr,unsigned a,unsigned v=0,bool ack=false){
  d.valid=1;d.write=wr;d.address=a;d.wdata=v;d.inta=ack;d.eval();need(d.ready,"ready");cycle();d.valid=0;
  need(d.rsp_valid&&!d.error,"reply");unsigned r=d.rdata;d.rsp_ready=1;cycle();d.rsp_ready=0;return r;}
 void wr(unsigned a,unsigned v){io(true,a,v);}
 void pins(unsigned v){d.irq=v;cycle();cycle();}
 void init(){pins(0);wr(0,0x13);wr(1,0x50);wr(1,1);}
 void release(){d.inta_end=1;cycle();d.inta_end=0;}
 unsigned ack(){io(false,0,0,true);release();unsigned v=io(false,0,0,true);release();return v-0x50;}
};
int main(){try{
 Lab l;
 l.init();l.pins(8);need(l.ack()==3,"vector 3");
 l.pins(0x48);need(!l.d.interrupt_request,"normal mode: level 3 in service blocks level 6");
 l.wr(0,0x68);need(l.d.interrupt_request,"unmasked level in service does not block a lower one");
 need(l.ack()==6&&l.d.isr==0x48,"level 6 in service beside level 3");
 l.pins(0xc8);need(l.d.interrupt_request,"nor do two of them");l.wr(1,0x80);need(!l.d.interrupt_request,"a masked request does not interrupt");
 l.wr(1,0);need(l.d.interrupt_request,"unmasked again");
 l.wr(0,0x48);need(!l.d.interrupt_request,"back in normal mode the ISR blocks");
 l.wr(0,0x08);need(!l.d.interrupt_request,"ESMM=0 keeps normal mode");l.wr(0,0x68);l.wr(0,0x08);need(l.d.interrupt_request,"ESMM=0 keeps special mask mode");
 l.init();l.wr(0,0x68);l.pins(0x20);need(l.ack()==5,"vector 5");l.pins(0xa2);need(l.ack()==1,"highest request first");need(l.ack()==7,"then the lower one");
 l.pins(0);l.pins(0x20);need(l.ack()==5,"a new edge of a level in service");
 // A masked level in service: the use of the mode in the data sheet.
 l.init();l.pins(8);l.ack();l.wr(1,8);l.wr(0,0x68);l.pins(0x18);need(l.ack()==4,"masked level in service");
 l.wr(0,0x20);need(l.d.isr==8,"non-specific EOI skips the masked level");
 Rng r{0x9e3779b97f4a7c15ULL};
 for(unsigned isr=0;isr<256;isr++)for(unsigned pins=0;pins<256;pins++)for(unsigned special=0;special<2;special++){
  l.init();l.wr(0,0x68);
  for(unsigned n=0;n<8;n++)if(isr>>n&1){l.pins(1U<<n);need(l.ack()==n,"level put in service");}
  l.pins(0);need(l.d.isr==isr,"in-service register");
  const unsigned bottom=r.next()&7,mask=r.next()&r.next()&255;
  l.wr(0,0xc0|bottom);l.wr(1,mask);if(!special)l.wr(0,0x48);
  l.pins(pins);
  unsigned winner=highest(pins&~mask,bottom);const unsigned serving=highest(isr,bottom);
  if(!special&&winner<8&&serving<8&&rank(serving,bottom)<=rank(winner,bottom))winner=8;
  const std::string mode=special?"special mask mode: ":"normal mode: ";
  need(bool(l.d.interrupt_request)==(winner<8),mode+"INT");
  if(winner<8)need(l.ack()==winner&&l.d.isr==(isr|1U<<winner),mode+"level served");
  unsigned now=l.d.isr;const unsigned ended=highest(special?now&~mask:now,bottom);
  l.wr(0,0x20);if(ended<8)now&=~(1U<<ended);need(l.d.isr==now,mode+"non-specific EOI");cases++;
 }
 std::cout<<"{\"passed\":true,\"cases\":"<<cases<<",\"property_checks\":"<<checks<<"}\n";return 0;
}catch(const std::exception&e){std::cerr<<e.what()<<'\n';return 2;}}
