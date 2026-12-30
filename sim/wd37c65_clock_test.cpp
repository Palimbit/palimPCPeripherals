// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// palim_wd37c65 timing at the CLOCK_HZ of wd37c65_clock_lab, measured in
// clocks and compared with the data sheet: the controller microsecond tick
// (count over 10 ms and every interval), the reset interrupt (first poll),
// step rates, the byte time between DRQs, the overrun limit, the missing
// address mark time and the backend timeout, at 500, 300, 250 and 125
// kbit/s. Prints the measured values. The disk images are made up by the
// test.
#include "Vwd37c65_clock_lab.h"
#include "verilated.h"
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <iostream>
#include <sstream>
#include <stdexcept>
#include <string>
#include <vector>
unsigned checks=0;std::string phase="init";
void need(bool b,const std::string&s){checks++;if(!b)throw std::runtime_error(phase+": "+s);}
enum{T360=0,T12=1,T720=2,T144=3};
enum{M160=0,M180=1,M320=2,M360=3,M720=4,M12=5,M144=6,MNONE=7};
const unsigned spt_of[8]={8,9,8,9,9,15,18,9},sides_of[8]={1,1,2,2,2,2,2,2},cyl_of[8]={40,40,40,40,80,80,80,80};
std::string num(double v){std::ostringstream o;o.precision(10);o<<v;return o.str();}
struct Lab{
 VerilatedContext c;Vwd37c65_clock_lab d{&c};
 std::array<std::vector<uint8_t>,2> image;std::array<unsigned,2> medium{};
 bool pending=false,stall=false;unsigned wait=0,reply=0,requests=0;uint64_t now=0,accepted_at=0,complete_at=0;
 unsigned sectors(unsigned u){return cyl_of[medium[u]]*sides_of[medium[u]]*spt_of[medium[u]];}
 void cycle(){
  d.clk=0;d.media_ready=!pending;d.media_rsp_valid=pending&&wait==0&&!stall;d.media_rdata=reply;d.media_error=0;d.media_deleted=0;d.eval();
  bool a=d.media_valid&&d.media_ready,r=d.media_rsp_valid&&d.media_rsp_ready;unsigned u=d.media_unit,l=d.media_lba,o=d.media_offset,v=d.media_wdata;bool w=d.media_write;
  d.clk=1;d.eval();c.timeInc(1);d.clk=0;d.eval();c.timeInc(1);now++;
  if(r)pending=false;if(pending&&wait)wait--;
  if(a){need(u<2&&l<sectors(u)&&o<512,"backend request inside the image");pending=true;wait=3;requests++;accepted_at=now;reply=image[u][l*512+o];if(w)image[u][l*512+o]=v;}
 }
 void delay(uint64_t n){for(uint64_t i=0;i<n;i++)cycle();}
 void insert(unsigned u,unsigned t,unsigned m){
  medium[u]=m;image[u].assign(size_t(cyl_of[m])*sides_of[m]*spt_of[m]*512,0);
  for(size_t i=0;i<image[u].size();i++)image[u][i]=uint8_t(i*37+(i>>9)*13+u*101+m*7+0x5a);
  unsigned types=d.drive_type&~(3U<<(2*u)),media=d.media_type&~(7U<<(3*u));d.drive_type=types|(t<<(2*u));d.media_type=media|(m<<(3*u));
  d.media_present|=1U<<u;d.drive_installed|=1U<<u;
 }
 Lab(){d.drive_installed=0;d.media_present=0;d.write_protected=0;d.disk_changed=0;d.two_speed_spindle=0;d.dchg_enable=1;d.drive_type=0;d.media_type=0;
  image[0].assign(512,0);image[1].assign(512,0);d.cold_reset=1;d.reset=1;cycle();d.cold_reset=0;cycle();d.reset=0;cycle();}
 // Returns after the clock edge that accepts the access; now is that edge.
 unsigned io(bool w,unsigned a,unsigned v=0){
  d.io_valid=1;d.io_write=w;d.io_address=a;d.io_wdata=v;d.io_rsp_ready=0;d.eval();need(d.io_ready,"I/O ready");cycle();d.io_valid=0;uint64_t at=now;
  unsigned n=0;while(!d.io_rsp_valid&&n++<10)cycle();need(d.io_rsp_valid,"I/O response");
  unsigned r=d.io_rdata|(unsigned(d.io_error)<<8);d.io_rsp_ready=1;cycle();d.io_rsp_ready=0;accepted_io=at;return r;
 }
 uint64_t accepted_io=0;
 void wr(unsigned v){unsigned n=0;while((d.msr&0xc0)!=0x80&&n++<2000000)cycle();need(n<2000000,"RQM before command byte");need((io(true,5,v)&0x100)==0,"command byte accepted");}
 unsigned rd(){unsigned n=0;while((d.msr&0xc0)!=0xc0&&n++<2000000)cycle();need(n<2000000,"result byte ready");return io(false,5)&255;}
 // Sends a command; returns the clock edge that accepted its last byte.
 uint64_t cmd(std::initializer_list<unsigned> b){for(unsigned v:b)wr(v);uint64_t t=accepted_io;cycle();return t;}
 std::vector<unsigned> result(unsigned count=7){std::vector<unsigned> r;for(unsigned i=0;i<count;i++)r.push_back(rd());return r;}
 uint64_t irq(uint64_t limit=200000000){uint64_t start=now;while(!d.irq&&now-start<limit)cycle();need(d.irq,"interrupt");return now;}
 std::vector<unsigned> sense(){cmd({8});return result(2);}
 // One DMA byte. The data sheet byte slot is measured from the clock edge
 // that completes the previous DMA cycle to the next DRQ.
 unsigned byte(bool w,unsigned v,bool terminal,uint64_t&drq_at){
  unsigned n=0;while(!d.drq&&n++<30000000){if(d.irq&&d.state_probe==7)throw std::runtime_error(phase+": result before data");cycle();}
  need(d.drq,"DMA request");drq_at=now;d.dma_valid=1;d.dma_write=w;d.dma_wdata=v;d.dma_rsp_ready=1;d.eval();need(d.dma_ready,"DACK accepted");cycle();d.dma_valid=0;
  unsigned r=d.dma_rdata;cycle();d.dma_rsp_ready=0;d.dma_complete=1;d.tc=terminal;cycle();complete_at=now;d.dma_complete=0;d.tc=0;return r;
 }
};
struct Rate{const char*name;unsigned cr,type,good,bad;double timer_hz,data_hz;};
int main(int argc,char**argv){Verilated::commandArgs(argc,argv);try{
 Lab l;const double F=l.d.clock_hz;
 // MCLK of each control register value: eight times the MFM rate, 4 MHz at
 // 500 kbit/s, 2.4 MHz at 300, 2 MHz at 250 and at 125 kbit/s FM (A/B p.13
 // Table 9). The controller microsecond is two MCLK.
 const Rate rates[]={{"500",0,T144,M144,M720,4e6,500e3},{"300",1,T12,M360,M144,2.4e6,300e3},{"250",2,T720,M720,M144,2e6,250e3},{"125",3,T720,M720,M720,2e6,0}};
 std::ostringstream out;out<<"{\"passed\":true,\"clock_hz\":"<<num(F)<<",\"rates\":[";
 // PC AT mode as a BIOS brings it up.
 phase="bring-up";l.insert(0,T144,M144);need(!(l.io(true,2,0x08)&0x100),"operations register");l.delay(10);l.io(true,2,0x1c);l.irq();for(unsigned i=0;i<4;i++)l.sense();
 bool first=true;
 for(const Rate&k:rates){
  phase=std::string(k.name)+" kbit/s";
  const double mclk=F/k.timer_hz;                 // clocks per MCLK
  const double unit=2*mclk;                       // clocks per controller microsecond
  const double ms=4000*mclk;                      // the 1 ms SRT unit of the 16 MHz clock
  l.insert(0,k.type,k.good);need(l.io(true,7,k.cr)==0,"control register");need(l.d.control==k.cr,"rate selected");
  l.delay(200);
  // Controller microsecond: 10 ms of ticks, and every interval.
  uint64_t window=uint64_t(std::llround(F*0.01)),count=0,last=0,imin=~0ULL,imax=0;
  for(uint64_t i=0;i<window;i++){l.cycle();if(l.d.motion_us_tick){if(last){imin=std::min(imin,l.now-last);imax=std::max(imax,l.now-last);}last=l.now;count++;}}
  double ideal_count=double(window)/unit;
  need(std::fabs(double(count)-ideal_count)<=1.0,"controller microseconds in 10 ms: "+std::to_string(count)+" for "+num(ideal_count));
  need(double(imin)>=std::floor(unit)&&double(imax)<=std::ceil(unit),"controller microsecond interval "+std::to_string(imin)+".."+std::to_string(imax)+" for "+num(unit));
  // Reset interrupt: the first poll after the soft reset ends, 4096 MCLK
  // (1.024 ms at 500 kbit/s, 2.048 ms at 250, A/B p.12).
  need(l.io(true,2,0x18)==0,"soft reset");l.delay(5);l.io(true,2,0x1c);uint64_t release=l.accepted_io;uint64_t t=l.irq()-release;
  for(unsigned i=0;i<4;i++)l.sense();
  double reset_ideal=4096*mclk;need(std::fabs(double(t)-reset_ideal)<=mclk+4,"reset interrupt "+std::to_string(t)+" for "+num(reset_ideal));
  // Step rate: SRT D is 3 ms at 16 MHz (500 kbit/s) and scales with MCLK: 5
  // ms at 300 kbit/s, 6 at 250 and 125 (A/B p.25). The first pulse comes at
  // once and the seek ends after the last one, so 10 steps take nine
  // intervals; the first can be up to 1 ms short (A/B p.24).
  l.cmd({3,0xdf,0x02});l.cmd({7,0});l.irq();l.sense();
  uint64_t s0=l.cmd({15,0,10});uint64_t seek_d=l.irq()-s0;auto s=l.sense();need(s[0]==0x20&&s[1]==10,"seek 10");
  double seek_d_ideal=9*3*ms;
  need(double(seek_d)<=seek_d_ideal+mclk+8&&double(seek_d)+ms>=seek_d_ideal-mclk-8,"SRT D step rate: "+std::to_string(seek_d)+" for "+num(seek_d_ideal));
  l.cmd({3,0x0f,0x02});uint64_t s1=l.cmd({15,0,12});uint64_t seek_0=l.irq()-s1;s=l.sense();need(s[1]==12,"seek 12");
  double seek_0_ideal=1*16*ms;
  need(double(seek_0)<=seek_0_ideal+mclk+8&&double(seek_0)+ms>=seek_0_ideal-mclk-8,"SRT 0 step rate: "+std::to_string(seek_0)+" for "+num(seek_0_ideal));
  l.cmd({3,0xdf,0x02});
  out<<(first?"":",")<<"{\"rate_kbit\":"<<k.name<<",\"control\":"<<k.cr<<",\"clocks_per_mclk\":"<<num(mclk)<<",\"clocks_per_controller_us\":"<<num(unit)
     <<",\"controller_us_in_10ms\":{\"measured\":"<<count<<",\"ideal\":"<<num(ideal_count)<<",\"interval_min\":"<<imin<<",\"interval_max\":"<<imax<<"}"
     <<",\"reset_interrupt_clocks\":{\"measured\":"<<t<<",\"ideal\":"<<num(reset_ideal)<<"}"
     <<",\"seek_10_srt_d_clocks\":{\"measured\":"<<seek_d<<",\"ideal_9_intervals\":"<<num(seek_d_ideal)<<",\"ms\":"<<num(seek_d/F*1e3)<<"}"
     <<",\"seek_2_srt_0_clocks\":{\"measured\":"<<seek_0<<",\"ideal_1_interval\":"<<num(seek_0_ideal)<<",\"ms\":"<<num(seek_0/F*1e3)<<"}";
  first=false;
  if(k.data_hz>0){
   // Byte time: one byte at the data rate (16, 26.67, 32 us) between two
   // DRQs, within one clock (64 MCLK, A/B p.13).
   unsigned c=k.type==T12?5:3,cphys=k.type==T12?10:3;l.cmd({15,0,cphys});l.irq();l.sense();
   l.cmd({0x46,0,c,0,1,2,1,0x1b,0xff});size_t base=size_t(c)*sides_of[k.good]*spt_of[k.good]*512;
   double ideal=F*8/k.data_hz,smin=1e18,smax=0,sum=0;uint64_t drq_at=0,prev=0;
   for(unsigned i=0;i<512;i++){
    need(l.byte(false,0,i==511,drq_at)==l.image[0][base+i],"sector data");
    if(i){double v=double(drq_at-prev);smin=std::min(smin,v);smax=std::max(smax,v);sum+=v;}
    prev=drq_at;
   }
   l.irq();auto r=l.result();need(r[0]==0&&r[1]==0,"read result");
   need(smin>=std::floor(ideal)-1&&smax<=std::ceil(ideal)+1,std::string(k.name)+" kbit/s byte time: "+num(smin)+".."+num(smax)+" for "+num(ideal));
   // Overrun: a DRQ not served within 13 us at 500 kbit/s, 52 MCLK (A/B
   // p.21, doubled at 250 kbit/s, p.7), ends the command (ST1 OR).
   l.cmd({0x46,0,c,0,1,2,1,0x1b,0xff});while(!l.d.drq)l.cycle();uint64_t d0=l.now;uint64_t ov=l.irq()-d0;r=l.result();
   need(r[0]==0x40&&r[1]==0x10,"overrun status");
   double ov_ideal=52*mclk;
   need(std::fabs(double(ov)-ov_ideal)<=mclk+3,"overrun after 52 MCLK: "+std::to_string(ov)+" for "+num(ov_ideal));
   out<<",\"byte_time_clocks\":{\"min\":"<<num(smin)<<",\"max\":"<<num(smax)<<",\"mean\":"<<num(sum/511)<<",\"ideal\":"<<num(ideal)<<",\"ideal_us\":"<<num(8e6/k.data_hz)<<"}"
      <<",\"overrun_clocks\":{\"measured\":"<<ov<<",\"ideal\":"<<num(ov_ideal)<<",\"ideal_us\":"<<num(52e6/k.timer_hz)<<"}";
  }
  // No address mark: two index holes at 300 rpm, 400 ms. At 125 kbit/s every
  // MFM command finds none.
  l.insert(0,k.type,k.bad);unsigned before=l.requests;uint64_t m0=l.cmd({0x46,0,0,0,1,2,1,0x1b,0xff});uint64_t miss=l.irq()-m0;auto r=l.result();
  need(r[0]==0x40&&r[1]==1&&l.requests==before,"missing address mark status");
  double miss_ideal=0.4*F;need(std::fabs(double(miss)-miss_ideal)<=6,"missing address mark time: "+std::to_string(miss)+" for "+num(miss_ideal));
  out<<",\"missing_mark_clocks\":{\"measured\":"<<miss<<",\"ideal\":"<<num(miss_ideal)<<",\"ms\":"<<num(miss/F*1e3)<<"}}";
 }
 // Backend timeout: a request left unanswered fails with overrun after
 // 262144 clocks at 48 MHz, the same 5.46 ms at any clock.
 phase="backend timeout";l.insert(0,T720,M720);need(l.io(true,7,2)==0,"250 kbit/s");l.cmd({7,0});l.irq();l.sense();
 l.stall=true;l.cmd({0x46,0,0,0,1,2,1,0x1b,0xff});while(!l.pending)l.cycle();uint64_t a0=l.accepted_at;uint64_t to=l.irq()-a0;auto r=l.result();
 need(r[0]==0x40&&r[1]==0x10,"backend timeout status");double to_ideal=std::round(262144*F/48e6);
 need(std::fabs(double(to)-to_ideal)<=3,"backend timeout: "+std::to_string(to)+" for "+num(to_ideal));l.stall=false;l.delay(10);
 out<<"],\"backend_timeout_clocks\":{\"measured\":"<<to<<",\"ideal\":"<<num(to_ideal)<<"},\"property_checks\":"<<checks<<",\"cycles\":"<<l.now<<",\"physical_hardware_validated\":false}\n";
 std::cout<<out.str();return 0;
}catch(const std::exception&e){std::cerr<<e.what()<<'\n';return 2;}}
