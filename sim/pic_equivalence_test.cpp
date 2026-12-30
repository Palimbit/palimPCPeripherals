// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// Cycle equivalence of palim_pic8259 (MODE 0) or palim_pic8259_core with
// CASCADE=1 in single mode (MODE 1) and the frozen copy at 8152bfa. Eight
// seeds of seeded pseudo-random bus traffic: orderly initialisations (any ICW1,
// ICW2, ICW4, and in MODE 0 also SNGL=0 with an ICW3 byte), OCW1/2/3 commands,
// status and poll reads, INTA pulses with and without their release, stalled
// responses, IRQ edges and levels, warm and bus resets, and plain random bytes.
// In MODE 1 sp and cas_in change at random and ICW1 always has SNGL=1. Every
// output is compared before and after each clock edge.
// The winner of a poll is now frozen at its OCW3 write; the frozen copy takes it
// at the read. Bit 2 of an OCW3 is therefore cleared, so no poll is sent;
// pic_test.cpp covers the poll. In special mask mode a level in service that is
// not masked no longer blocks, as it does in the frozen copy, so bit 6 (ESMM)
// is cleared too; pic_special_mask_test.cpp covers the mode.
#include "Vpic_equivalence_lab.h"
#include "verilated.h"
#include <cstdint>
#include <deque>
#include <iostream>
#include <stdexcept>
#include <string>
struct Rng{uint64_t s;uint32_t next(){s^=s<<13;s^=s>>7;s^=s<<17;return uint32_t(s>>11);}unsigned below(unsigned n){return next()%n;}bool chance(unsigned n){return below(n)==0;}};
struct Op{bool write,address,inta;unsigned value;};
int main(){try{
 VerilatedContext c;Vpic_equivalence_lab d{&c};
 d.eval();const bool cascade_single=d.cascade_single;
 const uint64_t per_seed=2500000;const unsigned seeds=8;
 uint64_t cycles=0,compares=0,accepted=0,writes=0,icw1=0,inits=0,vectors=0,spurious=0,errors=0,eois=0,polls=0,resets=0,inta_ends=0,stalls=0,drive_checks=0,initialized_cycles=0;
 auto check=[&](){compares++;if(!d.equivalent)throw std::runtime_error("PIC cycle equivalence at cycle "+std::to_string(cycles));
  if(cascade_single){if(d.cas_drive)throw std::runtime_error("PIC cycle equivalence: cas_drive in single mode");
   if(d.rsp_valid&&d.rsp_drive&&(!d.rsp_inta||d.error))throw std::runtime_error("PIC cycle equivalence: rsp_drive on a non-vector response");}};
 for(unsigned seed=0;seed<seeds;seed++){
  Rng r{0x9e3779b97f4a7c15ULL*(seed+1)^0x2545f4914f6cdd1dULL};std::deque<Op> queue;
  unsigned irq=0,valid_hold=0;bool was_init=false;
  auto push=[&](bool w,bool a,unsigned v,bool ack=false){queue.push_back({w,a,ack,v&255});};
  auto program=[&](){
   switch(r.below(32)){
    case 0:case 1:case 2:case 30:case 31:{ // initialisation
     static const unsigned i1[]={0x13,0x1b,0x13,0x17,0x11,0x19,0x12,0x10,0x1f,0xf3};
     unsigned v=r.chance(6)?(0x10|r.below(256)):i1[r.below(10)];if(cascade_single)v|=2;
     push(true,false,v);push(true,true,r.below(256));
     if(!(v&2))push(true,true,r.chance(2)?0x04:r.below(256));
     static const unsigned i4[]={0x01,0x03,0x09,0x0b,0x0d,0x11,0x13,0x05,0x00};
     if(!r.chance(10))push(true,true,r.chance(5)?r.below(256):i4[r.below(9)]);
     if(r.chance(2))push(true,true,r.below(256));break;}
    case 3:case 4:case 5:push(true,true,r.chance(3)?0:r.below(256));break; // OCW1
    case 6:case 7:case 8:case 9:case 10:{static const unsigned o2[]={0x20,0x60,0xa0,0xe0,0xc0,0x80,0x00,0x40};unsigned v=o2[r.below(8)];if(v&0x40)v|=r.below(8);push(true,false,v);break;}
    case 11:case 12:case 13:{static const unsigned o3[]={0x0a,0x0b,0x0c,0x68,0x48,0x0e,0x6b,0x4c};push(true,false,r.chance(4)?(0x08|(r.below(256)&0xe7)):o3[r.below(8)]);break;}
    case 14:case 15:case 16:case 17:push(false,r.chance(3),0);break;
    case 18:case 19:case 20:case 21:case 22:case 23:case 24:case 25:case 26:case 27:push(false,false,0,true);if(r.below(4))push(false,false,0,true);break;
    default:{unsigned k=r.below(3);push(k!=2,r.chance(2),r.below(256),k==2);
     if(cascade_single&&queue.back().write&&!queue.back().address&&(queue.back().value&0x10))queue.back().value|=2;}
   }
  };
  d.bus_reset=1;d.system_reset=0;d.valid=0;d.rsp_ready=0;d.inta_end=0;d.irq=0;d.sp=1;d.cas_in=0;d.clk=0;d.eval();
  d.clk=1;d.eval();d.clk=0;d.bus_reset=0;d.eval();
  for(uint64_t n=0;n<per_seed;n++,cycles++){
   // Inputs for this cycle, applied while clk is low.
   if(r.chance(9)){unsigned b=r.below(8);irq^=1U<<b;}
   if(r.chance(400))irq=r.below(256);
   d.irq=irq;
   if(cascade_single){if(r.chance(5))d.sp=r.below(2);if(r.chance(3))d.cas_in=r.below(8);}
   d.system_reset=r.chance(20000);d.bus_reset=r.chance(60000);if(d.system_reset||d.bus_reset)resets++;
   d.inta_end=r.chance(5);if(d.inta_end)inta_ends++;
   d.rsp_ready=!r.chance(4);if(!d.rsp_ready)stalls++;
   if(!d.valid&&queue.empty()&&r.chance(3))program();
   if(!d.valid&&!queue.empty()&&!r.chance(4)){Op o=queue.front();queue.pop_front();d.valid=1;d.write=o.write;d.address=o.address;d.inta=o.inta;d.wdata=o.value;valid_hold=r.chance(8)?r.below(6):0;}
   if(d.valid&&d.write&&!d.inta&&!d.address&&(d.wdata&0x18)==8)d.wdata&=~0x44u;
   d.clk=0;d.eval();check();
   bool accept=d.valid&&d.ready;
   if(accept){accepted++;if(d.write&&!d.inta){writes++;if(!d.address&&(d.wdata&0x10))icw1++;else if(!d.address&&!(d.wdata&0x18)&&(d.wdata&0x20))eois++;}if(!d.write&&!d.inta&&!d.address)polls++;}
   d.clk=1;d.eval();check();
   if(d.rsp_valid&&accept){if(d.error)errors++;else if(d.rsp_inta&&d.rdata!=0xff)vectors++;}
   if(d.initialized)initialized_cycles++;if(d.initialized&&!was_init)inits++;was_init=d.initialized;
   if(d.rsp_valid&&accept&&d.rsp_inta&&!d.error&&d.rdata!=0xff&&(d.rdata&7)==7&&d.isr==0)spurious++;
   if(cascade_single&&d.rsp_valid&&accept&&d.rsp_inta)drive_checks++;
   if(accept){if(valid_hold)valid_hold--;else d.valid=0;}
   d.clk=0;
  }
 }
 std::cout<<"{\"passed\":true,\"mode\":"<<(cascade_single?1:0)<<",\"seeds\":"<<seeds<<",\"cycles\":"<<cycles<<",\"compares\":"<<compares
  <<",\"accepted\":"<<accepted<<",\"writes\":"<<writes<<",\"icw1\":"<<icw1<<",\"initializations\":"<<inits<<",\"initialized_cycles\":"<<initialized_cycles<<",\"vectors\":"<<vectors
  <<",\"spurious_ir7_vectors\":"<<spurious<<",\"error_responses\":"<<errors<<",\"nonspecific_or_specific_eoi\":"<<eois<<",\"status_or_poll_reads\":"<<polls
  <<",\"resets\":"<<resets<<",\"inta_end_cycles\":"<<inta_ends<<",\"stalled_cycles\":"<<stalls<<",\"rsp_drive_checks\":"<<drive_checks<<"}\n";return 0;
 }catch(const std::exception&e){std::cerr<<e.what()<<'\n';return 2;}}
