// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
#include "Vcpu_pit_lab.h"
#include "verilated.h"
#include <iostream>
#include <stdexcept>
#include <string>
#include <array>
unsigned checks=0,cases=0;
void need(bool v,const std::string& s){checks++;if(!v)throw std::runtime_error(s);}
struct Lab{
 VerilatedContext context;Vcpu_pit_lab d{&context};
 void cycle(){d.clk=0;d.eval();context.timeInc(1);d.clk=1;d.eval();context.timeInc(1);d.clk=0;d.eval();}
 void reset(){d.reset=1;cycle();d.reset=0;cycle();cases++;}
 void clock(){d.rise=1;cycle();d.rise=0;cycle();d.fall=1;cycle();d.fall=0;cycle();}
 void cw(unsigned v){d.data=v;d.control=1;cycle();d.control=0;cycle();}
 void wr(unsigned v){d.data=v;d.write_count=1;cycle();d.write_count=0;cycle();}
 unsigned rd(){d.read_count=1;d.eval();unsigned v=d.rdata;cycle();d.read_count=0;cycle();return v;}
 void load(unsigned mode,unsigned n,bool bcd=false,unsigned access=3){cw((access<<4)|(mode<<1)|bcd);wr(access==2?n>>8:n&255);if(access==3)wr(n>>8);clock();}
 unsigned io(bool write,unsigned a,unsigned v=0,unsigned stall=0){
  d.address=a;d.wdata=v;d.write=write;d.valid=1;d.rsp_ready=0;d.eval();need(d.ready,"system IO ready");cycle();d.valid=0;d.eval();
  unsigned r=d.io_rdata;bool e=d.error;unsigned op=d.operations;
  for(unsigned i=0;i<stall;i++){cycle();need(d.rsp_valid && d.io_rdata==r && d.error==e && d.operations==op,"system response held without repeated effect");}
  need(d.rsp_valid,"system response");d.rsp_ready=1;cycle();d.rsp_ready=0;return r|(unsigned(e)<<8);
 }
 unsigned pio(bool write,unsigned a,unsigned v=0,unsigned stall=0){
  d.p_address=a;d.p_wdata=v;d.p_write=write;d.p_valid=1;d.p_rsp_ready=0;d.eval();need(d.p_ready,"PIT IO ready");cycle();d.p_valid=0;d.eval();
  unsigned r=d.p_rdata;bool e=d.p_error;unsigned op=d.p_operations;
  for(unsigned i=0;i<stall;i++){cycle();need(d.p_rsp_valid && d.p_rdata==r && d.p_error==e && d.p_operations==op,"PIT response held without byte advance");}
  need(d.p_rsp_valid,"PIT response");d.p_rsp_ready=1;cycle();d.p_rsp_ready=0;return r|(unsigned(e)<<8);
 }
};
unsigned raw(unsigned n,bool bcd){if(!bcd)return n&65535;unsigned r=0;for(unsigned i=0;i<4;i++){r|=(n%10)<<(4*i);n/=10;}return r;}
int main(){try{
 Lab l;
 // An independent expected period/count sequence, including binary/decimal maxima.
 for(bool bcd:{false,true})for(unsigned mode=0;mode<6;mode++)for(unsigned n:{2U,3U,4U,5U,9U,10U,17U,100U}){
  l.d.gate=0;l.reset();l.load(mode,raw(n,bcd),bcd);l.d.gate=1;l.cycle();
  bool triggered=mode==1||mode==2||mode==3||mode==5;
  if(triggered)l.clock();
  unsigned c=n;bool out=mode!=0&&mode!=1,terminal=false;
  need(l.d.count==raw(n,bcd) && l.d.out==out,"initial counter load");
  for(unsigned i=1;i<2*n+4;i++){
   if(mode==2){if(c==1){c=n;out=true;}else{c--;if(c==1)out=false;}}
   else if(mode==3){unsigned step=(c&1)?(out?1:3):2;if(c==step){c=n;out=!out;}else c-=step;}
   else {c=(c+(bcd?10000:65536)-1)%(bcd?10000:65536);if(c==0&&!terminal){terminal=true;out=mode<2;}else if(terminal&&mode>=4)out=true;}
   l.clock();need(l.d.count==raw(c,bcd),"mode count progression m"+std::to_string(mode));need(l.d.out==out,"mode waveform m"+std::to_string(mode));
  }
 }
 for(bool bcd:{false,true}){
  l.d.gate=1;l.reset();l.load(0,0,bcd);unsigned max=bcd?10000:65536;
  for(unsigned i=1;i<=max;i++){l.clock();need(l.d.out==(i==max),"zero count maximum terminal");need(l.d.count==raw(max-i,bcd),"zero count maximum count");}
 }
 // Mode0 gate pause and load while stopped; first byte inhibits a live count.
 l.d.gate=0;l.reset();l.load(0,0x1234);for(unsigned i=0;i<8;i++)l.clock();need(l.d.count==0x1234,"gate stops count, not loading");
 l.d.gate=1;l.clock();need(l.d.count==0x1233,"gate resume");l.wr(0x78);l.clock();need(l.d.count==0x1233,"first byte stops mode0");l.wr(0x56);l.clock();need(l.d.count==0x5678,"complete pair reloads");
 // Pending latch is immutable until both bytes are consumed. Live pointer independent.
 l.cw(0);unsigned frozen=l.d.count;l.clock();need(l.rd()==(frozen&255),"latch first byte");l.cw(0);l.clock();need(l.rd()==(frozen>>8),"latch second byte not overwritten");need(l.rd()==(l.d.count&255),"live read byte phase");
 // Reprogram clears byte phases; LSB-only/MSB-only zero the other half.
 for(unsigned access:{1U,2U}){l.d.gate=0;l.reset();l.load(0,0x3500|(access==1?0x27:0),false,access);need(l.d.count==(access==1?0x27:0x3500),"single byte format");}
 // Mode1/5 retrigger and deferred rewrite; gate level does not pause one shot.
 for(unsigned mode:{1U,5U}){l.d.gate=0;l.reset();l.load(mode,5);l.d.gate=1;l.clock();l.clock();l.d.gate=0;l.clock();need(l.d.count==3,"one shot ignores gate level");l.wr(9);l.wr(0);l.clock();need(l.d.count==2,"one shot rewrite deferred");l.d.gate=1;l.clock();need(l.d.count==9,"retrigger loads new count");cases++;}
 // Periodic rewrite takes effect at next boundary, gate forces high and reloads.
 for(unsigned mode:{2U,3U,6U,7U}){l.d.gate=0;l.reset();l.load(mode,6);l.d.gate=1;l.clock();l.clock();l.wr(8);l.wr(0);need(l.d.count==(mode==2||mode==6?5:4),"periodic rewrite does not restart");l.d.gate=0;l.cycle();need(l.d.out,"periodic gate immediately high");l.d.gate=1;l.clock();need(l.d.count==8,"periodic gate reload");}
 // Published mode3 count sequences distinguish the 8253 odd-count algorithm.
 for(unsigned n:{4U,5U}){
  l.d.gate=0;l.reset();l.load(3,n);l.d.gate=1;l.clock();
  const std::array<unsigned,10> even={2,4,2,4,2,4,2,4,2,4},odd={4,2,5,2,5,4,2,5,2,5};
  const std::array<bool,10> eo={1,0,0,1,1,0,0,1,1,0},oo={1,1,0,0,1,1,1,0,0,1};
  for(unsigned i=0;i<10;i++){l.clock();need(l.d.count==(n==4?even[i]:odd[i]) && l.d.out==(n==4?eo[i]:oo[i]),"published square-wave sequence");}
 }
 l.d.gate=1;l.reset();l.load(4,2);l.clock();l.clock();need(!l.d.out,"strobe terminal");l.d.gate=0;l.clock();need(l.d.out&&l.d.count==0,"strobe ends even with gate disabled");
 l.d.gate=1;l.reset();l.load(4,20);l.clock();l.wr(7);l.clock();need(l.d.count==18,"mode4 first byte leaves count running");l.wr(0);l.clock();need(l.d.count==7,"mode4 full write reloads next clock");
 // Maximum periodic divisors exercise zero-as-65536/10000, no short period.
 for(bool bcd:{false,true})for(unsigned mode:{2U,3U}){
  unsigned max=bcd?10000:65536;l.d.gate=0;l.reset();l.load(mode,0,bcd);l.d.gate=1;l.clock();unsigned lows=0,rises=0;bool previous=l.d.out;
  for(unsigned i=0;i<max;i++){l.clock();lows+=!l.d.out;rises+=!previous&&l.d.out;previous=l.d.out;}
  need(rises==1 && lows==(mode==2?1:max/2),"maximum periodic divisor");
 }
 // Invalid BCD/periodic one count must be reported, never treated as 8254 readback.
 l.d.gate=0;l.reset();l.cw(0x15);l.d.data=0xfa;l.d.write_count=1;l.d.eval();need(l.d.bad_count,"invalid BCD boundary");l.d.write_count=0;
 l.reset();need((l.pio(true,3,0xc0)&256)!=0,"8253 rejects select11");need(l.pio(false,3)==511,"control read undefined boundary");
 for(unsigned c=0;c<3;c++){l.pio(true,3,(c<<6)|0x30);l.pio(true,c,0x34+c,53);l.pio(true,c,0x12,19);}
 for(unsigned i=0;i<100;i++)l.cycle();
 l.pio(true,3,0x80);unsigned low=l.pio(false,2,0,81),high=l.pio(false,2,0,81);need(low==0x36&&high==0x12,"PIT accepted read advances byte once");
 unsigned ticks=0;for(unsigned i=0;i<480000;i++){l.cycle();ticks+=l.d.p_tick;}
 need(ticks==11931||ticks==11932,"nominal 1.193181667MHz clock from48MHz");
 // System status and all writable configurations, including held read responses.
 l.reset();l.io(true,0x61,0xb0);need(l.io(false,0x60)==0x2d,"reset status1");
 for(unsigned v=0;v<256;v++){l.io(true,0x64,v);need(l.io(false,0x60,0,3)==((v&0x72)|0x0d),"status1 fixed and writable bits");l.io(true,0x65,v);l.io(true,0x61,0xb4);need((l.io(false,0x62)&15)==(v&15),"status2 low nibble");l.io(true,0x61,0xb0);need((l.io(false,0x62)&15)==(v>>4),"status2 high nibble");}
 l.d.pit_out2=1;l.io(true,0x61,0x33);need(l.d.gate2 && l.d.speaker && (l.io(false,0x62)&32),"gate2 speaker and OUT2 status");l.io(true,0x61,0x31);need(!l.d.speaker,"speaker AND");
 l.io(true,0xa0,0x80);l.d.ndp_irq=1;l.cycle();need(l.d.nmi,"NDP enabled NMI");l.io(true,0xa0,0);need(!l.d.nmi,"NMI mask");l.d.ndp_irq=0;
 l.io(true,0x61,0);l.io(true,0xa0,0x80);l.d.parity_error=1;l.d.io_check=1;l.cycle();l.d.parity_error=0;l.d.io_check=0;l.cycle();need(l.d.nmi&&(l.io(false,0x62)&0xc0)==0xc0,"parity latched");l.io(true,0x61,0x30);l.cycle();need(!l.d.nmi,"parity disabled clears latches");l.d.io_check=1;need((l.io(false,0x62)&0x40)!=0,"disabled external parity raw read");l.d.io_check=0;
 l.io(true,0x61,0x40);l.d.keyboard_data=0xa5;l.d.keyboard_valid=1;l.cycle();l.d.keyboard_valid=0;need(l.d.irq1&&l.d.keyboard_ack&&!l.d.keyboard_ready,"keyboard one pending byte");need(l.io(false,0x60,0,100)==0xa5,"keyboard accepted read");need(!l.d.irq1&&!l.d.keyboard_ack,"keyboard read acknowledgement");
 l.d.keyboard_valid=1;l.cycle();l.d.keyboard_valid=0;l.io(true,0x61,0xc0);need(!l.d.irq1,"PB7 disables keyboard");
 need(l.io(false,0x64)==511,"write-only status rejects read");
 l.d.valid=1;l.d.write=1;l.d.address=0x66;l.cycle();l.d.valid=0;need(l.d.reset_request,"software reset one pulse");l.d.system_reset=1;l.cycle();need(!l.d.reset_request&&l.d.rsp_valid,"system reset retains response");l.d.system_reset=0;l.d.rsp_ready=1;l.cycle();l.d.rsp_ready=0;
 std::cout<<"{\"passed\":true,\"cases\":"<<cases<<",\"property_checks\":"<<checks<<",\"maximum_binary_clocks\":65536,\"maximum_BCD_clocks\":10000}\n";return 0;
 }catch(const std::exception& e){std::cerr<<e.what()<<'\n';return 2;}}
