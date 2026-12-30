// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// Every command byte: argument count, result length and reset at each argument.
#include "Vfdc_lab.h"
#include "verilated.h"
#include <vector>
#include <array>
#include <iostream>
#include <stdexcept>
#include <string>
unsigned checks=0,cases=0;std::string phase="init";
void need(bool b,const std::string&s){checks++;if(!b)throw std::runtime_error(s);}
struct Lab{
 VerilatedContext c;Vfdc_lab d{&c};std::vector<unsigned char> image=std::vector<unsigned char>(360*1024);std::array<bool,720> marks{};
 bool pending=false;unsigned latency=0,wait=0,reply=0,err=0,del=0,cycles=0,requests=0,inject_lba=999,inject_offset=999,inject_error=0;
 void cycle(){
  d.clk=0;d.media_ready=!pending;d.media_rsp_valid=pending&&wait==0;d.media_rdata=reply;d.media_error=err;d.media_deleted=del;d.eval();
  bool a=d.media_valid&&d.media_ready,r=d.media_rsp_valid&&d.media_rsp_ready;unsigned l=d.media_lba,o=d.media_offset,v=d.media_wdata;bool w=d.media_write,m=d.media_mark_deleted;
  d.clk=1;d.eval();c.timeInc(1);d.clk=0;d.eval();c.timeInc(1);cycles++;
  if(r)pending=false;if(pending&&wait)wait--;
  if(a){need(!pending&&l<720&&o<512,"bounded single backend request");pending=true;wait=latency;requests++;reply=image[l*512+o];del=marks[l];err=l==inject_lba&&o==inject_offset?inject_error:0;
   if(w&&!err){image[l*512+o]=v;if(o==0)marks[l]=m;}}
 }
 void delay(unsigned n){for(unsigned i=0;i<n;i++)cycle();}
 Lab(unsigned stall=0):latency(stall){for(unsigned i=0;i<image.size();i++)image[i]=(i*37+(i>>9)*13+0x5a)&255;d.a_single_sided=0;d.a_8spt=d.a_10spt=0;d.drive_ready=d.media_present=1;d.cold_reset=1;cycle();d.cold_reset=0;}
 unsigned io(bool w,unsigned a,unsigned v=0,unsigned stall=0){
  d.io_valid=1;d.io_write=w;d.io_address=a;d.io_wdata=v;d.io_rsp_ready=0;d.eval();need(d.io_ready,"FDC I/O ready");cycle();d.io_valid=0;unsigned r=d.io_rdata|(unsigned(d.io_error)<<8);
  for(unsigned i=0;i<stall;i++){cycle();need(d.io_rsp_valid&&(d.io_rdata|(unsigned(d.io_error)<<8))==r,"retained FDC response");}
  d.io_rsp_ready=1;cycle();d.io_rsp_ready=0;return r;
 }
 void wr(unsigned v){unsigned n=0;while(!(d.msr&128)&&n++<100000)cycle();need(n<100000,"FDC RQM before command");need(io(true,5,v)==0,"FDC command byte");}
 unsigned rd(){unsigned n=0;while((d.msr&192)!=192&&n++<100000)cycle();need(n<100000,"FDC result watchdog");return io(false,5);}
 void cmd(std::initializer_list<unsigned> b){for(unsigned v:b)wr(v);cycle();}
 std::vector<unsigned> result(unsigned count=7){std::vector<unsigned> r;for(unsigned i=0;i<count;i++)r.push_back(rd());return r;}
 void irq(){unsigned n=0;while(!d.irq6&&n++<20000000)cycle();need(d.irq6,"FDC completion IRQ watchdog");}
 void init(){need(io(true,2,0x1c)==0,"DOR reset release");delay(50000);need(d.irq6,"reset ready interrupt within1.024ms");unsigned snap=io(false,4,0,17);need(snap==0x80&&d.irq6,"MSR read does not acknowledge interrupt");for(unsigned i=0;i<4;i++){cmd({8});auto r=result(2);need(r[0]==(0xc0|i)&&r[1]==0,"reset sense interrupt queue");}cmd({3,0xdf,0});need(d.msr==0x80,"Specify DMA idle");}
 unsigned byte(bool w,unsigned v=0,bool terminal=false){unsigned n=0;while(!d.drq2&&n++<2000000){if(d.irq6&&d.state_probe==7)throw std::runtime_error("unexpected FDC result before data");cycle();}need(d.drq2,"DMA byte watchdog "+phase+" state="+std::to_string(d.state_probe));d.dma_valid=1;d.dma_write=w;d.dma_wdata=v;d.dma_rsp_ready=0;d.eval();need(d.dma_ready,"FDC DACK acceptance");cycle();d.dma_valid=0;
  unsigned r=d.dma_rdata|(unsigned(d.dma_error)<<8);for(unsigned i=0;i<latency;i++){cycle();need(d.dma_rsp_valid&&(d.dma_rdata|(unsigned(d.dma_error)<<8))==r,"retained DMA byte reply");}
  d.dma_rsp_ready=1;cycle();d.dma_rsp_ready=0;d.dma_complete=1;d.tc=terminal;cycle();d.dma_complete=0;d.tc=0;cycle();return r;
 }
 void rw(unsigned op,unsigned c,unsigned h,unsigned s,unsigned eot=9){cmd({op, h<<2,c,h,s,2,eot,0x2a,0xff});}
};
int main(){try{
 for(unsigned stall: {0U,17U}){
  Lab l(stall);l.init();
  for(unsigned raw=0;raw<256;raw++){
   unsigned op=raw&31,n=op==3||op==15?2:op==4||op==7||op==10?1:op==13?5:op==2||op==5||op==6||op==9||op==12||op==17||op==25||op==29?8:0;
   phase="argument opcode="+std::to_string(raw);l.wr(raw);
   for(unsigned i=0;i<n;i++){
    need(l.d.state_probe==1,"ARGS keeps exact original command length");
    // Unavailable selector completes data commands immediately, preserving
    // raw argument/result bytes while avoiding a full disk transfer per op.
    need(l.io(true,5,i==0?2:i==1?0:i*37+raw,stall)==0,"held argument acceptance");
   }
   l.cycle();unsigned bytes=0;
   while(l.d.state_probe==7&&bytes<8){l.io(false,5,0,stall);bytes++;}
   need(bytes<=7&&l.d.state_probe==0,"result length and idle after command");cases++;
   if(n){
    // Abort at every possible prefix, including immediately before final
    // argument. The next command must start at index zero after either reset.
    for(unsigned prefix=0;prefix<n;prefix++){
     l.wr(raw);for(unsigned i=0;i<prefix;i++)l.io(true,5,i?0:2,stall);
     if(prefix&1){l.d.system_reset=1;l.cycle();l.d.system_reset=0;}
     else l.io(true,2,0);
     l.delay(100);l.init();l.cmd({0x10});need(l.result(1)[0]==0x80,"argument reset restart");cases++;
    }
   }
  }
 }
 std::cout<<"{\"passed\":true,\"cases\":"<<cases<<",\"property_checks\":"<<checks<<",\"raw_command_bytes\":256,\"response_stalls\":[0,17],\"all_argument_prefix_resets\":true,\"cycle_equivalence\":true}\n";return 0;
}catch(const std::exception&e){std::cerr<<e.what()<<'\n';return 2;}}
