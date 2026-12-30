// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// Cycle equivalence of palim_dma8237 (MODE 0) or palim_dma8237_core with
// PLAIN=1 (MODE 1) and the frozen copy at 81199de. Eight seeds of seeded
// pseudo-random traffic: programming sequences (flip-flop, address and count,
// mode, command, masks, requests, page registers, master clear), register and
// status reads, random I/O addresses, stalled responses, DREQ changes, external
// EOP, aborts, resets, a hold-acknowledge that follows HRQ with random delays
// and glitches, and a bus that accepts and answers transfers with random
// latency and errors. Every output is compared before and after each clock edge.
// Neither mode programs cascade mode with transfer type 11, which the old copy
// takes as a fault (dma-plain and dma cover it).
// In MODE 1 the traffic stays where a plain chip and the old one agree: I/O
// only at 0-15, and while HRQ waits for
// DACK the DREQ lines, the request register and the command register do not
// change (a plain chip drops a request withdrawn before DACK).
#include "Vdma_equivalence_lab.h"
#include "verilated.h"
#include <cstdint>
#include <deque>
#include <iostream>
#include <stdexcept>
#include <string>
struct Rng{uint64_t s;uint32_t next(){s^=s<<13;s^=s>>7;s^=s<<17;return uint32_t(s>>11);}unsigned below(unsigned n){return next()%n;}bool chance(unsigned n){return below(n)==0;}};
struct Op{bool write;unsigned address,value;};
int main(){try{
 VerilatedContext c;Vdma_equivalence_lab d{&c};
 d.eval();const bool plain=d.plain;
 const uint64_t per_seed=2000000;const unsigned seeds=8;
 uint64_t cycles=0,compares=0,accepted=0,writes=0,reads=0,io_errors=0,transfers=0,responses=0,bus_errors=0,tcs=0,
  faults=0,resets=0,aborts=0,eops=0,grants=0,cascade_cycles=0,frozen_cycles=0,page_writes=0,master_clears=0;
 auto check=[&](){compares++;if(!d.equivalent)throw std::runtime_error("DMA cycle equivalence at cycle "+std::to_string(cycles));};
 for(unsigned seed=0;seed<seeds;seed++){
  Rng r{0x9e3779b97f4a7c15ULL*(seed+3)^0xd1b54a32d192ed03ULL};std::deque<Op> queue;
  const unsigned tick_period=seed%3==0?1:seed%3==1?3:12;
  unsigned dreq=0,abort_hold=0,grant_delay=0,rsp_delay=0;bool outstanding=false;
  auto push=[&](bool w,unsigned a,unsigned v=0){
   if(w&&(a&1023)==11&&(v&0xcc)==0xcc)v&=~4u; // no cascade mode with type 11
   queue.push_back({w,a&1023,v&255});};
  auto mode_byte=[&](unsigned ch){unsigned m=((r.chance(8)?3:r.below(3))<<6)|(r.below(2)<<5)|(r.below(2)<<4)|(r.below(r.chance(8)?4:3)<<2)|ch;
   if((m&0xc0)==0xc0&&(m&0x0c)==0x0c)m&=~4u;return m;};
  auto program=[&](){
   unsigned ch=r.below(4);
   switch(r.below(24)){
    case 0:case 1:case 2:case 3:{ // full channel set-up, as a BIOS does it
     if(!r.chance(4))push(true,10,4|ch);
     push(true,12);push(true,ch*2,r.below(256));push(true,ch*2,r.below(256));
     push(true,ch*2+1,r.chance(3)?r.below(4):r.below(256));push(true,ch*2+1,r.chance(2)?0:r.below(256));
     push(true,11,mode_byte(ch));
     if(!plain&&r.chance(2))push(true,ch==2?0x81:ch==3?0x82:0x83,r.below(256));
     if(!r.chance(5))push(true,10,ch);break;}
    case 4:case 5:push(true,8,r.chance(2)?0:r.chance(2)?(r.below(256)&0xd4):r.below(256));break; // command
    case 6:push(true,9,(r.below(2)<<2)|ch);break; // request
    case 7:case 8:push(true,10,(r.below(2)<<2)|ch);break; // single mask
    case 9:push(true,11,mode_byte(ch));break;
    case 10:push(true,12);break;
    case 11:push(true,13);break;
    case 12:push(true,14);break;
    case 13:push(true,15,r.below(256));break;
    case 14:case 15:case 16:push(false,r.below(8));if(r.chance(2))push(false,r.below(8));break;
    case 17:case 18:push(false,8);break;
    case 19:push(false,8+r.below(8));break;
    case 20:if(!plain)push(r.chance(2),0x80+r.below(5),r.below(256));else push(true,10,ch);break;
    default:if(plain)push(r.chance(2),r.below(16),r.below(256));else push(r.chance(2),r.below(1024),r.below(256));
   }
  };
  d.reset=1;d.__SYM__abort=0;d.tick4=0;d.io_valid=0;d.io_write=0;d.io_address=0;d.io_wdata=0;d.io_rsp_ready=0;
  d.dreq=0;d.eop_n=1;d.grant=0;d.transfer_ready=0;d.transfer_rsp_valid=0;d.transfer_error=0;d.clk=0;d.eval();
  d.clk=1;d.eval();d.clk=0;d.reset=0;d.eval();
  for(uint64_t n=0;n<per_seed;n++,cycles++){
   // Inputs for this cycle, applied while clk is low.
   unsigned idle_dack=(d.command_probe&128)?0:15;
   bool frozen=plain&&d.hrq&&d.dack_n==idle_dack;if(frozen)frozen_cycles++;
   if(!frozen){if(r.chance(40))dreq^=1U<<r.below(4);if(r.chance(3000))dreq=r.below(16);}
   d.dreq=dreq;
   d.tick4=(n%tick_period)==tick_period-1||r.chance(50);
   d.reset=r.chance(20000);if(d.reset){resets++;outstanding=false;}
   if(abort_hold)abort_hold--;else if(r.chance(4000)){abort_hold=r.below(20);aborts++;}
   d.__SYM__abort=abort_hold!=0;
   d.eop_n=!r.chance(2500);if(!d.eop_n)eops++;
   if(grant_delay)grant_delay--;
   else if(d.hrq!=d.grant){d.grant=d.hrq;grant_delay=r.below(8);if(d.grant)grants++;}
   if(r.chance(20000))d.grant=!d.grant;
   d.transfer_ready=!r.chance(3);
   if(outstanding){if(rsp_delay)rsp_delay--;else{d.transfer_rsp_valid=1;d.transfer_error=r.chance(300);}}
   else{d.transfer_rsp_valid=r.chance(50);d.transfer_error=r.chance(2);}
   d.io_rsp_ready=!r.chance(4);
   if(!d.io_valid&&queue.empty()&&r.chance(6))program();
   d.clk=0;d.eval();
   if(!d.io_valid&&!queue.empty()&&!r.chance(3)){
    Op o=queue.front();
    // MODE 1: a command or request write is presented only when it is taken
    // at once with no service pending, so it cannot land in the HRQ wait.
    bool blocked=plain&&o.write&&(o.address==8||o.address==9)&&(d.hrq||!d.io_ready);
    if(!blocked){queue.pop_front();d.io_valid=1;d.io_write=o.write;d.io_address=o.address;d.io_wdata=o.value;}
   }
   d.clk=0;d.eval();check();
   bool io_accept=d.io_valid&&d.io_ready,t_accept=d.transfer_valid&&d.transfer_ready,
    t_reply=d.transfer_rsp_valid&&d.transfer_rsp_ready;
   if(io_accept){accepted++;if(d.io_write){writes++;if(d.io_address>=0x80)page_writes++;if(d.io_address==13)master_clears++;}else reads++;}
   if(d.dack_n!=((d.command_probe&128)?0:15)&&!d.transfer_valid)cascade_cycles++;
   d.clk=1;d.eval();check();
   if(io_accept&&d.io_error)io_errors++;
   if(d.tc_pulse)tcs++;
   if(t_reply&&outstanding){responses++;if(d.transfer_error)bus_errors++;outstanding=false;d.transfer_rsp_valid=0;d.transfer_error=0;}
   if(t_accept&&!d.reset){transfers++;outstanding=true;rsp_delay=r.chance(4)?r.below(60):r.below(4);}
   if(d.fault)faults++;
   if(io_accept)d.io_valid=0;
   d.clk=0;
  }
 }
 std::cout<<"{\"passed\":true,\"mode\":"<<(plain?1:0)<<",\"seeds\":"<<seeds<<",\"cycles\":"<<cycles<<",\"compares\":"<<compares
  <<",\"io_accepted\":"<<accepted<<",\"io_writes\":"<<writes<<",\"io_reads\":"<<reads<<",\"io_errors\":"<<io_errors
  <<",\"page_register_writes\":"<<page_writes<<",\"master_clears\":"<<master_clears<<",\"transfers\":"<<transfers
  <<",\"responses\":"<<responses<<",\"bus_errors\":"<<bus_errors<<",\"terminal_counts\":"<<tcs<<",\"fault_cycles\":"<<faults
  <<",\"resets\":"<<resets<<",\"aborts\":"<<aborts<<",\"external_eop_cycles\":"<<eops<<",\"grants\":"<<grants
  <<",\"dack_without_transfer_cycles\":"<<cascade_cycles<<",\"frozen_cycles\":"<<frozen_cycles<<"}\n";return 0;
 }catch(const std::exception&e){std::cerr<<e.what()<<'\n';return 2;}}
