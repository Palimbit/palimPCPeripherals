// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// Poll command of palim_at_pic_compact, on both chips: "Interrupt is frozen
// from WR to RD" (Intel 8259A 231468-003, p.16). The cases are those of
// sim/pic_test.cpp for palim_pic8259. Then both chips are polled for one slave
// request while another one waits or comes: each must be served once.
#include "Vpalim_at_pic_compact.h"
#include "verilated.h"
#include <iostream>
#include <stdexcept>
#include <string>
unsigned checks=0;std::string phase;
void need(bool b,const std::string&s){checks++;if(!b)throw std::runtime_error(phase+": "+s);}
struct Lab{
 VerilatedContext c;Vpalim_at_pic_compact d{&c};
 long at=-1;unsigned pins_then=0;   // the lines change `at` clocks from now, in the middle of an access
 void cycle(){if(at>=0&&at--==0)d.irq=pins_then;d.clk=0;d.eval();c.timeInc(1);d.clk=1;d.eval();c.timeInc(1);}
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
 unsigned pulse(bool second){
  unsigned n=0;d.inta_strobe=1;d.inta_phase=second;d.clk=0;d.eval();while(!d.inta_ready){cycle();d.clk=0;d.eval();need(n++<200,"INTA");}
  unsigned v=d.vector;cycle();d.inta_strobe=0;delay(20);return v;}
 unsigned poll(bool s){wr(s,0,0x0c);return rd(s);}
 // Slave request `first` waits; `second` rises k clocks from the first OCW3,
 // or with it when k<0. Both chips are polled, then INTR is served while it
 // is high. True if each request was reported once.
 bool served(bool special_mask,bool slave_eoi,unsigned first,unsigned second,long k){
  unsigned got[8]={};const unsigned both=1u<<first|1u<<second;
  init();if(special_mask)wr(1,0,0x68);
  pins(1,k<0?both:1u<<first);
  if(k>=0){at=k;pins_then=both<<8;}
  need(poll(0)==0x82,"master reports IR2");unsigned v=poll(1);need((v&0xf8)==0x80,"slave reports a request");got[v&7]++;
  if(slave_eoi)wr(1,0,0x20);wr(0,0,0x20);delay(250);
  for(unsigned n=0;n<4&&d.intr;n++){pulse(false);v=pulse(true);need((v&0xf8)==0x70,"slave vector");got[v&7]++;
   if(slave_eoi)wr(1,0,0x20);wr(0,0,0x20);delay();}
  for(unsigned n=0;n<8;n++)if(got[n]!=(both>>n&1))return false;
  return true;}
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
 phase="both chips polled";unsigned cases=0,lost[3]={};
 for(long k=0;k<=230;k++,cases+=3){lost[0]+=!l.served(false,true,2,1,k);lost[1]+=!l.served(true,true,2,3,k);lost[2]+=!l.served(true,false,2,3,k);}
 need(!lost[0]&&!lost[1]&&!lost[2],"request lost during the polls, of 231: higher level "+std::to_string(lost[0])+
  ", special mask mode "+std::to_string(lost[1])+", there without EOI of the slave "+std::to_string(lost[2]));
 need(l.served(false,true,1,2,-1),"lower request that waited");
 need(l.served(true,true,2,3,-1),"special mask mode, request that waited");
 need(l.served(true,false,2,3,-1),"special mask mode without EOI of the slave, request that waited");
 l.init();l.pins(1,4);need(l.poll(0)==0x82&&l.poll(1)==0x82,"one request");l.delay();need(!l.d.intr,"INTR low after the polls");
 l.wr(1,0,0x20);l.wr(0,0,0x20);l.delay();need(!l.d.intr,"nothing left after the EOI");
 std::cout<<"{\"passed\":true,\"poll_sweep_cases\":"<<cases<<",\"property_checks\":"<<checks<<"}\n";return 0;
}catch(const std::exception&e){std::cerr<<e.what()<<'\n';return 2;}}
