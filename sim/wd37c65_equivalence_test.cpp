// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// Cycle equivalence of the frozen palim_wd37c65_fdc765_previous (e33dc89) at
// its default parameters and the frozen copy at 757694d. Seeded pseudo-random phases (any port, operations and
// control register values, mode switches, command and argument bytes, drive
// and medium types, straps, disk change, DMA in either direction, TC, backend
// delays and errors, RST and power-on resets) alternate with orderly BIOS-like
// phases that bring up PC AT mode and complete DMA transfers at 250, 300 and
// 500 kbit/s. One 30 million cycle phase waits out a backend timeout and a
// missing address mark at the default times. Every output is compared before
// and after each clock edge.
#include "Vwd37c65_equivalence_lab.h"
#include "verilated.h"
#include <algorithm>
#include <array>
#include <cstdint>
#include <deque>
#include <iostream>
#include <stdexcept>
#include <string>
struct Rng{uint64_t s;uint32_t next(){s^=s<<13;s^=s>>7;s^=s<<17;return uint32_t(s>>11);}unsigned below(unsigned n){return next()%n;}bool chance(unsigned n){return below(n)==0;}};
struct Op{bool write;unsigned address,value;};
int main(){try{
 VerilatedContext c;Vwd37c65_equivalence_lab d{&c};
 uint64_t cycles=0,compares=0;const uint64_t total=120000000;
 std::array<uint64_t,16> states{};std::array<uint64_t,4> modes{},rates{};uint64_t results=0,dma_bytes=0,pio_bytes=0,media_requests=0,seeks=0,resets=0,commands=0,missing=0,missing_ends=0,longest_missing=0,run=0,stalled=0;
 Rng r{0x2545f4914f6cdd1dULL};std::deque<Op> queue;
 bool io_busy=false,dma_busy=false,media_busy=false;unsigned media_wait=0,complete_in=0,dma_count=0,last_op=0,planned=0,spt=18,dstep=0;bool orderly=false,stall=false;std::array<unsigned,2> host_c{};
 auto check=[&](){compares++;if(!d.equivalent)throw std::runtime_error("WD37C65 cycle equivalence at cycle "+std::to_string(cycles));};
 auto push=[&](bool w,unsigned a,unsigned v=0){queue.push_back({w,a,v&255});};
 // Orderly phase: a readable medium in drive A at the selected rate; seek and
 // read or write runs of sectors with TC on the last byte, as a BIOS does.
 auto orderly_program=[&](){
  unsigned h=r.below(2),cyl=r.chance(8)?r.below(dstep?40:80):std::min(host_c[0]+r.below(3),dstep?39u:79u),sct=1+r.below(spt),n=1+r.below(2);
  static const unsigned ops[]={0x46,0x45,0x4c,0x49,0xc6,0x46,0x46,0x45,0x51};
  switch(r.below(24)){
   case 0:push(true,5,3);push(true,5,r.chance(2)?0xff:0xef);push(true,5,0x02);break;
   case 1:push(true,5,7);push(true,5,0);push(true,0xff);push(true,5,8);host_c[0]=0;seeks++;break;
   case 2:case 3:push(true,5,15);push(true,5,h<<2);push(true,5,cyl<<dstep);push(true,0xff);push(true,5,8);host_c[0]=cyl;seeks++;break;
   case 4:push(true,5,0x4a);push(true,5,h<<2);break;
   default:{unsigned op=ops[r.below(9)];last_op=op&31;planned=n*512;dma_count=0;push(true,5,op);push(true,5,h<<2);push(true,5,host_c[0]);push(true,5,h);push(true,5,sct);push(true,5,2);push(true,5,spt);push(true,5,0x1b);push(true,5,op==0x51?1:0xff);}
  }
  commands++;
 };
 auto program=[&](){
  unsigned unit=r.below(4),headbit=r.below(2),cyl=r.chance(6)?r.below(84):host_c[unit&1],h=r.chance(12)?r.below(3):headbit;
  unsigned s=r.chance(8)?r.below(20):1+r.below(18),eot=r.chance(6)?r.below(20):r.chance(3)?18:s+r.below(3);
  switch(r.chance(25)?0:1+r.below(22)){
   case 0:{static const unsigned v[]={0x1c,0x2d,0x3c,0x14,0x0c,0x08,0x00,0x80,0x8c,0x84,0x1e,0x2f,0x9c};push(true,2,r.chance(8)?r.next():v[r.below(13)]);if(r.chance(2))push(false,7);break;}
   case 1:push(true,5,3);push(true,5,r.chance(4)?r.next():0xf0|r.below(16));push(true,5,r.chance(16)?1:r.chance(16)?r.next():0);break;
   case 2:cyl=r.chance(3)?r.below(84):r.below(12);push(true,5,15);push(true,5,unit|headbit<<2);push(true,5,cyl);host_c[unit&1]=cyl;seeks++;break;
   case 3:push(true,5,7);push(true,5,unit);host_c[unit&1]=0;seeks++;break;
   case 4:case 5:push(true,5,8);break;
   case 6:push(true,5,4);push(true,5,unit|headbit<<2);break;
   case 7:push(true,5,r.chance(4)?0x0a:0x4a);push(true,5,unit|headbit<<2);break;
   case 8:last_op=13;push(true,5,0x4d);push(true,5,unit|headbit<<2);push(true,5,r.chance(4)?r.next():2);push(true,5,r.chance(4)?r.below(20):1+r.below(3));push(true,5,0x54);push(true,5,0xe5);break;
   case 9:{static const unsigned a[]={0,1,2,3,4,5,6,7};push(r.below(2),a[r.below(8)],r.next());break;}
   case 10:push(false,r.below(8));break;
   case 11:case 12:push(true,7,r.below(4));break;
   default:{static const unsigned ops[]={0x46,0x45,0x4c,0x49,0xc6,0xc5,0x66,0x42,0x51,0x59,0x5d,0x06,0x26,0xe6};
    unsigned op=ops[r.below(14)];last_op=op&31;push(true,5,op);push(true,5,unit|headbit<<2);push(true,5,cyl);push(true,5,h);push(true,5,s);
    push(true,5,r.chance(10)?r.below(4):2);push(true,5,eot);push(true,5,0x1b);push(true,5,r.chance(6)?2:r.chance(5)?1:0xff);}
  }
  commands++;
 };
 d.drive_installed=3;d.drive_type=3|(2<<2);d.media_type=6|(4<<3);d.media_present=3;d.dchg_enable=1;
 d.cold_reset=1;d.reset=1;d.clk=0;d.eval();d.clk=1;d.eval();d.clk=0;d.cold_reset=0;d.reset=0;d.eval();
 for(cycles=0;cycles<total;cycles++){
  if(cycles%10000000==0){
   const uint64_t p=cycles/10000000;const bool timeouts=p>=4&&p<=6;
   orderly=p%2==1||timeouts;
   if(!timeouts||p==4){queue.clear();stall=false;}
   if(orderly&&(!timeouts||p==4)){
    // 1.44M at 500, 720K at 250, or 360K double stepped in a 1.2M drive at 300.
    static const unsigned cfg[3][5]={{3,6,0,18,0},{2,4,2,9,0},{1,3,1,9,1}};const unsigned*k=cfg[timeouts?0:(cycles/20000000)%3];
    d.drive_installed=3;d.drive_type=k[0]|(2<<2);d.media_type=k[1]|(4<<3);d.media_present=3;d.write_protected=0;d.two_speed_spindle=0;spt=k[3];dstep=k[4];
    // The head stays where it was through SRST and one RECALIBRATE stops
    // after 77 steps: recalibrate twice.
    push(true,2,0x08);push(true,2,0x1c);push(true,7,k[2]);push(true,5,3);push(true,5,0xff);push(true,5,0x02);
    push(true,0xff);for(unsigned i=0;i<4;i++)push(true,5,8);
    for(unsigned i=0;i<2;i++){push(true,5,7);push(true,5,0);push(true,0xff);push(true,5,8);}host_c={0,0};
    if(timeouts){
     // The backend never answers (0xfe), then the 1.44M medium at 250 kbit/s;
     // 0xfd waits until the command has ended and its result was read.
     auto read=[&](){last_op=6;planned=512;dma_count=0;for(unsigned v:{0x46u,0u,0u,0u,1u,2u,18u,0x1bu,0xffu})push(true,5,v);};
     push(true,0xfe);read();push(true,0xfd);push(true,7,2);read();push(true,0xfd);push(true,7,0);
    }
   }
  }
  d.cold_reset=!orderly&&r.chance(3000000);d.reset=!orderly&&r.chance(1000000);if(d.cold_reset||d.reset)resets++;
  if(!orderly){
   if(r.chance(400000))d.drive_installed^=1+r.below(3);if(r.chance(300000))d.drive_type^=r.next()&15;if(r.chance(300000))d.media_type^=r.next()&63;
   if(r.chance(400000))d.media_present^=1+r.below(3);if(r.chance(300000))d.write_protected^=1+r.below(3);if(r.chance(200000))d.disk_changed^=1+r.below(3);
   if(r.chance(500000))d.two_speed_spindle^=1;if(r.chance(500000))d.dchg_enable^=1;
  }
  if(!io_busy&&orderly){
   bool rqm=d.msr&0x80,dio=d.msr&0x40;
   if(rqm&&dio){d.io_valid=1;d.io_write=0;d.io_address=5;}
   else if(!queue.empty()&&queue.front().address==0xff){if(d.irq)queue.pop_front();}
   else if(!queue.empty()&&queue.front().address==0xfd){if(!(d.msr&0x10)){queue.pop_front();stall=false;}}
   else if(!queue.empty()&&queue.front().address==0xfe){queue.pop_front();stall=true;}
   else if((rqm||(!queue.empty()&&queue.front().address!=5))&&r.chance(4)){if(queue.empty())orderly_program();Op o=queue.front();queue.pop_front();d.io_valid=1;d.io_write=o.write;d.io_address=o.address;d.io_wdata=o.value;}
   if(d.io_valid)io_busy=true;
  }else if(!io_busy){
   bool result=(d.msr&0xc0)==0xc0,pio=(d.msr&0xa0)==0xa0;
   if(result&&r.chance(2)){d.io_valid=1;d.io_write=0;d.io_address=5;}
   else if(pio&&r.chance(2)){d.io_valid=1;d.io_write=!(d.msr&0x40);d.io_address=5;d.io_wdata=r.next();}
   else if(r.chance((d.msr&0x90)==0x10?3000:2)){if(queue.empty())program();Op o=queue.front();queue.pop_front();d.io_valid=1;d.io_write=o.write;d.io_address=o.address&7;d.io_wdata=o.value;}
   else if(r.chance(200)){d.io_valid=1;d.io_write=0;d.io_address=4;}
   if(d.io_valid)io_busy=true;
  }
  d.io_rsp_ready=!r.chance(3);d.dma_rsp_ready=!r.chance(3);
  d.dma_complete=0;d.tc=0;
  if(complete_in){if(--complete_in==0){d.dma_complete=1;d.tc=orderly?dma_count==planned:r.chance(3000)||(dma_count%512==0&&r.chance(2));}}
  if(!dma_busy&&!complete_in&&d.drq&&r.chance(2)){d.dma_valid=1;bool write=last_op==5||last_op==9||last_op==13||last_op==17||last_op==25||last_op==29;d.dma_write=!orderly&&r.chance(40)?!write:write;d.dma_wdata=r.next();dma_busy=true;}
  if(!orderly&&r.chance(2000000))d.tc=1;
  d.media_ready=!media_busy&&!r.chance(5);d.media_rsp_valid=media_busy&&media_wait==0&&!stall;if(stall)stalled++;
  if(d.media_rsp_valid){d.media_rdata=uint8_t(d.media_lba*37+d.media_offset*11+0x5a);d.media_error=!orderly&&r.chance(4000)?1+r.below(7):0;d.media_deleted=(d.media_lba%23)==5;}
  d.clk=0;d.eval();check();
  bool io_acc=d.io_valid&&d.io_ready,dma_acc=d.dma_valid&&d.dma_ready,media_acc=d.media_valid&&d.media_ready,media_done=d.media_rsp_valid&&d.media_rsp_ready;
  bool dma_rsp=d.dma_rsp_valid&&d.dma_rsp_ready;
  if(d.io_rsp_valid&&d.io_rsp_ready&&d.io_address==5&&!d.io_write&&!d.io_error)results++;
  d.clk=1;d.eval();check();c.timeInc(1);d.clk=0;d.eval();check();c.timeInc(1);
  states[d.state_probe&15]++;modes[d.mode&3]++;rates[d.control&3]++;if(d.state_probe==13){missing++;run++;}else if(run){missing_ends++;longest_missing=std::max(longest_missing,run);run=0;}
  if(io_acc){d.io_valid=0;io_busy=false;if(d.io_address==5&&(d.msr&0x20))pio_bytes++;}
  if(dma_acc){d.dma_valid=0;dma_count++;dma_bytes++;}
  if(dma_busy&&!d.dma_valid&&(dma_rsp||!d.dma_rsp_valid)){dma_busy=false;complete_in=1+r.below(3);}
  if(media_done)media_busy=false;
  if(media_acc){media_busy=true;media_wait=r.chance(4)?r.below(60):0;media_requests++;}
  else if(media_busy&&media_wait)media_wait--;
 }
 std::cout<<"{\"passed\":true,\"cycles\":"<<total<<",\"compares\":"<<compares<<",\"commands\":"<<commands<<",\"result_bytes\":"<<results
  <<",\"dma_bytes\":"<<dma_bytes<<",\"pio_bytes\":"<<pio_bytes<<",\"media_requests\":"<<media_requests<<",\"seek_commands\":"<<seeks<<",\"resets\":"<<resets
  <<",\"missing_mark_cycles\":"<<missing<<",\"missing_mark_waits\":"<<missing_ends<<",\"longest_missing_mark_wait\":"<<longest_missing<<",\"backend_stall_cycles\":"<<stalled<<",\"state_cycles\":[";
 for(unsigned i=0;i<16;i++)std::cout<<(i?",":"")<<states[i];
 std::cout<<"],\"mode_cycles\":[";for(unsigned i=0;i<4;i++)std::cout<<(i?",":"")<<modes[i];
 std::cout<<"],\"control_cycles\":[";for(unsigned i=0;i<4;i++)std::cout<<(i?",":"")<<rates[i];std::cout<<"]}\n";return 0;
}catch(const std::exception&e){std::cerr<<e.what()<<'\n';return 2;}}
