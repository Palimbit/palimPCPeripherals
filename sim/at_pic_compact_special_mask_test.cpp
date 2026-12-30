// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// Special mask mode of palim_at_pic_compact, on both chips: the priority
// resolver ignores the ISR (OPTi 82C206 912-3000-026, p.32, OCW3 bits 6-5), so
// every request that is not masked interrupts, whatever is in service.
#include "Vpalim_at_pic_compact.h"
#include "verilated.h"
#include <iostream>
#include <stdexcept>
#include <string>
unsigned checks=0;std::string phase;
void need(bool b,const std::string&s){checks++;if(!b)throw std::runtime_error(phase+": "+s);}
struct Lab{
 VerilatedContext c;Vpalim_at_pic_compact d{&c};
 void cycle(){d.clk=0;d.eval();c.timeInc(1);d.clk=1;d.eval();c.timeInc(1);}
 void delay(unsigned n=150){while(n--)cycle();}
 Lab(){d.reset=1;delay(4);d.reset=0;delay();}
 unsigned access(bool w,bool slave,bool a0,unsigned v){
  unsigned n=0;d.clk=0;d.eval();while(!d.idle){cycle();d.clk=0;d.eval();need(n++<200,"idle");}
  d.access=1;d.writing=w;d.slave=slave;d.address=a0;d.wdata=v;cycle();d.access=0;n=0;
  while(!d.done){cycle();need(n++<200,"done");}
  return d.rdata;}
 void wr(bool s,bool a0,unsigned v){access(true,s,a0,v);}
 unsigned isr(bool s){wr(s,false,0x0b);return access(false,s,false,0);}
 void pins(bool s,unsigned v){d.irq=s?v<<8:v;delay();}
 unsigned pulse(bool second){
  unsigned n=0;d.inta_strobe=1;d.inta_phase=second;d.clk=0;d.eval();while(!d.inta_ready){cycle();d.clk=0;d.eval();need(n++<200,"INTA");}
  unsigned v=d.vector;cycle();d.inta_strobe=0;delay(20);return v;}
 // The vector; the master's EOI leaves only the chip under test in service.
 unsigned acknowledge(bool s){need(d.intr,"INTR before INTA");pulse(false);unsigned v=pulse(true);if(s)wr(0,0,0x20);delay();return v;}
 void init(){pins(0,0);for(unsigned s=0;s<2;s++){wr(s,0,0x11);wr(s,1,s?0x70:0x08);wr(s,1,s?2:4);wr(s,1,1);wr(s,1,0);}delay();}
};
int main(){try{
 Lab l;
 for(unsigned s=0;s<2;s++){
  phase=s?"slave":"master";const unsigned base=s?0x70:0x08;
  l.init();l.pins(s,8);need(l.acknowledge(s)==base+3,"vector 3");
  l.pins(s,0x48);need(!l.d.intr,"normal mode: level 3 in service blocks level 6");
  l.wr(s,0,0x68);l.delay();need(l.d.intr,"unmasked level in service does not block a lower one");
  need(l.acknowledge(s)==base+6&&l.isr(s)==0x48,"level 6 in service beside level 3");
  l.pins(s,0xc8);need(l.d.intr,"nor do two of them");l.wr(s,1,0x80);l.delay();need(!l.d.intr,"a masked request does not interrupt");
  l.wr(s,1,0);l.delay();need(l.d.intr,"unmasked again");
  l.wr(s,0,0x48);l.delay();need(!l.d.intr,"back in normal mode the ISR blocks");
  l.wr(s,0,0x08);l.delay();need(!l.d.intr,"ESMM=0 leaves the mode");l.wr(s,0,0x68);l.wr(s,0,0x08);l.delay();need(l.d.intr,"ESMM=0 leaves special mask mode");
  // The highest request goes first, over a level in service or not.
  l.init();l.wr(s,0,0x68);l.pins(s,0x20);need(l.acknowledge(s)==base+5,"vector 5");l.pins(s,0xa2);need(l.acknowledge(s)==base+1,"highest request first");
  need(l.acknowledge(s)==base+7,"then the lower one");
  // A masked level in service: the use of the mode in the data sheets.
  l.init();l.pins(s,8);l.acknowledge(s);l.wr(s,1,8);l.wr(s,0,0x68);l.pins(s,0x18);need(l.acknowledge(s)==base+4,"masked level in service");
  l.wr(s,0,0x20);need(l.isr(s)==8,"non-specific EOI skips the masked level");
 }
 std::cout<<"{\"passed\":true,\"property_checks\":"<<checks<<"}\n";return 0;
}catch(const std::exception&e){std::cerr<<e.what()<<'\n';return 2;}}
