// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// Drive A as an 80-cylinder 720 KiB drive (A_CYLINDERS=80).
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
 VerilatedContext c;Vfdc_lab d{&c};std::vector<unsigned char> image=std::vector<unsigned char>(720*1024);std::array<bool,1440> marks{};
 bool pending=false;unsigned latency=0,wait=0,reply=0,err=0,del=0,cycles=0,requests=0,inject_lba=999,inject_offset=999,inject_error=0;
 void cycle(){
  d.clk=0;d.media_ready=!pending;d.media_rsp_valid=pending&&wait==0;d.media_rdata=reply;d.media_error=err;d.media_deleted=del;d.eval();
  bool a=d.media_valid&&d.media_ready,r=d.media_rsp_valid&&d.media_rsp_ready;unsigned l=d.media_lba,o=d.media_offset,v=d.media_wdata;bool w=d.media_write,m=d.media_mark_deleted;
  d.clk=1;d.eval();c.timeInc(1);d.clk=0;d.eval();c.timeInc(1);cycles++;
  if(r)pending=false;if(pending&&wait)wait--;
  if(a){need(!pending&&l<1440&&o<512,"bounded single backend request");pending=true;wait=latency;requests++;reply=image[l*512+o];del=marks[l];err=l==inject_lba&&o==inject_offset?inject_error:0;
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
 for(unsigned stall:{0U,47U}){
  Lab l(stall);l.init();l.cmd({3,0xff,0});
  // Every cylinder of both sides, first and last sector.
  for(unsigned c=0;c<80;c+=c<78?13:1){
   l.cmd({15,0,c});l.irq();l.cmd({8});auto r=l.result(2);need(r[0]==0x20&&r[1]==c,"80-cylinder seek");
   for(unsigned h=0;h<2;h++)for(unsigned s:{1U,9U}){
    l.rw(0x46,c,h,s,s);
    for(unsigned o=0;o<512;o++)need(l.byte(false,0,o==511)==l.image[((c*2+h)*9+s-1)*512+o],"80-cylinder CHS payload");
    r=l.result();need(!r[1]&&!r[2],"80-cylinder read result");cases++;
   }
  }
  // The last sector of the disk is written and read back.
  l.rw(0x45,79,1,9,9);for(unsigned o=0;o<512;o++)l.byte(true,uint8_t(o^0x3b),o==511);auto r=l.result();need(!r[1],"last sector write");
  for(unsigned o=0;o<512;o++)need(l.image[1439*512+o]==uint8_t(o^0x3b),"last sector lands at the end of the image");cases++;
  // Cylinder 80 does not exist.
  unsigned before=l.requests;l.cmd({15,0,80});l.irq();l.cmd({8});r=l.result(2);need((r[0]&0xf8)==0x68&&l.requests==before,"seek past the last cylinder is refused");cases++;
 }
 std::cout<<"{\"passed\":true,\"cases\":"<<cases<<",\"property_checks\":"<<checks<<",\"CHS\":[80,2,9]}\n";return 0;
}catch(const std::exception&e){std::cerr<<e.what()<<'\n';return 2;}}
