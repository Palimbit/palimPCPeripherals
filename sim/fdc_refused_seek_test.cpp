// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// SEEK and RECALIBRATE to a unit that is not fitted: the refused command has
// its own status and leaves the pending status, the step count and the
// cylinder of the fitted drives alone.
#include "Vfdc_lab.h"
#include "verilated.h"
#include <array>
#include <cstdint>
#include <iostream>
#include <stdexcept>
#include <string>
#include <vector>
unsigned checks=0;std::string phase="init";
void need(bool b,const std::string&s){checks++;if(!b)throw std::runtime_error(phase+": "+s);}
struct Lab{
 VerilatedContext c;Vfdc_lab d{&c};std::array<std::vector<uint8_t>,2> image;
 bool pending=false;unsigned wait=0,reply=0,requests=0,writes=0;
 void cycle(){
  d.clk=0;d.media_ready=!pending;d.media_rsp_valid=pending&&wait==0;d.media_rdata=reply;d.media_error=0;d.media_deleted=0;d.eval();
  bool a=d.media_valid&&d.media_ready,r=d.media_rsp_valid&&d.media_rsp_ready,w=d.media_write;unsigned u=d.media_unit,l=d.media_lba,o=d.media_offset,v=d.media_wdata;
  d.clk=1;d.eval();c.timeInc(1);d.clk=0;d.eval();c.timeInc(1);
  if(r)pending=false;if(pending&&wait)wait--;
  if(a){need(false,"no data command in this test");pending=true;wait=2;requests++;reply=image[u][l*512+o];if(w){writes++;image[u][l*512+o]=v;}}
 }
 Lab(){for(unsigned u=0;u<2;u++){image[u].resize(1440*512);for(unsigned i=0;i<image[u].size();i++)image[u][i]=uint8_t(i*37+(i>>9)*13+u*91+0x5a);}
  d.fast=1;d.no_drive=0;d.b_40_cylinders=0;d.drive_ready=d.media_present=d.drive_b_ready=d.media_b_present=1;d.cold_reset=1;cycle();d.cold_reset=0;
  io(true,2,0x3c);for(unsigned i=0;i<60000;i++)cycle();for(unsigned i=0;i<4;i++){cmd({8});result(2);}cmd({3,0xdf,2});}
 unsigned io(bool w,unsigned a,unsigned v=0){
  d.io_valid=1;d.io_write=w;d.io_address=a;d.io_wdata=v;d.io_rsp_ready=0;d.eval();need(d.io_ready,"I/O ready");cycle();d.io_valid=0;unsigned r=d.io_rdata;d.io_rsp_ready=1;cycle();d.io_rsp_ready=0;return r;}
 void cmd(std::initializer_list<unsigned> b){for(unsigned v:b){unsigned n=0;while((d.msr&0xc0)!=0x80&&n++<100000)cycle();need(n<100000,"RQM for a command byte");io(true,5,v);}cycle();}
 std::vector<unsigned> result(unsigned count=7){std::vector<unsigned> r;for(unsigned i=0;i<count;i++){unsigned n=0;while((d.msr&0xc0)!=0xc0&&n++<4000000)cycle();need(n<4000000,"result byte");r.push_back(io(false,5));}return r;}
 void irq(){unsigned n=0;while(!d.irq6&&n++<20000000)cycle();need(d.irq6,"interrupt");}
 std::vector<unsigned> sense(){cmd({8});return result(2);}
 void select(unsigned u){io(true,2,0x3c|u);}
};
int main(){try{
 Lab l;const unsigned fitted=l.d.fitted_units;
 auto expect=[&](unsigned st0,const std::string&s){auto r=l.sense();need(r[0]==st0,s+": ST0 "+std::to_string(r[0]));return r[1];};
 for(unsigned drive=0;drive<fitted;drive++){
  phase="drive "+std::to_string(drive);l.select(drive);
  // Every unfitted unit after a seek of the drive has ended.
  for(unsigned other=fitted;other<4;other++)for(unsigned hd=0;hd<2;hd++)for(unsigned op:{15U,7U}){
   l.cmd({15,drive,5});l.irq();for(unsigned i=0;i<2000;i++)l.cycle();
   if(op==15)l.cmd({15,hd<<2|other,30});else l.cmd({7,hd<<2|other});
   need((l.d.msr&15)==(1u<<drive|1u<<other),"both units show a pending seek");
   need(expect(0x20|drive,"status of the drive kept")==5,"cylinder of the drive");need(l.d.irq6,"the refused seek still interrupts");
   expect(0x68|hd<<2|other,"refused seek: SE and NR of its unit");need(l.d.msr==0x80&&!l.d.irq6,"nothing pending");
   l.cmd({7,drive});l.irq();l.sense();
  }
  // Every unfitted unit while the drive steps, with the target of the other
  // command out of the way of the seek.
  l.d.fast=0;l.cmd({15,drive,9});
  for(unsigned other=fitted;other<4;other++)l.cmd({15,other,30});
  for(unsigned other=fitted;other<4;other++)expect(0x68|other,"refused while stepping");
  l.irq();need(expect(0x20|drive,"seek ends")==9,"the drive reaches its own cylinder");
  l.cmd({4,drive});need(!(l.result(1)[0]&0x10),"not at track 0");l.cmd({7,drive});l.irq();l.sense();l.d.fast=1;
 }
 phase="reset";l.select(0);l.cmd({15,3,1});l.io(true,2,0);l.io(true,2,0x3c);need((l.d.msr&15)==0,"reset clears the refused seeks");
 for(unsigned i=0;i<60000;i++)l.cycle();for(unsigned i=0;i<4;i++)expect(0xc0|i,"reset status");
 std::cout<<"{\"passed\":true,\"property_checks\":"<<checks<<"}\n";return 0;
}catch(const std::exception&e){std::cerr<<e.what()<<'\n';return 2;}}
