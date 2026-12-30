// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// The fast input: the same commands with fast at 0 and at 1 give the same
// result bytes, data and backend contents; with fast at 1 seeks and
// transfers take far fewer clocks and the motion outputs still return to
// idle.
#include "Vfdc_lab.h"
#include "verilated.h"
#include <vector>
#include <array>
#include <iostream>
#include <stdexcept>
#include <string>
unsigned checks=0;std::string phase="init";
void need(bool b,const std::string&s){checks++;if(!b)throw std::runtime_error(s+" ("+phase+")");}
struct Lab{
 VerilatedContext c;Vfdc_lab d{&c};std::vector<unsigned char> image=std::vector<unsigned char>(1440*1024);std::array<bool,2160> marks{};
 unsigned unit=0;bool pending=false;unsigned wait=0,reply=0,del=0,requests=0;unsigned long long cycles=0;
 unsigned started=0,active_run=0,longest_active=0;
 void cycle(){
  d.clk=0;d.media_ready=!pending;d.media_rsp_valid=pending&&wait==0;d.media_rdata=reply;d.media_error=0;d.media_deleted=del;d.eval();
  bool a=d.media_valid&&d.media_ready,r=d.media_rsp_valid&&d.media_rsp_ready;unsigned u=d.media_unit,l=d.media_lba,o=d.media_offset,v=d.media_wdata;bool w=d.media_write,m=d.media_mark_deleted;
  d.clk=1;d.eval();c.timeInc(1);d.clk=0;d.eval();c.timeInc(1);cycles++;
  if(r)pending=false;if(pending&&wait)wait--;
  if(a){need(!pending&&u<2&&l<(u?1440U:720U)&&o<512,"bounded single backend request");pending=true;wait=2;requests++;unsigned k=((u?720:0)+l);reply=image[k*512+o];del=marks[k];
   if(w){image[k*512+o]=v;if(o==0)marks[k]=m;}}
  if(d.motion_started)started+=__builtin_popcount(d.motion_started);
  if(d.motion_active){active_run++;if(active_run>longest_active)longest_active=active_run;}else active_run=0;
 }
 void delay(unsigned n){for(unsigned i=0;i<n;i++)cycle();}
 explicit Lab(bool fast){for(unsigned i=0;i<image.size();i++)image[i]=(i*37+(i>>9)*13+0x5a)&255;d.fast=fast;d.a_single_sided=0;d.a_8spt=d.a_10spt=0;d.drive_ready=d.media_present=d.drive_b_ready=d.media_b_present=1;d.cold_reset=1;cycle();d.cold_reset=0;}
 unsigned io(bool w,unsigned a,unsigned v=0){
  d.io_valid=1;d.io_write=w;d.io_address=a;d.io_wdata=v;d.io_rsp_ready=0;d.eval();need(d.io_ready,"FDC I/O ready");cycle();d.io_valid=0;unsigned r=d.io_rdata|(unsigned(d.io_error)<<8);
  d.io_rsp_ready=1;cycle();d.io_rsp_ready=0;return r;
 }
 void wr(unsigned v){unsigned n=0;while(!(d.msr&128)&&n++<100000)cycle();need(n<100000,"FDC RQM before command");need(io(true,5,v)==0,"FDC command byte");}
 unsigned rd(){unsigned n=0;while((d.msr&192)!=192&&n++<100000)cycle();need(n<100000,"FDC result watchdog");return io(false,5);}
 void cmd(std::initializer_list<unsigned> b){for(unsigned v:b)wr(v);cycle();}
 std::vector<unsigned> result(unsigned count=7){std::vector<unsigned> r;for(unsigned i=0;i<count;i++)r.push_back(rd());return r;}
 void irq(){unsigned n=0;while(!d.irq6&&n++<40000000)cycle();need(d.irq6,"FDC completion IRQ watchdog");}
 void init(){need(io(true,2,0x3c)==0,"DOR reset release");delay(50000);need(d.irq6,"reset ready interrupt");for(unsigned i=0;i<4;i++){cmd({8});auto r=result(2);need(r[0]==(0xc0|i)&&r[1]==0,"reset sense interrupt queue");}cmd({3,0xdf,0});need(d.msr==0x80,"Specify DMA idle");}
 unsigned byte(bool w,unsigned v=0,bool terminal=false){unsigned n=0;while(!d.drq2&&n++<4000000){if(d.irq6&&d.state_probe==7)throw std::runtime_error("unexpected FDC result before data ("+phase+")");cycle();}need(d.drq2,"DMA byte watchdog");d.dma_valid=1;d.dma_write=w;d.dma_wdata=v;d.dma_rsp_ready=0;d.eval();need(d.dma_ready,"FDC DACK acceptance");cycle();d.dma_valid=0;
  unsigned r=d.dma_rdata|(unsigned(d.dma_error)<<8);d.dma_rsp_ready=1;cycle();d.dma_rsp_ready=0;d.dma_complete=1;d.tc=terminal;cycle();d.dma_complete=0;d.tc=0;cycle();return r;
 }
};
struct Run{std::vector<unsigned> transcript;std::vector<std::pair<std::string,unsigned long long>> times;unsigned started=0,longest_active=0;std::vector<unsigned char> image;};
Run run(bool fast){
 Run out;Lab l(fast);l.init();auto&t=out.transcript;
 auto add=[&](const std::vector<unsigned>&v){t.insert(t.end(),v.begin(),v.end());};
 auto timed=[&](const std::string&name,auto body){phase=name+(fast?" fast":" original");unsigned long long c0=l.cycles;body();out.times.push_back({name,l.cycles-c0});};
 // SEEK drive A from 0 to 30 (6 ms steps), sense interrupt.
 timed("seek A 0->30",[&]{l.cmd({15,0,30});need(fast||(l.d.msr&1),"drive A busy after SEEK");l.irq();});
 l.cmd({8});add(l.result(2));need(t.back()==30,"seek PCN");
 // READ DATA C30 H0 S1-3, TC on the last byte.
 timed("read 3 sectors",[&]{l.cmd({0x46,0,30,0,1,2,9,0x2a,0xff});for(unsigned i=0;i<3*512;i++)t.push_back(l.byte(false,0,i==3*512-1));l.irq();add(l.result());});
 // Multitrack read from C30 H0 S9 to H1 S2.
 timed("MT read 3 sectors",[&]{l.cmd({0xc6,0,30,0,9,2,9,0x2a,0xff});for(unsigned i=0;i<3*512;i++)t.push_back(l.byte(false,0,i==3*512-1));l.irq();add(l.result());});
 // WRITE DATA one sector, then read it back.
 timed("write 1 sector",[&]{l.cmd({0x45,4,30,1,5,2,9,0x2a,0xff});for(unsigned i=0;i<512;i++)t.push_back(l.byte(true,(i*5)^0x3c,i==511));l.irq();add(l.result());});
 timed("read back",[&]{l.cmd({0x46,4,30,1,5,2,9,0x2a,0xff});for(unsigned i=0;i<512;i++)t.push_back(l.byte(false,0,i==511));l.irq();add(l.result());});
 // TC after 16 bytes: the rest of the sector drains without DMA.
 timed("short read",[&]{l.cmd({0x46,0,30,0,4,2,9,0x2a,0xff});for(unsigned i=0;i<16;i++)t.push_back(l.byte(false,0,i==15));l.irq();add(l.result());});
 // FORMAT two sectors on C30 H1.
 timed("format 2 sectors",[&]{l.cmd({0x4d,4,2,2,0x50,0xe5});for(unsigned r=1;r<=2;r++)for(unsigned f=0;f<4;f++)l.byte(true,f==0?30:f==1?1:f==2?r:2,r==2&&f==3);l.irq();add(l.result());});
 // READ ID and an unserviced DRQ (overrun stays in force).
 timed("read id",[&]{l.cmd({0x4a,0});l.irq();add(l.result());});
 timed("overrun",[&]{l.cmd({0x46,0,30,0,1,2,9,0x2a,0xff});l.delay(5000);l.irq();add(l.result());});
 // Non-DMA read of one sector through the data register.
 timed("PIO read",[&]{l.cmd({3,0xdf,1});l.cmd({0x46,0,30,0,7,2,7,0x2a,0xff});
  for(unsigned i=0;i<512;i++){unsigned n=0;while((l.d.msr&0xe0)!=0xe0&&n++<100000)l.cycle();need(n<100000&&!l.d.drq2,"PIO byte ready");t.push_back(l.io(false,5));}
  l.irq();add(l.result());l.cmd({3,0xdf,0});});
 // Drive B: SEEK to 79, RECALIBRATE; drive A: RECALIBRATE.
 timed("seek B 0->79",[&]{l.io(true,2,0x3d);l.cmd({15,1,79});need(fast||(l.d.msr&2),"drive B busy after SEEK");l.irq();});
 l.cmd({8});add(l.result(2));
 timed("recalibrate B",[&]{l.cmd({7,1});l.irq();});
 l.cmd({8});add(l.result(2));
 timed("recalibrate A",[&]{l.io(true,2,0x1c);l.cmd({7,0});l.irq();});
 l.cmd({8});add(l.result(2));
 l.delay(100);need(l.d.motion_active==0,"motion idle at the end");
 l.cmd({4,0});add(l.result(1));
 out.started=l.started;out.longest_active=l.longest_active;out.image=l.image;return out;
}
int main(){try{
 Run a=run(false),b=run(true);
 phase="compare";
 need(a.transcript.size()==b.transcript.size(),"transcript length");
 for(size_t i=0;i<a.transcript.size();i++)need(a.transcript[i]==b.transcript[i],"result or data byte "+std::to_string(i));
 need(a.image==b.image,"backend image after the run");
 need(a.started==b.started && a.started==4,"one motion start per SEEK/RECALIBRATE that moves");
 need(b.longest_active<=48,"fast: motion_active ends within a controller microsecond");
 std::cout<<"{\"passed\":true,\"property_checks\":"<<checks<<",\"transcript_bytes\":"<<a.transcript.size()<<",\"motion_started\":"<<a.started
  <<",\"longest_motion_active_clocks\":{\"original\":"<<a.longest_active<<",\"fast\":"<<b.longest_active<<"},\"clocks\":{";
 for(size_t i=0;i<a.times.size();i++){
  if(a.times[i].first!="overrun" && a.times[i].first!="read id")need(b.times[i].second*4<a.times[i].second,"fast at least 4 times quicker: "+a.times[i].first);
  std::cout<<(i?",":"")<<"\""<<a.times[i].first<<"\":{\"original\":"<<a.times[i].second<<",\"fast\":"<<b.times[i].second<<"}";
 }
 std::cout<<"}}\n";return 0;
}catch(const std::exception&e){std::cerr<<e.what()<<'\n';return 2;}}
