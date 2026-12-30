// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// Cycle equivalence of palim_fdc765 and its frozen previous version under
// seeded pseudo-random command streams, DMA, programmed I/O, backend delays,
// errors, drive changes and resets, alternating with orderly BIOS-like
// phases that complete DMA transfers. Any output difference fails.
// Three cases where the module now follows the data sheet and the previous
// versions did not are kept out of the traffic, whatever byte sequence leads
// to them: SCAN commands, an H byte other than the HD bit, and a SEEK beyond
// cylinder 77 (its RECALIBRATE needs more than 77 steps). fdc-datasheet
// covers them.
#include "Vfdc_equivalence_lab.h"
#include "verilated.h"
#include <array>
#include <cstdint>
#include <deque>
#include <iostream>
#include <stdexcept>
#include <string>
struct Rng{uint64_t s;uint32_t next(){s^=s<<13;s^=s>>7;s^=s<<17;return uint32_t(s>>11);}unsigned below(unsigned n){return next()%n;}bool chance(unsigned n){return below(n)==0;}};
struct Op{bool write;unsigned address,value;};
int main(){try{
 VerilatedContext c;Vfdc_equivalence_lab d{&c};
 uint64_t cycles=0,compares=0;const uint64_t total=100000000;
 std::array<uint64_t,16> states{};std::array<uint64_t,8> first_status{};bool first_result=true;uint64_t results=0,dma_bytes=0,pio_bytes=0,media_requests=0,seeks=0,resets=0,commands=0;
 Rng r{0x9e3779b97f4a7c15ULL};std::deque<Op> queue;
 unsigned command=0,argument=0,hd=0;
 bool io_busy=false,dma_busy=false,media_busy=false;unsigned media_wait=0,complete_in=0,dma_count=0;unsigned last_op=0,selected=0,planned=0;bool orderly=false;std::array<unsigned,2> host_c{};
 auto check=[&](){compares++;if(!d.equivalent)throw std::runtime_error("FDC cycle equivalence at cycle "+std::to_string(cycles));};
 auto push=[&](bool w,unsigned a,unsigned v=0){queue.push_back({w,a,v&255});};
 // Orderly phase: specify DMA, recalibrate, then seek and transfer runs of
 // sectors with TC on the last byte, as a BIOS does.
 auto orderly_program=[&](){
  unsigned unit=selected,h=r.below(2),c=r.below(40),sct=1+r.below(9),n=1+r.below(3);
  static const unsigned ops[]={0x46,0x45,0x4c,0x49,0xc6,0x46,0x46,0x45,0x51};
  switch(r.below(12)){
   case 0:push(true,5,3);push(true,5,0xdf);push(true,5,0x02);break;
   case 1:push(true,5,7);push(true,5,unit);push(true,0xff);push(true,5,8);host_c[unit]=0;seeks++;break;
   case 2:case 3:push(true,5,15);push(true,5,unit|h<<2);push(true,5,c);push(true,0xff);push(true,5,8);host_c[unit]=c;seeks++;break;
   case 4:push(true,5,0x4a);push(true,5,unit|h<<2);break;
   default:{unsigned op=ops[r.below(9)];last_op=op&31;planned=n*512;dma_count=0;push(true,5,op);push(true,5,unit|h<<2);push(true,5,host_c[unit]);push(true,5,h);push(true,5,sct);push(true,5,2);push(true,5,9);push(true,5,0x2a);push(true,5,op==0x51?1:0xff);}
  }
  commands++;
 };
 auto program=[&](){
  unsigned unit=r.chance(8)?1-selected:selected,headbit=r.below(2),c=r.chance(6)?r.below(84):host_c[unit],h=r.chance(12)?r.below(3):headbit;
  unsigned s=r.chance(8)?r.below(12):1+r.below(10),eot=r.chance(6)?r.below(16):r.chance(3)?15:s+r.below(3);
  switch(r.chance(25)?0:1+r.below(20)){
   case 0:{static const unsigned v[]={0x1c,0x2d,0x3c,0x14,0x0c,0x08,0x00,0x1d,0x3d};unsigned x=r.chance(8)?r.next()&255:v[r.below(9)];push(true,2,x);selected=x&1;if(!(x&4))host_c={0,0};break;}
   case 1:push(true,5,3);push(true,5,r.chance(4)?r.next():0xf0|r.below(16));push(true,5,r.chance(16)?1:r.chance(16)?r.next():0);break;
   case 2:c=r.chance(3)?r.below(84):r.below(12);push(true,5,15);push(true,5,unit|headbit<<2);push(true,5,c);if(c<40)host_c[unit]=c;seeks++;break;
   case 3:push(true,5,7);push(true,5,unit);host_c[unit]=0;seeks++;break;
   case 4:case 5:push(true,5,8);break;
   case 6:push(true,5,4);push(true,5,unit|headbit<<2);break;
   case 7:push(true,5,0x4a|(r.chance(3)?0:0));push(true,5,unit|headbit<<2);break;
   case 8:last_op=13;push(true,5,0x4d);push(true,5,unit|headbit<<2);push(true,5,r.chance(4)?r.next():2);push(true,5,r.chance(4)?r.below(12):1+r.below(3));push(true,5,0x50);push(true,5,0xe5);break;
   case 9:{static const unsigned a[]={0,1,3,4,5,6,7};push(true,a[r.below(7)],r.next());break;}
   case 10:push(false,r.below(8));break;
   default:{static const unsigned ops[]={0x46,0x45,0x4c,0x49,0xc6,0xc5,0x66,0x42,0x51,0x59,0x5d,0x06,0x26,0xe6};
    unsigned op=ops[r.below(14)];last_op=op&31;push(true,5,op);push(true,5,unit|headbit<<2);push(true,5,c);push(true,5,h);push(true,5,s);
    push(true,5,r.chance(10)?r.below(4):2);push(true,5,eot);push(true,5,0x2a);push(true,5,r.chance(6)?2:r.chance(5)?1:0xff);}
  }
  commands++;
 };
 d.drive_ready=d.media_present=1;d.drive_b_ready=d.media_b_present=1;d.cold_reset=1;
 d.clk=0;d.eval();d.clk=1;d.eval();d.clk=0;d.cold_reset=0;d.eval();
 for(cycles=0;cycles<total;cycles++){
  if(cycles%10000000==0){
   orderly=(cycles/10000000)%2==1;queue.clear();
   if(orderly){selected=0;d.drive_ready=d.media_present=d.drive_b_ready=d.media_b_present=1;d.write_protected=d.write_b_protected=0;push(true,2,selected?0x2d:0x1c);push(true,5,3);push(true,5,0xdf);push(true,5,0x02);}
  }
  // Inputs for this cycle.
  d.cold_reset=!orderly&&r.chance(3000000);d.system_reset=!orderly&&r.chance(1000000);if(d.cold_reset||d.system_reset)resets++;
  if(!orderly){
  if(r.chance(400000))d.drive_ready^=1;if(r.chance(400000))d.media_present^=1;if(r.chance(300000))d.write_protected^=1;
  if(r.chance(400000))d.drive_b_ready^=1;if(r.chance(400000))d.media_b_present^=1;if(r.chance(300000))d.write_b_protected^=1;
  if(r.chance(500000))d.a_8spt^=1;if(r.chance(500000))d.a_10spt^=1;if(r.chance(700000))d.a_single_sided^=1;
  }
  if(!io_busy&&orderly){
   bool rqm=d.msr&0x80,dio=d.msr&0x40;
   if(rqm&&dio){d.io_valid=1;d.io_write=0;d.io_address=5;}
   else if(!queue.empty()&&queue.front().address==0xff){if(d.irq6)queue.pop_front();}
   else if((rqm||(!queue.empty()&&queue.front().address!=5))&&r.chance(4)){if(queue.empty())orderly_program();Op o=queue.front();queue.pop_front();d.io_valid=1;d.io_write=o.write;d.io_address=o.address;d.io_wdata=o.value;}
   if(d.io_valid){io_busy=true;}
  }
  else if(!io_busy){
   bool result=(d.msr&0xc0)==0xc0,pio=(d.msr&0xa0)==0xa0;
   if(result&&r.chance(2)){d.io_valid=1;d.io_write=0;d.io_address=5;}
   else if(pio&&r.chance(2)){d.io_valid=1;d.io_write=!(d.msr&0x40);d.io_address=5;d.io_wdata=r.next();}
   else if(r.chance((d.msr&0x90)==0x10?3000:2)){if(queue.empty())program();Op o=queue.front();queue.pop_front();d.io_valid=1;d.io_write=o.write;d.io_address=o.address;d.io_wdata=o.value;}
   else if(r.chance(200)){d.io_valid=1;d.io_write=0;d.io_address=4;}
   if(d.io_valid){io_busy=true;}
  }
  d.io_rsp_ready=!r.chance(3);d.dma_rsp_ready=!r.chance(3);
  d.dma_complete=0;d.tc=0;
  if(complete_in){if(--complete_in==0){d.dma_complete=1;d.tc=orderly?dma_count==planned:r.chance(3000)||(dma_count%512==0&&r.chance(2));}}
  if(!dma_busy&&!complete_in&&d.drq2&&r.chance(2)){d.dma_valid=1;bool write=last_op==5||last_op==9||last_op==13||last_op==17||last_op==25||last_op==29;d.dma_write=!orderly&&r.chance(40)?!write:write;d.dma_wdata=r.next();dma_busy=true;}
  if(!orderly&&r.chance(2000000))d.tc=1;
  d.media_ready=!media_busy&&!r.chance(5);d.media_rsp_valid=media_busy&&media_wait==0;
  if(d.media_rsp_valid){d.media_rdata=uint8_t(d.media_lba*37+d.media_offset*11+0x5a);d.media_error=!orderly&&r.chance(4000)?1+r.below(7):0;d.media_deleted=(d.media_lba%23)==5;}
  // The command and argument the controller is about to take.
  if(d.io_valid&&d.io_write&&d.io_address==5){
   unsigned v=d.io_wdata,op=command&31;
   if(d.state_probe==0){if((v&31)==17||(v&31)==25||(v&31)==29)d.io_wdata=0x46;}
   else if(d.state_probe==1){
    if(argument==1&&op==15&&v>77)d.io_wdata=v%78;
    if(argument==2&&(op==2||op==5||op==6||op==9||op==12))d.io_wdata=hd;
   }
  }
  // Clock edge, both models compared before and after.
  d.clk=0;d.eval();check();
  if(d.io_valid&&d.io_ready&&d.io_write&&d.io_address==5){
   if(d.state_probe==0){command=d.io_wdata;argument=0;}else if(d.state_probe==1){if(argument==0)hd=(d.io_wdata>>2)&1;argument++;}
  }
  bool io_acc=d.io_valid&&d.io_ready,dma_acc=d.dma_valid&&d.dma_ready,media_acc=d.media_valid&&d.media_ready,media_done=d.media_rsp_valid&&d.media_rsp_ready;
  bool io_rsp=d.io_rsp_valid&&d.io_rsp_ready,dma_rsp=d.dma_rsp_valid&&d.dma_rsp_ready;
  if(io_rsp&&d.io_address==5&&!d.io_write&&!d.io_error){results++;if(first_result)first_status[(d.io_rdata>>5)&7]++;first_result=false;}
  if((d.msr&0xc0)!=0xc0)first_result=true;
  d.clk=1;d.eval();check();c.timeInc(1);d.clk=0;d.eval();check();c.timeInc(1);
  states[d.state_probe&15]++;
  if(io_acc){d.io_valid=0;io_busy=false;if(d.io_address==5&&(d.msr&0x20))pio_bytes++;}
  if(dma_acc){d.dma_valid=0;dma_count++;dma_bytes++;}
  if(dma_busy&&!d.dma_valid&&(dma_rsp||!d.dma_rsp_valid)){dma_busy=false;complete_in=1+r.below(3);}
  if(media_done){media_busy=false;}
  if(media_acc){media_busy=true;media_wait=r.chance(4)?r.below(60):0;media_requests++;}
  else if(media_busy&&media_wait)media_wait--;
 }
 std::cout<<"{\"passed\":true,\"cycles\":"<<total<<",\"compares\":"<<compares<<",\"commands\":"<<commands<<",\"result_bytes\":"<<results
  <<",\"dma_bytes\":"<<dma_bytes<<",\"pio_bytes\":"<<pio_bytes<<",\"media_requests\":"<<media_requests<<",\"seek_commands\":"<<seeks<<",\"resets\":"<<resets<<",\"state_cycles\":[";
 for(unsigned i=0;i<16;i++)std::cout<<(i?",":"")<<states[i];
 std::cout<<"],\"st0_bits765\":[";for(unsigned i=0;i<8;i++)std::cout<<(i?",":"")<<first_status[i];std::cout<<"]}\n";return 0;
}catch(const std::exception&e){std::cerr<<e.what()<<'\n';return 2;}}
