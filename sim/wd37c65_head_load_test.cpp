// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// The head load and unload times of palim_wd37c65 with HEAD_LOAD = 1, against
// the WD37C65/A/B data sheet (A/B p.20-21, p.25). READ ID needs no sector
// backend, and at 4 MHz one clock is one MCLK at 500 kbit/s: 1 ms is 4000
// clocks. The 1 ms timer runs freely, so a wait can be up to 1 ms short.
#include "Vpalim_wd37c65.h"
#include "verilated.h"
#include <cstdint>
#include <iostream>
#include <stdexcept>
#include <string>
#include <vector>
static unsigned checks=0,cases=0;
static void need(bool b,const std::string&s){checks++;if(!b)throw std::runtime_error(s);}
constexpr uint64_t MS=4000;
struct Lab{
 VerilatedContext c;Vpalim_wd37c65 d{&c};uint64_t now=0;
 void cycle(){d.clk=0;d.eval();d.clk=1;d.eval();now++;d.clk=0;d.eval();}
 void ms(unsigned n){for(uint64_t i=0;i<n*MS;i++)cycle();}
 unsigned io(bool w,unsigned a,unsigned v=0){
  d.io_valid=1;d.io_write=w;d.io_address=a;d.io_wdata=v;d.io_rsp_ready=1;d.eval();need(d.io_ready,"I/O ready");cycle();d.io_valid=0;
  need(d.io_rsp_valid,"I/O response");unsigned r=d.io_rdata;cycle();return r;}
 void cmd(std::initializer_list<unsigned> b){for(unsigned v:b){need((d.msr&0xc0)==0x80,"RQM for a command byte");io(true,5,v);}cycle();}
 std::vector<unsigned> result(unsigned n){std::vector<unsigned> r;while(n--){need((d.msr&0xc0)==0xc0,"RQM for a result byte");r.push_back(io(false,5)&255);}return r;}
 uint64_t irq(){uint64_t s=now;while(!d.irq){cycle();need(now-s<4000*MS,"no interrupt");}return now-s;}
 void reset_poll(){irq();for(int i=0;i<4;i++){cmd({8});result(2);}}
 // Time of a READ ID, from its last byte to the interrupt.
 uint64_t id(){cmd({0x4a,0});uint64_t t=irq();auto r=result(7);need((r[0]&0xc0)==0,"READ ID ends normally");return t;}
 void waits(unsigned n,const std::string&what,unsigned unit=1){uint64_t t=id();
  need(t>=(n-1)*unit*MS&&t<=n*unit*MS+100,what+": "+std::to_string(double(t)/MS)+" ms");cases++;}
 void at_once(const std::string&what){uint64_t t=id();need(t<100,what+": "+std::to_string(double(t)/MS)+" ms");cases++;}
};
int main(){try{
 Lab l;auto&d=l.d;
 d.cold_reset=1;d.reset=1;d.two_speed_spindle=0;d.dchg_enable=1;d.drive_installed=1;d.drive_type=3;d.media_type=6;d.media_present=1;
 d.io_valid=0;d.dma_valid=0;d.dma_rsp_ready=1;d.tc=0;d.dma_complete=0;d.media_ready=0;d.media_rsp_valid=0;
 for(int i=0;i<4;i++)l.cycle();d.cold_reset=0;d.reset=0;l.cycle();
 l.io(true,2,0x08);l.io(true,2,0x1c);l.io(true,7,0);l.reset_poll();
 l.cmd({3,0xf2,5<<1});                      // HUT 32 ms, HLT 10 ms, DMA
 l.cmd({7,0});uint64_t t=l.irq();need(t<MS,"RECALIBRATE at track 0 does not load the head");l.cmd({8});l.result(2);
 l.cmd({4,0});l.result(1);cases++;
 l.waits(10,"first command: head load of 10 ms");
 l.at_once("head still loaded");
 l.ms(30);l.at_once("30 ms later, before HUT");
 l.ms(33);l.waits(10,"33 ms later, after HUT");
 l.cmd({3,0xf1,0x7f<<1});l.ms(33);l.waits(254,"HUT 16 ms, longest HLT");
 // During the wait the chip is in the execution phase: EXM in non-DMA mode (A/B p.8 Table 2).
 l.cmd({3,0xf1,(5<<1)|1});l.ms(17);l.cmd({0x4a,0});need((d.msr&0xf0)==0x30,"head load is part of the execution phase");
 l.irq();l.result(7);l.cmd({3,0xf1,5<<1});cases++;
 // 250 kbit/s doubles the times (A/B p.25), here on a 720K disk.
 d.media_type=4;l.io(true,7,2);l.ms(40);l.waits(10,"HLT at 250 kbit/s",2);
 l.ms(28);l.at_once("HUT at 250 kbit/s lasts 32 ms");
 // A reset unloads the head (a reading) and keeps HLT and HUT (A/B p.12).
 l.io(true,2,0x18);l.io(true,2,0x1c);l.reset_poll();l.waits(10,"after a reset",2);
 l.cmd({3,0xf1,0});l.ms(40);l.at_once("HLT 0: no wait");
 std::cout<<"{\"passed\":true,\"cases\":"<<cases<<",\"checks\":"<<checks<<",\"cycles\":"<<l.now<<",\"physical_hardware_validated\":false}\n";return 0;
}catch(const std::exception&e){std::cerr<<e.what()<<'\n';return 2;}}
