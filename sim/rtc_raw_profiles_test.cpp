// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
#include "Vrtc_profiles_lab.h"
#include "verilated.h"
#include <iostream>
#include <stdexcept>
#include <string>
#include <array>
unsigned checks=0,cases=0;
void need(bool b,const std::string&s){checks++;if(!b)throw std::runtime_error(s);}
unsigned pack(unsigned v,bool binary){return binary?v:(v/10)*16+v%10;}
struct Lab{
 VerilatedContext c;Vrtc_profiles_lab d{&c};
 void cycle(){d.clk=0;d.eval();++checks;if(!d.equivalent)throw std::runtime_error("RTC profile cycle equivalence");c.timeInc(1);d.clk=1;d.eval();++checks;if(!d.equivalent)throw std::runtime_error("RTC profile cycle equivalence");c.timeInc(1);d.clk=0;d.eval();}
 Lab(){d.power_good=1;d.bus_reset=1;cycle();d.bus_reset=0;cycle();}
 void tick(unsigned n=1){for(unsigned i=0;i<n;i++){d.tick32768=1;cycle();d.tick32768=0;cycle();}}
 void seed(unsigned a,unsigned v){d.seed_address=a;d.seed_data=v;d.seed_valid=1;d.eval();need(d.seed_ready,"snapshot ready");cycle();d.seed_valid=0;cycle();}
 void fresh(unsigned b=2){d.system_reset=1;cycle();d.system_reset=0;for(unsigned i=0;i<64;i++)seed(i,(i==6||i==7||i==8)?1:i==10?0x26:i==11?b:i==13?128:0);cases++;}
 unsigned io(bool w,unsigned a,unsigned v=0,unsigned stall=0){
  d.write=w;d.address=a;d.wdata=v;d.valid=1;d.rsp_ready=0;d.eval();need(d.ready,"RTC ready");cycle();d.valid=0;d.eval();unsigned r=d.rdata|(unsigned(d.error)<<8),op=d.operations;
  for(unsigned i=0;i<stall;i++){cycle();need(d.rsp_valid&&((d.rdata|(unsigned(d.error)<<8))==r)&&d.operations==op,"held response no repeated effects");}
  need(d.rsp_valid,"RTC response");d.rsp_ready=1;cycle();d.rsp_ready=0;return r;
 }
 void wr(unsigned a,unsigned v){io(true,0,a);io(true,1,v);}
 unsigned rd(unsigned a,unsigned stall=0){io(true,0,a);return io(false,1,0,stall);}
 void second(){tick(32768-d.phase_probe);}
 void date(unsigned yy,unsigned mm,unsigned dd,unsigned dow,unsigned h,unsigned min,unsigned sec,bool binary,bool h24){
  fresh((binary?4:0)|(h24?2:0)|128);
  for(auto [a,v]:std::array<std::array<unsigned,2>,7>{{{0,pack(sec,binary)},{2,pack(min,binary)},{4,h24?pack(h,binary):(pack(h%12?h%12:12,binary)|(h>=12?128:0))},{6,pack(dow,binary)},{7,pack(dd,binary)},{8,pack(mm,binary)},{9,pack(yy,binary)}}})wr(a,v);
  wr(11,(binary?4:0)|(h24?2:0));
 }
};
int main(){try{
 Lab l;l.fresh();
 need(l.rd(10)==0x26 && l.rd(11)==2 && l.rd(13)==128,"initial snapshot controls");
 for(unsigned a=14;a<64;a++)for(unsigned v=0;v<256;v++){l.wr(a,v);need(l.rd(a,3)==v,"all50 NVR bytes all256 values");l.d.seed_address=a;l.d.eval();need(l.d.image_data==v,"asynchronous NVR snapshot after guest write");}
 for(unsigned a=14;a<64;a++)for(unsigned v=0;v<256;v++){l.seed(a,v);need(l.rd(a,5)==v,"host seed visible to guest NVR read");l.d.seed_address=a;l.d.eval();need(l.d.image_data==v,"asynchronous NVR snapshot after host seed");}
 need(l.io(false,0)==511,"address port is write only");l.io(true,0,0xd5);need(l.d.index_probe==0x15,"six bit index without AT NMI mask");
 l.fresh();l.tick(32694);need(!l.d.uip,"UIP244us warning boundary");l.tick();need(l.d.uip,"UIP rises before update");l.tick(72);need(l.d.uip&&l.rd(0)==0,"old value during modeled update window");l.tick();need(!l.d.uip&&l.rd(0)==1&&l.d.updates==1,"atomic update end");need(l.rd(12)==0x50,"PF UF independent of enable");need(l.rd(12)==0,"accepted C read clears flags once");
 l.wr(11,0x72);l.tick(32);need(l.d.irq,"periodic IRQ");unsigned c=l.rd(12,83);need((c&0xc0)==0xc0&&!l.d.irq,"C sample and clear");
 l.wr(11,0x92);need(l.rd(11)==0x82,"SET clears UIE");unsigned sec=l.rd(0);l.tick(32768);need(l.rd(0)==sec&&!l.d.uip,"SET suppresses calendar not divider");need((l.rd(12)&0x40)!=0,"periodic continues during SET");
 l.fresh();l.tick(32767);l.io(true,0,11);l.d.valid=1;l.d.write=1;l.d.address=1;l.d.wdata=0x82;l.d.tick32768=1;l.cycle();l.d.tick32768=0;l.d.valid=0;l.d.rsp_ready=1;l.cycle();l.d.rsp_ready=0;need(l.rd(0)==0&&!(l.rd(12)&16),"accepted SET cancels coincident update end");
 for(unsigned rs=1;rs<=15;rs++){
  l.fresh(0x8a);l.wr(10,0x20|rs);unsigned period=rs==1?128:rs==2?256:1U<<(rs-1);l.tick(period-1);need((l.rd(12)&64)==0,"periodic not early");l.tick();need((l.rd(12)&64)!=0,"all15 periodic rates");
  l.tick(period/2);need(l.d.sqw,"SQW upper half");l.wr(11,0x82);need(!l.d.sqw,"SQWE disable");
 }
 // Coincident event cannot be lost behind a C response already sampled.
 l.fresh();l.wr(10,0x23);l.tick(3);l.io(true,0,12);l.d.valid=1;l.d.write=0;l.d.address=1;l.d.tick32768=1;l.cycle();l.d.tick32768=0;l.d.valid=0;need(l.d.rdata==0,"C sampled pre-event");l.tick(8);need(l.d.rdata==0&&l.d.rsp_valid,"held C response stable across events");l.d.rsp_ready=1;l.cycle();l.d.rsp_ready=0;need((l.rd(12)&64)!=0,"new periodic flag survives C read");
 // Calendar month ends, leap-year and century wrap. Independent month table.
 const unsigned months[12]={31,28,31,30,31,30,31,31,30,31,30,31};
 for(bool binary:{false,true})for(unsigned y:{0u,1u,4u,24u,99u})for(unsigned m=1;m<=12;m++){
  unsigned last=months[m-1]+(m==2&&y%4==0);l.date(y,m,last,7,23,59,59,binary,true);l.second();
  need(l.rd(0)==0&&l.rd(2)==0&&l.rd(4)==0&&l.rd(6)==1&&l.rd(7)==1,"midnight rollover");need(l.rd(8)==pack(m==12?1:m+1,binary)&&l.rd(9)==pack(m==12?(y+1)%100:y,binary),"month/year leap calendar");
 }
 for(bool binary:{false,true})for(unsigned h:{0U,10U,11U,12U,22U,23U}){
  l.date(24,3,14,4,h,59,59,binary,false);l.second();unsigned nh=(h+1)%24;need(l.rd(4)==(pack(nh%12?nh%12:12,binary)|(nh>=12?128:0)),"12h AM PM midnight noon");
 }
 l.date(24,1,1,2,12,34,55,false,true);l.wr(1,0xc0);l.wr(3,0xc0);l.wr(5,0xc0);l.wr(11,0x22);l.second();need(l.d.irq&&(l.rd(12)&0xa0)==0xa0,"alarm wildcard IRQ");
 l.wr(1,0);l.wr(3,0);l.wr(5,0);l.second();need(!l.d.irq&&(l.rd(12)&32)==0,"alarm mismatch");
 l.wr(1,0x58);l.wr(3,0x34);l.wr(5,0x12);l.second();need(l.d.irq&&(l.rd(12)&32),"exact alarm match");
 for(unsigned month:{4U,10U}){l.date(24,month,month==4?28:27,1,1,59,59,false,true);l.wr(11,3);l.second();need(l.rd(4)==(month==4?3:1),"documented DSE transition");if(month==10){l.wr(0,0x59);l.wr(2,0x59);l.second();need(l.rd(4)==2,"autumn DSE once per day");}}
 l.date(22,4,24,1,1,59,59,false,true);l.wr(11,3);l.second();need(l.rd(4)==3,"April last Sunday can be day24");
 // Host seeding policies differ intentionally between the consumers.
 for(bool preserve:{false,true}){
  l.d.seed_preserve_calendar=0;
  l.date(24,10,27,1,1,59,59,false,true);l.wr(11,3);l.second();
  need(l.rd(4)==1,"autumn transition before host reload");
  l.wr(0,0x59);l.wr(2,0x59);
  l.d.seed_preserve_calendar=preserve;l.seed(20,0x55);l.second();
  need(l.rd(4)==((preserve && l.d.profile1512)?2:1),"machine-specific host seed policy");
 }
 l.d.seed_preserve_calendar=0;
 l.wr(20,0x74);l.wr(35,0x8e);l.wr(63,0xad);
 need(l.d.nv_config_pair==0x8e74 && l.d.drive_config==0x8e && l.d.config_checksum==0xad,"independent board configuration taps");
 // PS-low clears VRT. First D read observes old invalid state then rearms.
 l.d.power_good=0;l.cycle();need(l.rd(13)==0,"PS invalidates VRT");l.d.power_good=1;l.cycle();need(l.rd(13,57)==0,"D samples invalid before rearm");need(l.rd(13)==128,"HD146818 D read rearms VRT");l.wr(13,0);need(l.rd(13)==128,"D write has no effect");
 l.d.power_good=0;l.cycle();l.d.power_good=1;l.d.seed_address=13;l.d.eval();need(l.d.image_data==0,"snapshot D invalid");l.cycle();need(l.d.image_data==0,"snapshot D does not rearm VRT");l.rd(13);
 l.fresh();l.tick(32);l.d.seed_address=12;l.d.eval();need(l.d.image_data==0,"snapshot excludes transient C flags");l.cycle();need((l.rd(12)&64)!=0,"snapshot does not clear C flags");
 l.fresh();l.wr(11,0xff);l.wr(14,0xa5);l.wr(0,0x45);l.tick(100);unsigned phase=l.d.phase_probe;l.d.system_reset=1;l.cycle();l.d.system_reset=0;need(l.rd(11)==0x87&&l.rd(14)==0xa5&&l.rd(0)==0x45&&l.d.phase_probe==phase,"system reset retains battery clock RAM formats");
 l.d.bus_reset=1;l.cycle();l.d.bus_reset=0;need(l.rd(14)==0xa5&&l.rd(0)==0x45&&l.rd(10)==0x26,"cold bus reset also retains battery state");
 l.wr(10,0x76);l.tick(40000);need(!l.d.uip&&l.rd(0)==0x45,"divider reset inhibits updates");l.wr(11,2);l.wr(10,0x26);l.tick(16383);need(l.rd(0)==0x45,"first post-divider update not early");l.tick();need(l.rd(0)==0x46,"modeled500ms first post-divider update");
 l.io(true,0,10);need((l.io(true,1,0x36)&256)!=0,"unsupported divider test mode explicit boundary");
 l.fresh();unsigned ticks=0;for(unsigned i=0;i<375000;i++){l.d.eval();ticks+=l.d.clock_tick;l.cycle();}need(ticks==256,"exact nominal32768Hz service clock");
 // Raw calendar writes at the next update: both hour formats, all fields.
 unsigned raw_update_cases=0;
 for(bool h24:{false,true})for(unsigned field:{0u,2u,4u,6u,7u,8u,9u})
  for(unsigned raw:{0u,8u,9u,10u,15u,16u,25u,26u,41u,57u,89u,96u,121u,128u,137u,138u,143u,144u,153u,154u,159u,160u,175u,255u}){
   l.date(99,12,31,7,23,59,59,false,h24);l.wr(field,raw);
   l.second();raw_update_cases++;
  }
 // Deterministic raw handshakes, reset, power and loader contention.
 uint32_t state=0x16401468;
 for(unsigned i=0;i<200000;i++){
  state^=state<<13;state^=state>>17;state^=state<<5;
  l.d.valid=(state&7)==1;l.d.seed_valid=(state&31)==3;
  l.d.rsp_ready=state&1;l.d.write=(state>>1)&1;l.d.address=(state>>2)&1;l.d.wdata=state>>16;
  l.d.seed_address=(state>>8)&63;l.d.seed_data=state>>24;l.d.seed_preserve_calendar=(state>>7)&1;
  l.d.tick32768=(i%3)==0;l.d.bus_reset=(state&0x1fff)==0;
  l.d.system_reset=(state&0xfff)==1;l.d.power_good=(state&511)!=3;l.cycle();
 }
 std::cout<<"{\"passed\":true,\"cases\":"<<cases<<",\"property_checks\":"<<checks<<",\"raw_update_cases\":336,\"month_end_cases\":120,\"NVR_patterns\":12800,\"periodic_rates\":15}\n";return 0;
 }catch(const std::exception&e){std::cerr<<e.what()<<'\n';return 2;}}
