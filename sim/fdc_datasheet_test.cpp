// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// palim_fdc765 against the NEC uPD765A data sheet (page numbers of the 1982
// catalog edition): SCAN conditions byte by byte with FFh masks (p.472, Table
// 4 p.473), HD selects the side and H is compared with the ID (p.471), the
// drive busy bits last until SENSE INTERRUPT STATUS (p.473) and RECALIBRATE
// gives up after 77 step pulses (p.474). READ, WRITE and FORMAT on both sides
// of both drives, with H equal to HD, are checked sector by sector.
#include "Vfdc_lab.h"
#include "verilated.h"
#include <array>
#include <cstdint>
#include <functional>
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
  if(a){need(u<2&&l<1440&&o<512,"backend request inside the image");pending=true;wait=2;requests++;reply=image[u][l*512+o];if(w){writes++;image[u][l*512+o]=v;}}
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
 // One execution phase: a byte per DRQ until the result phase. TC with byte
 // `last`. Returns the number of bytes moved.
 unsigned run(bool write,unsigned last,const std::function<unsigned(unsigned)>&out,const std::function<void(unsigned,unsigned)>&in){
  unsigned n=0,idle=0;
  while(d.state_probe!=7){if(!d.drq2){cycle();need(idle++<4000000,"execution ends");continue;}idle=0;
   d.dma_valid=1;d.dma_write=write;d.dma_wdata=write?out(n):0;d.dma_rsp_ready=0;d.eval();need(d.dma_ready,"DACK");cycle();d.dma_valid=0;if(!write)in(n,d.dma_rdata);
   d.dma_rsp_ready=1;cycle();d.dma_rsp_ready=0;d.dma_complete=1;d.tc=n==last;cycle();d.dma_complete=0;d.tc=0;cycle();n++;}
  return n;}
 void seek(unsigned u,unsigned cyl){cmd({15,u,cyl});irq();auto r=sense();need(r[0]==(0x20|u)&&r[1]==cyl,"seek");}
};
uint8_t fill(unsigned u,unsigned c,unsigned h,unsigned r,unsigned i){return uint8_t(i*7+u*3+c*5+h*11+r*17);}
int main(){try{
 Lab l;unsigned scans=0,mismatches=0,sectors=0;
 // ---------------------------------------------------------------- SCAN
 phase="scan";l.select(0);
 struct Case{unsigned at0,disk0,host0,at1,disk1,host1;};
 // Two bytes of the sector differ from the rest, which is equal.
 const Case cases[]={{0,1,1,1,5,5},{0,1,2,1,5,3},{0,2,1,1,3,5},{0,1,2,1,3,5},{0,2,1,1,5,3},{0,1,2,511,5,3},{0,2,1,511,3,5},{511,1,2,0,9,9},{511,2,1,0,9,9},
  {0,0xff,2,1,5,5},{0,2,0xff,1,5,5},{0,0xff,2,1,5,3},{0,0xff,2,1,3,5},{0,0xff,0xff,1,3,5},{0,0,0xfe,1,0xfe,0},{100,0x7f,0x80,101,0x80,0x80},{100,0x80,0x7f,101,0x80,0x80}};
 for(unsigned h=0;h<2;h++)for(const Case&k:cases)for(unsigned op:{0x51U,0x59U,0x5dU}){
  unsigned base=(h*9+8)*512; // cylinder 0, sector 9
  for(unsigned i=0;i<512;i++)l.image[0][base+i]=uint8_t(i&0x7f);
  l.image[0][base+k.at0]=uint8_t(k.disk0);l.image[0][base+k.at1]=uint8_t(k.disk1);
  auto host=[&](unsigned i)->unsigned{return i==k.at0?k.host0:i==k.at1?k.host1:i&0x7f;};
  bool equal=true,low=true,high=true;
  for(unsigned i=0;i<512;i++){unsigned f=l.image[0][base+i],p=host(i);if(f==0xff||p==0xff)continue;if(f!=p)equal=false;if(f>p)low=false;if(f<p)high=false;}
  bool met=op==0x51?equal:op==0x59?low:high;
  l.cmd({op,h<<2,0,h,9,2,9,0x2a,1});need(l.run(true,9999,host,{})==512,"one sector compared");
  auto r=l.result();need(r[2]==(met?equal?8u:0u:4u),"ST2 "+std::to_string(r[2])+" op "+std::to_string(op)+" case "+std::to_string(&k-cases));
  need((r[0]&0xc0)==(met?0:0x40),"ST0");scans++;
 }
 // ------------------------------------------ READ, WRITE, FORMAT, HD and H
 for(unsigned u=0;u<2;u++){
  l.select(u);phase="sides, drive "+std::to_string(u);
  for(unsigned c:{0U,1U,20U,39U}){
   l.seek(u,c);
   for(unsigned h=0;h<2;h++){
    unsigned lba=(c*2+h)*9;auto before=l.image[u];
    // FORMAT nine sectors: the IDs carry the side the command selects.
    l.cmd({0x4d,h<<2|u,2,9,0x50,0xf6});need(l.run(true,35,[&](unsigned n)->unsigned{return n%4==0?c:n%4==1?h:n%4==2?n/4+1:2;},{})==36,"FORMAT ID bytes");
    auto r=l.result();need(r[0]==(h<<2|u)&&!r[1]&&!r[2],"FORMAT result");
    for(unsigned i=0;i<l.image[u].size();i++){bool in=i/512>=lba&&i/512<lba+9;if(l.image[u][i]!=(in?0xf6:before[i]))need(false,"FORMAT touches its track only");}checks++;
    // WRITE the nine sectors and READ them back.
    l.cmd({0x45,h<<2|u,c,h,1,2,9,0x2a,0xff});need(l.run(true,9*512-1,[&](unsigned n)->unsigned{return fill(u,c,h,n/512,n%512);},{})==9*512,"WRITE bytes");
    r=l.result();need(r[0]==(h<<2|u)&&!r[1]&&!r[2]&&r[3]==c+1&&r[4]==h&&r[5]==1,"WRITE result");
    for(unsigned i=0;i<l.image[u].size();i++){bool in=i/512>=lba&&i/512<lba+9;if(l.image[u][i]!=(in?fill(u,c,h,i/512-lba,i%512):before[i]))need(false,"WRITE touches its track only");}checks++;
    l.cmd({0x46,h<<2|u,c,h,1,2,9,0x2a,0xff});bool same=true;need(l.run(false,9*512-1,{},[&](unsigned n,unsigned v){same&=v==fill(u,c,h,n/512,n%512);})==9*512,"READ bytes");
    r=l.result();need(same&&r[0]==(h<<2|u)&&!r[1]&&!r[2],"READ data and result");sectors+=9;
   }
   // MT from side 0 to side 1.
   l.cmd({0xc6,u,c,0,9,2,9,0x2a,0xff});bool same=true;need(l.run(false,1023,{},[&](unsigned n,unsigned v){same&=v==(n<512?fill(u,c,0,8,n):fill(u,c,1,0,n-512));})==1024,"MT READ bytes");
   auto r=l.result();need(same&&r[0]==(4|u)&&!r[1]&&r[4]==1&&r[5]==2,"MT READ crosses to side 1");
   // H other than HD: no such ID on the side HD selects. No data moves.
   for(unsigned h=0;h<2;h++)for(unsigned op:{0x46U,0x45U,0x4cU,0x49U,0x51U,0x59U,0x5dU,0xc6U})for(unsigned other:{h^1U,2U,0x80U|h,0xffU}){
    unsigned q=l.requests;l.cmd({op,h<<2|u,c,other,1,2,9,0x2a,1});need(l.run(op!=0x46&&op!=0x4c&&op!=0xc6,9999,[](unsigned){return 0U;},[](unsigned,unsigned){})==0,"no data for H "+std::to_string(other));
    r=l.result();need(r[0]==(0x40u|h<<2|u)&&r[1]==4&&!r[2]&&r[3]==c&&r[4]==other&&r[5]==1&&r[6]==2&&l.requests==q,"No Data for H other than HD");mismatches++;
   }
   for(unsigned h=0;h<2;h++){unsigned q=l.writes;l.cmd({0x4d,h<<2|u,2,1,0x50,0xe5});l.run(true,3,[&](unsigned n)->unsigned{return n==0?c:n==1?h^1:n==2?1:2;},{});r=l.result();need((r[0]&0xc4)==(0x40u|h<<2)&&l.writes==q,"FORMAT never writes the other side");}
   for(unsigned h=0;h<2;h++){l.cmd({0x4a,h<<2|u});r=l.result();need(r[0]==(h<<2|u)&&r[3]==c&&r[4]==h,"READ ID side");}
  }
 }
 // ------------------------------------------------- drive busy bits
 phase="busy bits";
 for(unsigned fast=0;fast<2;fast++)for(unsigned u=0;u<2;u++){
  l.d.fast=fast;l.select(u);l.cmd({15,u,5});need((l.d.msr&0x1f)==(1u<<u),"busy during the seek, controller free");l.irq();
  for(unsigned i=0;i<20000;i++)l.cycle();need((l.d.msr&0x9f)==(0x80u|1u<<u),"busy until SENSE INTERRUPT STATUS");
  l.cmd({4,u});l.result(1);need((l.d.msr&0x0f)==(1u<<u),"SENSE DRIVE STATUS keeps it");
  auto r=l.sense();need(r[0]==(0x20|u)&&r[1]==5,"seek end");need(l.d.msr==0x80,"cleared by SENSE INTERRUPT STATUS");
  l.cmd({7,u});l.irq();need((l.d.msr&0x0f)==(1u<<u),"busy after RECALIBRATE");l.sense();need(l.d.msr==0x80,"cleared after RECALIBRATE");
 }
 l.d.fast=1;l.cmd({15,0,3});l.cmd({15,1,4});l.irq();for(unsigned i=0;i<200;i++)l.cycle();need((l.d.msr&0x0f)==3,"both drives busy");l.sense();need((l.d.msr&0x0f)==2,"drive B still busy");l.sense();need(l.d.msr==0x80,"both cleared");
 l.cmd({15,0,3});l.irq();l.io(true,2,0);l.io(true,2,0x3c);need((l.d.msr&0x0f)==0,"reset clears the busy bits");
 for(unsigned i=0;i<60000;i++)l.cycle();for(unsigned i=0;i<4;i++)l.sense();
 // ------------------------------------------------- 77 step pulses
 for(unsigned u=l.d.a_cylinders>77?0:1;u<2;u++)for(unsigned c:{76U,77U,78U,79U}){
  phase="recalibrate drive "+std::to_string(u)+" from "+std::to_string(c);l.select(u);l.cmd({7,u});l.irq();l.sense();l.seek(u,c);
  l.cmd({7,u});l.irq();auto r=l.sense();need(r[0]==((c>77?0x70u:0x20u)|u)&&r[1]==0,"ST0 "+std::to_string(r[0]));
  l.cmd({4,u});r=l.result(1);need(((r[0]&0x10)!=0)==(c<=77),"TRACK 0");
  if(c>77){l.cmd({0x4a,u});r=l.result();need(r[3]==c-77,"the head stands at cylinder "+std::to_string(c-77));
   l.cmd({7,u});l.irq();r=l.sense();need(r[0]==(0x20|u)&&r[1]==0,"second RECALIBRATE");l.cmd({4,u});need(l.result(1)[0]&0x10,"TRACK 0 after the second");}
  l.cmd({0x46,u,0,0,1,2,1,0x2a,0xff});need(l.run(false,511,{},[](unsigned,unsigned){})==512,"cylinder 0 reads");r=l.result();need(!r[1],"cylinder 0 result");
 }
 std::cout<<"{\"passed\":true,\"property_checks\":"<<checks<<",\"scans\":"<<scans<<",\"track_sectors\":"<<sectors<<",\"h_mismatches\":"<<mismatches<<"}\n";return 0;
}catch(const std::exception&e){std::cerr<<e.what()<<'\n';return 2;}}
