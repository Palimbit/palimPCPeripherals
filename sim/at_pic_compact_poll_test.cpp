// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// Poll command of palim_at_pic_compact, on both chips: "Interrupt is frozen
// from WR to RD" (Intel 8259A 231468-003, p.16). The cases are those of
// sim/pic_test.cpp for palim_pic8259.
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
 unsigned rd(bool s,bool a0=false){return access(false,s,a0,0);}
 unsigned isr(bool s){wr(s,false,0x0b);return rd(s);}
 void pins(bool s,unsigned v){d.irq=s?v<<8:v;delay();}
 void init(){pins(0,0);for(unsigned s=0;s<2;s++){wr(s,0,0x11);wr(s,1,s?0x70:0x08);wr(s,1,s?2:4);wr(s,1,1);wr(s,1,0);}delay();}
};
int main(){try{
 Lab l;
 for(unsigned s=0;s<2;s++){
  phase=s?"slave":"master";
  l.init();l.pins(s,8);l.wr(s,0,0x0c);need(l.rd(s)==0x83&&l.isr(s)==8,"poll accepts the pending request");
  l.wr(s,0,0x0a);l.wr(s,0,0x20);need(l.isr(s)==0,"EOI");
  l.init();l.pins(s,8);l.wr(s,0,0x0c);l.pins(s,9);need(l.rd(s)==0x83,"poll result frozen at the OCW3 write");need(l.isr(s)==8,"ISR of the frozen level");
  l.wr(s,0,0x0c);need(l.rd(s)==0x80&&l.isr(s)==9,"later request reported by the next poll");
  l.init();l.wr(s,0,0x0c);l.pins(s,s?4:16);need(l.rd(s)==0&&l.isr(s)==0&&l.d.intr,"request after an empty poll write is not taken");
  l.init();l.pins(s,8);l.wr(s,0,0x0c);l.pins(s,0);need(l.rd(s)==0x83&&l.isr(s)==8,"withdrawn request still reported by the frozen poll");
 }
 phase="pair";l.init();l.pins(1,8);l.wr(0,0,0x0c);l.wr(1,0,0x0c);l.pins(1,9);need(l.rd(0)==0x82&&l.rd(1)==0x83,"each chip keeps its own result");
 need(l.isr(0)==4&&l.isr(1)==8,"ISR of both chips");
 std::cout<<"{\"passed\":true,\"property_checks\":"<<checks<<"}\n";return 0;
}catch(const std::exception&e){std::cerr<<e.what()<<'\n';return 2;}}
