// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// palim_rtc146818 with TIME_BASE_SELECT=1 against tables 4 and 5 of the
// Motorola MC146818A data sheet (ADI1026R3, p.13): register A stores every
// DV2-0 value, and the 32.768 kHz crystal goes through the divider stages the
// value selects. Times are counted in crystal cycles.
#include "Vpalim_rtc146818.h"
#include "verilated.h"
#include <cstdint>
#include <iostream>
#include <stdexcept>
#include <string>
static uint64_t checks=0;static unsigned cases=0;
static void need(bool b,const std::string&s){checks++;if(!b)throw std::runtime_error(s);}
struct Lab{
 VerilatedContext c;Vpalim_rtc146818 d{&c};
 void clk(){d.clk=0;d.eval();d.clk=1;d.eval();}
 void tick(){d.tick32768=1;clk();d.tick32768=0;}
 unsigned bus(bool w,bool a,unsigned v=0){d.valid=1;d.write=w;d.address=a;d.wdata=v;d.eval();need(d.ready,"ready");clk();d.valid=0;
  need(d.rsp_valid,"response");need(!d.error,"register A stores every value without an error");unsigned r=d.rdata;clk();return r;}
 void wr(unsigned i,unsigned v){bus(true,false,i);bus(true,true,v);}
 unsigned rd(unsigned i){bus(true,false,i);return bus(false,true);}
 // Ticks to the next enabled interrupt, at most n.
 uint64_t flag(uint64_t n){for(uint64_t i=1;i<=n;i++){tick();if(d.irq)return i;}return 0;}
};
int main(){try{
 Lab l;auto&d=l.d;d.power_good=1;d.rsp_ready=1;d.seed_valid=0;d.seed_preserve_calendar=0;d.valid=0;d.tick32768=0;
 d.bus_reset=1;d.system_reset=1;l.clk();l.clk();d.bus_reset=0;d.system_reset=0;l.clk();
 for(unsigned v=0;v<256;v++){l.wr(10,v);unsigned r=l.rd(10);need((r&0x7f)==(v&0x7f),"register A stores "+std::to_string(v)+", reads "+std::to_string(r));}
 cases++;
 // Update period: 2^22, 2^20 and 2^15 crystal cycles; none with the test patterns or the divider in reset.
 const unsigned bits[8]={22,20,15,0,0,0,0,0};
 for(unsigned dv=0;dv<8;dv++){
  l.wr(11,0x82);l.wr(10,0x70);l.tick();l.wr(0,0);l.wr(10,dv<<4);l.wr(11,0x12);l.rd(12);
  std::string s="DV "+std::to_string(dv)+": ";
  if(bits[dv]){uint64_t p=uint64_t(1)<<bits[dv],a=l.flag(p);need(a==p/2,s+"period, first update half of it after the divider reset: "+std::to_string(a));
   l.rd(12);need(l.rd(0)==1,s+"one second");a=l.flag(p+1);need(a==p,s+"period of an update "+std::to_string(a));l.rd(12);need(l.rd(0)==2,s+"two seconds");}
  else{need(l.flag(70000)==0,s+"the divider does not run");need(l.rd(0)==0,s+"no update");}
  cases++;
 }
 // Periodic interrupt, table 5: 2^(RS-1) cycles of the 32.768 kHz tap; at 010 rates 1 and 2 are those of 8 and 9.
 for(unsigned dv=0;dv<3;dv++)for(unsigned rs=0;rs<16;rs++){
  l.wr(11,0x82);l.wr(10,0x70);l.tick();l.wr(10,dv<<4|rs);l.wr(11,0xc2);l.rd(12);
  std::string s="DV "+std::to_string(dv)+" RS "+std::to_string(rs);
  unsigned tap=dv==2&&rs<3?rs+7:rs;uint64_t p=(uint64_t(1)<<(tap?tap-1:0))<<(dv==0?7:dv==1?5:0);
  if(!rs){need(l.flag(40000)==0,s+": no interrupt");continue;}
  need(l.flag(2*p)!=0,s+": interrupt");l.rd(12);uint64_t a=l.flag(2*p);need(a==p,s+": period "+std::to_string(a)+" expected "+std::to_string(p));
  // SQW has the same period, half of it high.
  l.wr(11,0x8a);uint64_t high=0;for(uint64_t i=0;i<p;i++){l.tick();high+=d.sqw;}need(high==p/2,s+": SQW duty");
 }
 cases++;
 std::cout<<"{\"passed\":true,\"cases\":"<<cases<<",\"checks\":"<<checks<<"}\n";return 0;
}catch(const std::exception&e){std::cerr<<e.what()<<'\n';return 2;}}
