// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// The b_40_cylinders input: drive B as a 40-cylinder 360 KiB drive (40x2x9).
// SEEK to cylinder 39 and a read of its last sector work, with the same
// image layout as the 80-cylinder drive (LBA = (C*2+H)*9+R-1, so the last
// sector is LBA 719 of a 368,640-byte image); SEEK to 40 is refused and a
// read of cylinder 40 finds no matching ID. With the input at 0 drive B
// keeps its 80 cylinders. Run with ENABLE_B=1.
#include "Vfdc_lab.h"
#include "verilated.h"
#include <vector>
#include <iostream>
#include <stdexcept>
#include <string>
unsigned checks=0;std::string phase="init";
void need(bool b,const std::string&s){checks++;if(!b)throw std::runtime_error(s+" ("+phase+")");}
struct Lab{
 VerilatedContext c;Vfdc_lab d{&c};unsigned long long cycles=0;
 unsigned b_sectors;bool pending=false;unsigned wait=0,reply=0,requests=0;
 std::vector<unsigned> lbas;
 static unsigned pattern(unsigned unit,unsigned lba,unsigned offset){return (unit*101+lba*7+offset*13+0x35)&255;}
 void cycle(){
  d.clk=0;d.media_ready=!pending;d.media_rsp_valid=pending&&wait==0;d.media_rdata=reply;d.media_error=0;d.media_deleted=0;d.eval();
  bool a=d.media_valid&&d.media_ready,r=d.media_rsp_valid&&d.media_rsp_ready;unsigned u=d.media_unit,l=d.media_lba,o=d.media_offset;
  d.clk=1;d.eval();c.timeInc(1);d.clk=0;d.eval();c.timeInc(1);cycles++;
  if(r)pending=false;if(pending&&wait)wait--;
  if(a){need(u==1&&l<b_sectors&&o<512,"backend request inside the drive B image");pending=true;wait=2;requests++;reply=pattern(u,l,o);if(o==0)lbas.push_back(l);}
 }
 void delay(unsigned n){for(unsigned i=0;i<n;i++)cycle();}
 explicit Lab(bool b40):b_sectors(b40?720:1440){d.fast=1;d.b_40_cylinders=b40;d.no_drive=0;d.a_single_sided=0;d.a_8spt=d.a_10spt=0;
  d.drive_ready=d.media_present=d.drive_b_ready=d.media_b_present=1;d.cold_reset=1;cycle();d.cold_reset=0;}
 unsigned io(bool w,unsigned a,unsigned v=0){
  d.io_valid=1;d.io_write=w;d.io_address=a;d.io_wdata=v;d.io_rsp_ready=0;d.eval();need(d.io_ready,"FDC I/O ready");cycle();d.io_valid=0;unsigned r=d.io_rdata|(unsigned(d.io_error)<<8);
  d.io_rsp_ready=1;cycle();d.io_rsp_ready=0;return r;
 }
 void wr(unsigned v){unsigned n=0;while(!(d.msr&128)&&n++<100000)cycle();need(n<100000,"FDC RQM before command");need(io(true,5,v)==0,"FDC command byte");}
 unsigned rd(){unsigned n=0;while((d.msr&192)!=192&&n++<100000)cycle();need(n<100000,"FDC result watchdog");return io(false,5);}
 void cmd(std::initializer_list<unsigned> b){for(unsigned v:b)wr(v);cycle();}
 std::vector<unsigned> result(unsigned count){std::vector<unsigned> r;for(unsigned i=0;i<count;i++)r.push_back(rd());return r;}
 void irq(){unsigned n=0;while(!d.irq6&&n++<4000000)cycle();need(d.irq6,"FDC interrupt watchdog");}
 void init(){need(io(true,2,0x3c)==0,"DOR reset release");delay(50000);need(d.irq6,"reset ready interrupt");
  for(unsigned i=0;i<4;i++){cmd({8});auto r=result(2);need(r[0]==(0xc0|i)&&r[1]==0,"reset sense interrupt queue");}
  cmd({3,0xdf,0});need(d.msr==0x80,"Specify DMA idle");io(true,2,0x3d);}
 unsigned byte(bool terminal){unsigned n=0;while(!d.drq2&&n++<4000000){if(d.irq6&&d.state_probe==7)throw std::runtime_error("unexpected FDC result before data ("+phase+")");cycle();}
  need(d.drq2,"DMA byte watchdog");d.dma_valid=1;d.dma_write=0;d.dma_wdata=0;d.dma_rsp_ready=0;d.eval();need(d.dma_ready,"FDC DACK acceptance");cycle();d.dma_valid=0;
  unsigned r=d.dma_rdata;d.dma_rsp_ready=1;cycle();d.dma_rsp_ready=0;d.dma_complete=1;d.tc=terminal;cycle();d.dma_complete=0;d.tc=0;cycle();return r;}
 void seek(unsigned cyl,unsigned st0,unsigned pcn){cmd({15,1,cyl});irq();cmd({8});auto r=result(2);
  need(r[0]==st0&&r[1]==pcn,"SEEK B to "+std::to_string(cyl)+": ST0 "+std::to_string(r[0])+" PCN "+std::to_string(r[1]));}
 // READ DATA of one whole sector (EOT = R, TC on its last byte) on drive B.
 std::vector<unsigned> read(unsigned cyl,unsigned h,unsigned r,bool data){
  unsigned before=requests;lbas.clear();cmd({0x46,4*h+1,cyl,h,r,2,r,0x2a,0xff});
  if(data){unsigned lba=(cyl*2+h)*9+r-1;for(unsigned i=0;i<512;i++)need(byte(i==511)==pattern(1,lba,i),"sector data");}
  irq();auto res=result(7);if(!data)need(requests==before,"no backend request");return res;}
};
int main(){try{
 {phase="40 cylinders";Lab l(true);l.init();
  l.seek(39,0x21,39);
  auto r=l.read(39,1,9,true);need((r[0]&0xc0)==0&&r[1]==0&&r[2]==0,"read C39 H1 R9 ends normally");
  need(l.lbas.size()==1&&l.lbas[0]==719,"C39 H1 R9 is LBA 719, the last sector of a 368,640-byte image");
  r=l.read(39,0,1,true);need(l.lbas.size()==1&&l.lbas[0]==702,"C39 H0 R1 is LBA 702");
  l.seek(40,0x69,39);
  r=l.read(40,0,1,false);need(r[0]==0x41&&r[1]==0x04&&r[2]==0x10,"read C40: no ID, wrong cylinder");
  l.seek(0,0x21,0);l.seek(20,0x21,20);
  r=l.read(20,1,5,true);need(l.lbas.size()==1&&l.lbas[0]==(20*2+1)*9+4,"C20 H1 R5 is LBA 373");
  l.cmd({7,1});l.irq();l.cmd({8});auto s=l.result(2);need(s[0]==0x21&&s[1]==0,"RECALIBRATE B");}
 {phase="80 cylinders";Lab l(false);l.init();
  l.seek(40,0x21,40);l.seek(79,0x21,79);
  auto r=l.read(79,1,9,true);need((r[0]&0xc0)==0&&r[1]==0,"read C79 H1 R9 ends normally");
  need(l.lbas.size()==1&&l.lbas[0]==1439,"C79 H1 R9 is LBA 1439");
  l.seek(80,0x69,79);}
 std::cout<<"{\"passed\":true,\"property_checks\":"<<checks<<"}\n";return 0;
}catch(const std::exception&e){std::cerr<<e.what()<<'\n';return 2;}}
