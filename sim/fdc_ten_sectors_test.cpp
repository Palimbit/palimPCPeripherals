// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// Ten-sector single-sided media (200 KiB) in drive A next to a 720 KiB drive B.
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
 VerilatedContext c;Vfdc_lab d{&c};std::vector<unsigned char> image=std::vector<unsigned char>(1080*1024);std::array<bool,2160> marks{};
 unsigned unit=0;bool pending=false;unsigned latency=0,wait=0,reply=0,err=0,del=0,cycles=0,requests=0,inject_lba=999,inject_offset=999,inject_error=0;
 void cycle(){
  d.clk=0;d.media_ready=!pending;d.media_rsp_valid=pending&&wait==0;d.media_rdata=reply;d.media_error=err;d.media_deleted=del;d.eval();
  bool a=d.media_valid&&d.media_ready,r=d.media_rsp_valid&&d.media_rsp_ready;unsigned u=d.media_unit,l=d.media_lba,o=d.media_offset,v=d.media_wdata;bool w=d.media_write,m=d.media_mark_deleted;
  d.clk=1;d.eval();c.timeInc(1);d.clk=0;d.eval();c.timeInc(1);cycles++;
  if(r)pending=false;if(pending&&wait)wait--;
  if(a){need(!pending&&u<2&&l<(u?1440U:720U)&&o<512,"bounded single backend request");pending=true;wait=latency;requests++;reply=image[((u?720:0)+l)*512+o];del=marks[(u?720:0)+l];err=l==inject_lba&&o==inject_offset?inject_error:0;
   if(w&&!err){image[((u?720:0)+l)*512+o]=v;if(o==0)marks[(u?720:0)+l]=m;}}
 }
 void delay(unsigned n){for(unsigned i=0;i<n;i++)cycle();}
 Lab(unsigned stall=0):latency(stall){for(unsigned i=0;i<image.size();i++)image[i]=(i*37+(i>>9)*13+0x5a)&255;d.a_single_sided=0;d.a_8spt=d.a_10spt=0;d.drive_ready=d.media_present=d.drive_b_ready=d.media_b_present=1;d.cold_reset=1;cycle();d.cold_reset=0;}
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
 void init(){need(io(true,2,0x3c)==0,"DOR reset release");delay(50000);need(d.irq6,"reset ready interrupt within1.024ms");unsigned snap=io(false,4,0,17);need(snap==0x80&&d.irq6,"MSR read does not acknowledge interrupt");for(unsigned i=0;i<4;i++){cmd({8});auto r=result(2);need(r[0]==(0xc0|i)&&r[1]==0,"reset sense interrupt queue");}cmd({3,0xdf,0});need(d.msr==0x80,"Specify DMA idle");}
 unsigned byte(bool w,unsigned v=0,bool terminal=false){unsigned n=0;while(!d.drq2&&n++<2000000){if(d.irq6&&d.state_probe==7)throw std::runtime_error("unexpected FDC result before data");cycle();}need(d.drq2,"DMA byte watchdog "+phase+" state="+std::to_string(d.state_probe));d.dma_valid=1;d.dma_write=w;d.dma_wdata=v;d.dma_rsp_ready=0;d.eval();need(d.dma_ready,"FDC DACK acceptance");cycle();d.dma_valid=0;
  unsigned r=d.dma_rdata|(unsigned(d.dma_error)<<8);for(unsigned i=0;i<latency;i++){cycle();need(d.dma_rsp_valid&&(d.dma_rdata|(unsigned(d.dma_error)<<8))==r,"retained DMA byte reply");}
  d.dma_rsp_ready=1;cycle();d.dma_rsp_ready=0;d.dma_complete=1;d.tc=terminal;cycle();d.dma_complete=0;d.tc=0;cycle();return r;
 }
 void rw(unsigned op,unsigned c,unsigned h,unsigned s,unsigned eot=9){cmd({op, (h<<2)|unit,c,h,s,2,eot,0x2a,0xff});}
};
int main(){try{
 // A made-up 200 KiB image: every byte depends on its sector and offset.
 std::vector<unsigned char> master(204800);
 for(unsigned i=0;i<master.size();i++)master[i]=(i*29+(i>>9)*7+0xa3)&255;
 unsigned sectors=0;
 for(unsigned stall:{0U,47U}){
  Lab l(stall);l.init();l.d.a_single_sided=1;l.d.a_10spt=1;l.d.a_8spt=0;
  std::copy(master.begin(),master.end(),l.image.begin());l.cmd({3,0xff,0});
  for(unsigned c=0;c<40;c++){
   l.cmd({15,0,c});l.irq();l.cmd({8});auto r=l.result(2);need(r[1]==c,"200K seek PCN");
   for(unsigned s=1;s<=10;s++){
    l.rw(0x46,c,0,s,15);
    for(unsigned o=0;o<512;o++)need(l.byte(false,0,o==511)==master[(c*10+s-1)*512+o],"200K own-image CHS payload");
    r=l.result();need(!r[1]&&!r[2]&&r[5]==s+1,"200K TC/EOT15 result");sectors++;
   }
  }
  unsigned before=l.requests;auto dma=l.d.dma_bytes;
  l.rw(0x46,39,0,11,15);auto r=l.result();need(r[1]==4&&l.requests==before&&l.d.dma_bytes==dma,"sector11 has no side effects");cases++;
  l.rw(0x46,39,0,10,15);for(unsigned o=0;o<512;o++)l.byte(false);
  r=l.result();need(r[1]==4&&r[5]==11&&l.requests==before+512,"200K missing sector after EOT15 no alias");cases++;
  for(unsigned op:{0x46U,0x45U,0x4aU,0x4dU}){
   before=l.requests;dma=l.d.dma_bytes;
   if(op==0x4a)l.cmd({op,4});else if(op==0x4d)l.cmd({op,4,2,1,0x50,0xe5});else l.cmd({op,4,39,1,1,2,10,0x2a,0xff});
   r=l.result();need(r[1]==4&&l.requests==before&&l.d.dma_bytes==dma,"200K nonexistent head rejected");cases++;
  }
  l.rw(0x46,39,0,9,15);
  for(unsigned o=0;o<1024;o++)need(l.byte(false,0,o==1023)==master[398*512+o],"200K multi-sector9to10 DMA");
  r=l.result();need(!r[1]&&r[5]==11,"200K two-sector TC");cases++;
  before=l.requests;l.rw(0xc6,39,0,10,10);
  for(unsigned o=0;o<512;o++)l.byte(false);
  r=l.result();need(r[1]==4&&r[4]==1&&l.requests==before+512,"200K MT absent side");cases++;
  l.rw(0xc6,39,0,10,10);for(unsigned o=0;o<512;o++)l.byte(false,0,o==511);
  r=l.result();need(!r[1],"200K MT TC before absent side");cases++;
  l.d.write_protected=1;before=l.requests;l.rw(0x45,39,0,10,10);r=l.result();need(r[1]==2&&l.requests==before,"200K write protection");l.d.write_protected=0;cases++;
  l.rw(0x45,39,0,10,10);for(unsigned o=0;o<512;o++)l.byte(true,uint8_t(o^0x6d),o==511);r=l.result();need(!r[1],"200K last sector write");
  l.rw(0x46,39,0,10,10);for(unsigned o=0;o<512;o++)need(l.byte(false,0,o==511)==uint8_t(o^0x6d),"200K write readback");r=l.result();need(!r[1],"200K readback completion");cases++;
  l.cmd({3,0xff,1});l.rw(0x46,39,0,10,10);
  for(unsigned o=0;o<512;o++){unsigned n=0;while((l.d.msr&0xe0)!=0xe0&&n++<10000)l.cycle();need(n<10000&&!l.d.drq2,"200K PIO slot");need(l.io(false,5,0,17)==uint8_t(o^0x6d),"200K PIO byte");}
  l.irq();r=l.result();need(r[1]==0x80,"200K PIO EOC without TC");l.cmd({3,0xff,0});cases++;
  l.cmd({0x4d,0,2,10,0x50,0xe5});
  for(unsigned s=1;s<=10;s++)for(unsigned field=0;field<4;field++)l.byte(true,field==0?39:field==1?0:field==2?s:2,false);
  l.irq();r=l.result();need(!r[1],"200K FORMAT ten sectors");
  for(unsigned o=0;o<5120;o++)need(l.image[390*512+o]==0xe5,"200K FORMAT exact last track");cases++;
  l.unit=1;l.io(true,2,0x3d);l.cmd({15,1,79});l.irq();l.cmd({8});r=l.result(2);need(r[1]==79,"B720 seek with A10SPT");
  l.rw(0x46,79,1,9);for(unsigned o=0;o<512;o++)need(l.byte(false,0,o==511)==l.image[(720+1439)*512+o],"A10SPT must not leak to B720");r=l.result();need(!r[1],"B720 completion with A10SPT");cases++;
 }
 std::cout<<"{\"passed\":true,\"cases\":"<<cases<<",\"property_checks\":"<<checks<<",\"own_image_sectors_checked\":"<<sectors<<",\"CHS\":[40,1,10],\"delays\":[0,47],\"B720_preserved\":true}\n";return 0;
}catch(const std::exception&e){std::cerr<<e.what()<<'\n';return 2;}}
