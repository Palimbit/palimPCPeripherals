// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
#include "Vcpu_mouse_lab.h"
#include "verilated.h"
#include <iostream>
#include <stdexcept>
#include <string>
unsigned checks=0,cases=0;
void need(bool b,const std::string&s){checks++;if(!b)throw std::runtime_error(s);}
struct Lab{
 VerilatedContext c;Vcpu_mouse_lab d{&c};
 void cycle(){d.clk=0;d.eval();c.timeInc(1);d.clk=1;d.eval();c.timeInc(1);d.clk=0;d.eval();}
 Lab(){d.bus_reset=1;cycle();d.bus_reset=0;}
 unsigned io(bool w,unsigned a,unsigned stall=0){
  d.valid=1;d.write=w;d.address=a;d.rsp_ready=0;d.eval();need(d.ready,"mouse request ready");cycle();d.valid=0;
  unsigned v=d.rdata|(unsigned(d.error)<<8),ops=d.operations;
  for(unsigned i=0;i<stall;i++){cycle();need(d.rsp_valid&&!d.ready&&(d.rdata|(unsigned(d.error)<<8))==v&&d.operations==ops,"one effect and held snapshot");}
  need(d.rsp_valid,"mouse reply valid");d.rsp_ready=1;cycle();d.rsp_ready=0;return v;
 }
 void step(bool x,bool y,bool xp,bool yp){d.x_step=x;d.y_step=y;d.x_positive=xp;d.y_positive=yp;cycle();d.x_step=d.y_step=0;}
};
int main(){try{
 Lab l;need(l.io(false,0)==0&&l.io(false,2)==0,"explicit zero reset policy");
 for(unsigned axis=0;axis<2;axis++)for(unsigned positive=0;positive<2;positive++){
  need(l.io(true,0)==0&&l.io(true,2)==0,"clear both axes");unsigned v=0;
  for(unsigned i=0;i<512;i++){
   l.step(!axis,axis,positive,positive);v=(v+(positive?1:255))&255;
   need(l.io(false,axis*2,3)==v,"signed modulo256 direction and wrap");
   need(l.io(false,axis*2)==v,"read preserves count");need(l.io(false,(1-axis)*2)==0,"other axis isolation");cases++;
  }
 }
 // All attainable counter states clear independently, irrespective of old sign.
 for(unsigned v=0;v<256;v++){
  l.io(true,0);l.io(true,2);for(unsigned i=0;i<v;i++)l.step(1,1,1,0);
  need(l.io(false,0)==v&&l.io(false,2)==((256-v)&255),"simultaneous axes and Y polarity");
  need(l.io(true,0,7)==0&&l.io(false,0)==0&&l.io(false,2)==((256-v)&255),"X clear never clears Y");
  need(l.io(true,2,7)==0&&l.io(false,2)==0,"Y clear");cases++;
 }
 l.step(1,1,1,1);l.d.valid=1;l.d.write=0;l.d.address=0;l.d.x_step=1;l.cycle();l.d.valid=0;l.d.x_step=0;
 need(l.d.rdata==1&&l.d.x_count==2,"read snapshot before simultaneous motion");
 unsigned ops=l.d.operations;
 for(unsigned i=0;i<300;i++){l.step(1,1,1,0);need(l.d.rsp_valid&&l.d.rdata==1&&!l.d.ready&&l.d.operations==ops,"motion continues with held reply");}
 need(l.d.x_count==46&&l.d.y_count==213,"backpressure cannot stop motion");
 l.d.system_reset=1;l.cycle();need(l.d.rsp_valid&&l.d.rdata==1&&l.d.x_count==0&&l.d.y_count==0&&!l.d.ready,"warm reset drains old snapshot and clears counters");l.d.system_reset=0;l.d.rsp_ready=1;l.cycle();l.d.rsp_ready=0;
 l.step(1,1,1,0);l.d.valid=1;l.d.write=1;l.d.address=0;l.d.x_step=l.d.y_step=1;l.d.x_positive=l.d.y_positive=1;l.cycle();l.d.valid=0;l.d.x_step=l.d.y_step=0;
 need(l.d.x_count==0&&l.d.y_count==0,"same-edge clear priority on addressed axis only");l.d.rsp_ready=1;l.cycle();l.d.rsp_ready=0;
 l.step(1,1,1,0);need(l.io(false,1)==511&&l.io(true,3)==511&&l.d.x_count==1&&l.d.y_count==255,"reserved odd ports fault without mutation");
 // A producer may hold VALID while waiting: only the accepted clear executes.
 l.d.valid=1;l.d.write=1;l.d.address=0;l.cycle();ops=l.d.operations;
 for(unsigned i=0;i<9;i++){l.step(1,0,1,0);need(l.d.rsp_valid&&!l.d.ready&&l.d.x_count==i+1&&l.d.operations==ops,"held request cannot repeat a clear or stop motion");}
 l.d.valid=0;l.d.rsp_ready=1;l.cycle();l.d.rsp_ready=0;
 l.d.bus_reset=1;l.d.valid=1;l.d.write=1;l.d.address=0;l.cycle();need(!l.d.rsp_valid&&l.d.operations==0&&!l.d.ready&&l.d.x_count==0&&l.d.y_count==0,"cold reset aborts bus and rejects request");
 std::cout<<"{\"passed\":true,\"cases\":"<<cases<<",\"property_checks\":"<<checks<<",\"direction_wrap_cases\":2048,\"clear_states\":256}\n";return 0;
 }catch(const std::exception&e){std::cerr<<e.what()<<'\n';return 2;}}
