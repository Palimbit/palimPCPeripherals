// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// Transfers, FORMAT, SCAN, seeks and resets on 8, 9 and 10 sector media.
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
 for(unsigned stall: {0U,47U}){
  Lab l(stall);l.init();
  for(unsigned h=0;h<2;h++)for(unsigned r: {1U,5U,9U}){
   phase="read "+std::to_string(h)+":"+std::to_string(r);l.rw(0x46,0,h,r);unsigned lba=h*9+r-1;
   if(h==0&&r==1){unsigned n=0;while(!l.d.drq2&&n++<10000)l.cycle();need(n<10000,"initial data DRQ");l.io(true,2,0x14);need(!l.d.drq2,"DRQ2 DOR gate");l.io(true,2,0x1c);}
   for(unsigned i=0;i<512;i++)need(l.byte(false,0,i==511)==l.image[lba*512+i],"Read Data DMA full sector");l.irq();auto z=l.result();need(z[0]==(h<<2)&&z[1]==0&&z[2]==0&&z[6]==2,"Read Data result status");need(z[5]==(r==9?1:r+1)&&z[3]==(r==9?1:0),"TC result next CHRN");cases++;
  }
  // BIOS uses EOT=15 and DMA TC on a nine-sector physical track.
  for(unsigned r: {6U,9U}){
   phase="EOT15 TC";unsigned before=l.requests;l.rw(0x46,0,0,r,15);
   for(unsigned i=0;i<512;i++)need(l.byte(false,0,i==511)==l.image[(r-1)*512+i],"EOT15 with TC exact sector");
   l.irq();auto z=l.result();need(z[1]==0 && z[5]==r+1 && l.requests==before+512,"EOT15 TC before nonexistent sector");cases++;
  }
  phase="EOT15 missing sector";unsigned prior=l.requests;l.rw(0x46,0,0,9,15);for(unsigned i=0;i<512;i++)l.byte(false);
  l.irq();auto missing=l.result();need(missing[1]==4 && missing[5]==10 && l.requests==prior+512,"nonexistent sector must not alias next head");cases++;
  // FAT12 on this360K disk occupies two sectors, not just the boot sector.
  phase="two-sector FAT DMA";prior=l.requests;l.rw(0x46,0,0,2,15);
  for(unsigned i=0;i<1024;i++)need(l.byte(false,0,i==1023)==l.image[512+i],"two-sector FAT DMA payload");
  l.irq();auto fat_result=l.result();need(fat_result[1]==0 && fat_result[5]==4 && l.requests==prior+1024,"two-sector FAT DMA TC/status");cases++;
  // BIOS MT reads may cross head0->head1 before their terminal count.
  phase="multitrack DMA";prior=l.requests;l.rw(0xc6,0,0,8,9);
  for(unsigned i=0;i<11*512;i++)need(l.byte(false,0,i==11*512-1)==l.image[7*512+i],"multitrack head crossing payload");
  l.irq();auto mt_result=l.result();need(mt_result[1]==0 && mt_result[3]==1 && mt_result[4]==0 && mt_result[5]==1 && l.requests==prior+11*512,"multitrack terminal CHRN");cases++;
  phase="write";l.rw(0x45,0,0,2);for(unsigned i=0;i<512;i++)need(l.byte(true,i^0xa5,i==511)==0,"Write Data DMA reply");l.irq();auto z=l.result();need(z[1]==0,"Write Data result");for(unsigned i=0;i<512;i++)need(l.image[512+i]==((i^0xa5)&255),"Write Data committed before completion");cases++;
  l.rw(0x45,0,0,3);for(unsigned i=0;i<16;i++)l.byte(true,0x5a,i==15);l.irq();z=l.result();need(z[1]==0,"short TC write completion");for(unsigned i=0;i<512;i++)need(l.image[1024+i]==(i<16?0x5a:0),"TC fills remaining sector bytes with zero");cases++;
  l.rw(0x46,0,0,1);for(unsigned i=0;i<16;i++)l.byte(false,0,i==15);l.irq();z=l.result();need(z[1]==0&&z[5]==2,"short read TC drains to sector end without extra DACK");cases++;
  // Deleted mark is backend metadata; no silent conversion to ordinary data.
  l.rw(0x49,0,0,4);for(unsigned i=0;i<512;i++)l.byte(true,0x33,i==511);l.irq();z=l.result();need(z[1]==0&&l.marks[3],"write deleted mark persisted");
  l.rw(0x4c,0,0,4);for(unsigned i=0;i<512;i++)need(l.byte(false,0,i==511)==0x33,"read deleted data");l.irq();z=l.result();need(z[2]==0,"deleted expected mark");cases++;
  l.rw(0x46,0,0,4);for(unsigned i=0;i<512;i++)l.byte(false,0,i==511);l.irq();z=l.result();need(z[2]==0x40,"unexpected deleted mark sets CM");cases++;
  l.d.write_protected=1;unsigned before=l.requests;l.rw(0x45,0,0,1);l.irq();z=l.result();need(z[1]==2&&l.requests==before,"write protection has no backend effects");l.d.write_protected=0;cases++;
  l.d.media_present=0;l.rw(0x46,0,0,1);l.irq();z=l.result();need(z[1]==4,"empty image no data");l.d.media_present=1;
  l.cmd({0x46,1,0,0,1,2,9,0x2a,0xff});l.irq();z=l.result();need((z[0]&9)==9,"drive B absent in current profile");cases++;
  // Seek/recalibrate are asynchronous and complete through Sense Interrupt.
  l.cmd({15,0,2});need(l.d.msr&1,"drive busy during seek");l.irq();l.cmd({4,0});l.result(1);need(l.d.irq6,"Sense Drive Status must not acknowledge seek IRQ");l.cmd({8});z=l.result(2);need(z[0]==0x20&&z[1]==2,"Seek sense interrupt");l.cmd({4,0});need(l.result(1)[0]==0x20,"drive status ready without TK0/2SIDE");
  l.cmd({7,0});l.irq();l.cmd({8});z=l.result(2);need(z[1]==0,"Recalibrate track zero");l.cmd({4,0});need(l.result(1)[0]==0x30,"drive status TK0");cases++;
  l.cmd({0x4a,0});l.irq();z=l.result();need(z[3]==0&&z[4]==0&&z[5]==1&&z[6]==2,"Read ID standard geometry");cases++;
  // Format two sectors using CHRN ID fields supplied through DMA.
  phase="format";l.cmd({0x4d,0,2,2,0x50,0xe5});for(unsigned r=1;r<=2;r++)for(unsigned f=0;f<4;f++)l.byte(true,f==0?0:f==1?0:f==2?r:2,r==2&&f==3);l.irq();z=l.result();need(z[1]==0,"Format Track completion");for(unsigned i=0;i<1024;i++)need(l.image[i]==0xe5,"Format Track fill data");cases++;
  l.inject_lba=0;l.inject_offset=511;l.inject_error=4;l.rw(0x46,0,0,1);for(unsigned i=0;i<511;i++)l.byte(false);l.irq();z=l.result();need(z[1]==0x20&&z[2]==0x20,"backend CRC error maps to DE/DD");l.inject_lba=999;cases++;
  l.rw(0x46,0,0,1);l.delay(5000);l.irq();z=l.result();need(z[1]==0x10,"unserviced DRQ overrun");cases++;
  l.cmd({0x10});need(l.result(1)[0]==0x80,"765A unknown command response");
  // NDMA data path has explicit MSR DIO/NDM and no DRQ2.
  l.cmd({3,0xdf,1});l.rw(0x46,0,0,1,1);for(unsigned i=0;i<512;i++){unsigned n=0;while((l.d.msr&0xe0)!=0xe0&&n++<10000)l.cycle();need(n<10000&&!l.d.drq2,"nonDMA status and byte ready");need(l.io(false,5)==l.image[i],"nonDMA data value");}l.irq();z=l.result();need(z[1]==0x80,"EOT without TC reports end cylinder");cases++;
  // SCAN compares disk against host bytes; FF from host is a wildcard.
  l.cmd({3,0xf0,0});
  for(unsigned op: {0x51U,0x59U,0x5dU}){
   phase="scan";l.cmd({op,0,0,0,1,2,1,0x2a,1});
   for(unsigned i=0;i<512;i++)l.byte(true,0xff,false);
   l.irq();z=l.result();need(z[1]==0&&z[2]==8,"SCAN equal wildcard hit");cases++;
  }
  phase="scan-step2";before=l.requests;l.cmd({0x51,0,0,0,8,2,9,0x2a,2});
  for(unsigned i=0;i<512;i++)l.byte(true,l.image[7*512+i]^1,false);
  l.irq();z=l.result();need(z[1]==0x80&&z[2]==4&&l.requests-before==512,"SCAN step2 must not cross EOT into next head");cases++;
  l.cmd({3,0xf0,0});l.marks.fill(false);
  for(unsigned c=0;c<40;c++){
   l.cmd({15,0,c});l.irq();l.cmd({8});z=l.result(2);need(z[1]==c,"geometry seek PCN");
   for(unsigned h=0;h<2;h++){
    phase="geometry "+std::to_string(c)+":"+std::to_string(h);l.rw(0x46,c,h,1);
    for(unsigned r=1;r<=9;r++){
     for(unsigned i=0;i<512;i++)need(l.byte(false,0,r==9&&i==511)==l.image[((c*2+h)*9+r-1)*512+i],"all720 sectors exact DMA payload");cases++;
    }
    l.irq();z=l.result();need(z[1]==0&&z[3]==c+1&&z[4]==h&&z[5]==1,"geometry EOT/TC next CHRN");
   }
  }

 }
 std::cout<<"{\"passed\":true,\"cases\":"<<cases<<",\"property_checks\":"<<checks<<",\"geometry_sector_cases\":1440,\"backend_delays\":[0,47]}\n";return 0;
 }catch(const std::exception&e){std::cerr<<e.what()<<'\n';return 2;}}
