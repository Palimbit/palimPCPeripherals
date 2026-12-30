// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// EOT, the number of the last sector of the command (uPD765A data sheet,
// p.467): the transfer ends after the sector equal to EOT. FORMAT of MS-DOS
// verifies a track with EOT=0 and lets TC end the command, so an EOT lower
// than R must not refuse or shorten it. Table 2 (p.471) gives the result ID.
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
  if(a){need(!pending&&l<1440,"bounded backend request");pending=true;wait=2;requests++;reply=image[u][l*512+o];if(w){writes++;image[u][l*512+o]=v;}}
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
 // One DMA byte; false when the command has ended instead.
 bool byte(bool w,unsigned v,bool terminal,unsigned&got){
  unsigned n=0;while(!d.drq2&&n++<2000000){if((d.msr&0xc0)==0xc0)return false;cycle();}need(d.drq2,"DMA request");
  d.dma_valid=1;d.dma_write=w;d.dma_wdata=v;d.dma_rsp_ready=0;d.eval();need(d.dma_ready,"DACK taken");cycle();d.dma_valid=0;got=d.dma_rdata;need(!d.dma_error,"DMA direction");
  d.dma_rsp_ready=1;d.dma_complete=1;d.tc=terminal;cycle();d.dma_rsp_ready=0;d.dma_complete=0;d.tc=0;cycle();return true;}
 void select(unsigned u){io(true,2,0x3c|u);}
};
using Result=std::vector<unsigned>;
struct Command{unsigned op,drive,head,r,eot,stp,spt,tc;};// tc: sectors before TC, 0 for none
// Sectors the command moves and the result, from the data sheet.
Result model(const Command&t,std::vector<std::pair<unsigned,unsigned>>&moved){
 bool mt=t.op&0x80,scan=(t.op&31)>=17,two=scan&&t.stp==2;unsigned h=t.head,r=t.r,done=0;moved.clear();
 auto ends=[&](unsigned st0,unsigned st1,unsigned st2,unsigned c,unsigned hh,unsigned rr){return Result{st0|hh<<2|t.drive,st1,st2,c,hh,rr,2};};
 for(;;){
  if(r>t.spt)return ends(0x40,4,0,0,h,r);
  moved.push_back({h,r});done++;
  if(t.tc&&done==t.tc){
   if(r!=t.eot)return ends(0,0,0,0,h,r+1);
   if(!mt)return ends(0,0,0,1,h,1);
   auto z=ends(0,0,0,h?1:0,h^1,1);z[0]=h<<2|t.drive;return z;}
  bool last=r==t.eot||(two&&r+1==t.eot);
  if(!last){r+=two?2:1;continue;}
  if(mt&&!h){h=1;r=1;continue;}
  return ends(0x40,0x80,scan?4:0,0,h,r);
 }
}
int main(){try{
 Lab l;const unsigned fitted=l.d.fitted_units;unsigned cases=0;std::vector<std::pair<unsigned,unsigned>> moved;
 auto run=[&](const Command&t){
  phase="op "+std::to_string(t.op)+" drive "+std::to_string(t.drive)+" side "+std::to_string(t.head)+" R "+std::to_string(t.r)+" EOT "+std::to_string(t.eot)+" STP "+std::to_string(t.stp)+" SPT "+std::to_string(t.spt)+" TC after "+std::to_string(t.tc);
  bool scan=(t.op&31)>=17,write=(t.op&31)==5;auto want=model(t,moved);auto&image=l.image[t.drive];auto before=image;unsigned requests=l.requests;
  l.select(t.drive);l.cmd({t.op,t.head<<2|t.drive,0,t.head,t.r,2,t.eot,0x2a,t.stp});
  unsigned got=0,n=0;for(auto&m:moved){unsigned base=((m.first*t.spt)+m.second-1)*512;
   for(unsigned i=0;i<512;i++,n++){unsigned v=scan?before[base+i]^1:uint8_t(before[base+i]+0x33);
    need(l.byte(write||scan,v,t.tc&&n+1==t.tc*512,got),"transfer ended after "+std::to_string(n)+" bytes");
    if(write)before[base+i]=v;else if(!scan)need(got==before[base+i],"data");}}
  need(!l.byte(write||scan,0,false,got),"transfer goes on after the last sector");
  l.irq();auto z=l.result();std::string text;for(unsigned v:z)text+=" "+std::to_string(v);need(z==want,"result"+text);
  need(l.requests-requests==n,"backend requests");need(image==before,"image");need(l.d.msr==0x80&&!l.d.irq6,"idle after the result");cases++;};
 // FORMAT's verify and its write counterpart, on both sides, with and without MT.
 for(unsigned drive=0;drive<fitted;drive++)for(unsigned h=0;h<2;h++)for(unsigned op:{0x46U,0xe6U,0x45U,0xc5U})run({op,drive,h,1,0,0xff,9,9});
 // Every R and EOT of a nine-sector track, and EOT beyond it.
 for(unsigned op:{0x46U,0xc6U,0x45U,0xc5U})for(unsigned r=1;r<=9;r++)for(unsigned eot:{0U,1U,2U,3U,4U,5U,6U,7U,8U,9U,10U,15U,255U}){
  unsigned h=r&1;run({op,0,h,r,eot,0xff,9,0});unsigned whole=moved.size();
  for(unsigned tc:{1U,whole-1,whole})if(tc&&tc<=whole)run({op,0,h,r,eot,0xff,9,tc});}
 // MT from side 0 to side 1.
 for(unsigned eot:{0U,3U,8U,9U,12U})for(unsigned tc:{0U,3U,9U,11U})run({0xc6,0,0,1,eot,0xff,9,tc&&tc>(eot==3?6U:eot==8?16U:eot==9?18U:9U)?0:tc});
 // Tracks of 8 and 10 sectors.
 for(unsigned spt:{8U,10U}){l.d.a_8spt=spt==8;l.d.a_10spt=spt==10;l.d.eval();for(unsigned op:{0x46U,0x45U}){run({op,0,0,1,0,0xff,spt,spt});run({op,0,1,1,0,0xff,spt,0});run({op,0,1,1,spt,0xff,spt,0});}}
 l.d.a_8spt=l.d.a_10spt=0;l.d.eval();
 // SCAN without a match, by one sector and by two.
 for(unsigned stp:{1U,2U})for(unsigned r:{1U,2U,8U,9U})for(unsigned eot:{0U,1U,2U,7U,8U,9U,10U,15U})run({0x51,0,0,r,eot,stp,9,0});
 for(unsigned stp:{1U,2U})run({0x51,0,1,1,0,stp,9,4});
 // READ A TRACK counts sectors, not numbers (p.471): one with EOT below R is
 // still refused without data.
 phase="READ A TRACK";for(unsigned r=2;r<=9;r+=7){unsigned requests=l.requests,got;l.select(0);l.cmd({0x42,0,0,0,r,2,r-1,0x2a,0xff});need(!l.byte(false,0,false,got),"no data");l.irq();need(l.result()==Result({0x40,4,0,0,0,r,2})&&l.requests==requests,"refused");cases++;}
 run({0x42,0,0,1,9,0xff,9,0});
 // Without DMA there is no TC here: the bytes go on to the missing sector.
 phase="without DMA";l.select(0);l.cmd({3,0xdf,3});l.cmd({0x46,0,0,0,8,2,0,0x2a,0xff});for(unsigned i=0;i<1024;i++){unsigned n=0;while((l.d.msr&0xe0)!=0xe0&&n++<100000)l.cycle();need(n<100000,"byte ready");need(l.io(false,5)==l.image[0][7*512+i],"data");}
 l.irq();need(l.result()==Result({0x40,4,0,0,0,10,2}),"missing sector 10");cases++;
 std::cout<<"{\"passed\":true,\"cases\":"<<cases<<",\"property_checks\":"<<checks<<"}\n";return 0;
}catch(const std::exception&e){std::cerr<<e.what()<<'\n';return 2;}}
