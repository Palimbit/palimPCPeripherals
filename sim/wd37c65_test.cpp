// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// WD37C65B: modes and resets, operations and control registers, data rates,
// 720K, 1.44M, 1.2M and 360K media, rate mismatch, disk change at port 7,
// 77-step RECALIBRATE, DMA/IRQ/TC qualification. The disk images are made
// up by the test.
#include "Vpalim_wd37c65.h"
#include "verilated.h"
#include <array>
#include <cstdint>
#include <iostream>
#include <stdexcept>
#include <string>
#include <vector>
unsigned checks=0,cases=0;std::string phase="init";
void need(bool b,const std::string&s){checks++;if(!b)throw std::runtime_error(phase+": "+s);}
enum{T360=0,T12=1,T720=2,T144=3};
enum{M160=0,M180=1,M320=2,M360=3,M720=4,M12=5,M144=6,MNONE=7};
const unsigned spt_of[8]={8,9,8,9,9,15,18,9},sides_of[8]={1,1,2,2,2,2,2,2},cyl_of[8]={40,40,40,40,80,80,80,80};
struct Lab{
 VerilatedContext c;Vpalim_wd37c65 d{&c};
 std::array<std::vector<uint8_t>,2> image;std::array<unsigned,2> medium{};
 bool pending=false;unsigned wait=0,reply=0,cycles=0,requests=0,last_wait=0;std::array<unsigned,2> steps{};uint64_t now=0;
 unsigned sectors(unsigned u){return cyl_of[medium[u]]*sides_of[medium[u]]*spt_of[medium[u]];}
 void cycle(){
  d.clk=0;d.media_ready=!pending;d.media_rsp_valid=pending&&wait==0;d.media_rdata=reply;d.media_error=0;d.media_deleted=0;d.eval();
  bool a=d.media_valid&&d.media_ready,r=d.media_rsp_valid&&d.media_rsp_ready;unsigned u=d.media_unit,l=d.media_lba,o=d.media_offset,v=d.media_wdata;bool w=d.media_write;
  d.clk=1;d.eval();c.timeInc(1);d.clk=0;d.eval();c.timeInc(1);cycles++;now++;for(unsigned i=0;i<2;i++)steps[i]+=(d.step_pulse>>i)&1;
  if(r)pending=false;if(pending&&wait)wait--;
  if(a){need(u<2&&l<sectors(u)&&o<512,"backend request inside the image");pending=true;wait=3;requests++;reply=image[u][l*512+o];if(w)image[u][l*512+o]=v;}
 }
 void delay(unsigned n){for(unsigned i=0;i<n;i++)cycle();}
 void insert(unsigned u,unsigned t,unsigned m){
  medium[u]=m;image[u].assign(size_t(cyl_of[m])*sides_of[m]*spt_of[m]*512,0);
  for(size_t i=0;i<image[u].size();i++)image[u][i]=uint8_t(i*37+(i>>9)*13+u*101+m*7+0x5a);
  unsigned types=d.drive_type&~(3U<<(2*u)),media=d.media_type&~(7U<<(3*u));d.drive_type=types|(t<<(2*u));d.media_type=media|(m<<(3*u));
  d.media_present|=1U<<u;d.drive_installed|=1U<<u;
 }
 Lab(){d.drive_installed=0;d.media_present=0;d.write_protected=0;d.disk_changed=0;d.two_speed_spindle=0;d.dchg_enable=1;d.drive_type=0;d.media_type=0;
  image[0].assign(512,0);image[1].assign(512,0);d.cold_reset=1;d.reset=1;cycle();d.cold_reset=0;cycle();d.reset=0;cycle();}
 unsigned io(bool w,unsigned a,unsigned v=0){
  d.io_valid=1;d.io_write=w;d.io_address=a;d.io_wdata=v;d.io_rsp_ready=0;d.eval();need(d.io_ready,"I/O ready");cycle();d.io_valid=0;
  unsigned n=0;while(!d.io_rsp_valid&&n++<10)cycle();need(d.io_rsp_valid,"I/O response");
  unsigned r=d.io_rdata|(unsigned(d.io_error)<<8)|(unsigned(d.io_rdata_driven)<<16);d.io_rsp_ready=1;cycle();d.io_rsp_ready=0;return r;
 }
 void wr(unsigned v){unsigned n=0;while((d.msr&0xc0)!=0x80&&n++<200000)cycle();need(n<200000,"RQM before command byte");need((io(true,5,v)&0x100)==0,"command byte accepted");}
 unsigned rd(){unsigned n=0;while((d.msr&0xc0)!=0xc0&&n++<200000)cycle();need(n<200000,"result byte ready");return io(false,5)&255;}
 void cmd(std::initializer_list<unsigned> b){for(unsigned v:b)wr(v);cycle();}
 std::vector<unsigned> result(unsigned count=7){std::vector<unsigned> r;for(unsigned i=0;i<count;i++)r.push_back(rd());return r;}
 uint64_t irq(uint64_t limit=60000000){uint64_t start=now;while(!d.irq&&now-start<limit)cycle();need(d.irq,"interrupt");return now-start;}
 std::vector<unsigned> sense(){cmd({8});return result(2);}
 unsigned byte(bool w,unsigned v=0,bool terminal=false){
  unsigned n=0;while(!d.drq&&n++<3000000){if(d.irq&&d.state_probe==7){std::string m=phase+": result before data:";for(unsigned v:result())m+=" "+std::to_string(v);throw std::runtime_error(m);}cycle();}
  need(d.drq,"DMA request");last_wait=n;d.dma_valid=1;d.dma_write=w;d.dma_wdata=v;d.dma_rsp_ready=1;d.eval();need(d.dma_ready,"DACK accepted");cycle();d.dma_valid=0;
  unsigned r=d.dma_rdata;cycle();d.dma_rsp_ready=0;d.dma_complete=1;d.tc=terminal;cycle();d.dma_complete=0;d.tc=0;cycle();return r;
 }
 // PC AT mode bring-up as a BIOS does it: reset through the operations
 // register, wait for the interrupt, clear the four reset interrupts.
 void at_mode(unsigned oper=0x1c){
  d.reset=1;cycle();d.reset=0;cycle();need(d.mode==0&&d.control==2,"RST: Base mode pending at 250 kbit/s");
  need(!(io(true,2,0x08)&0x100),"operations register write");need(d.mode==3,"write to the operations register selects PC AT mode");
  delay(10);need(io(true,2,oper)==0,"release soft reset");if(oper&8)irq();else{delay(110000);need(!d.irq,"reset interrupt withheld without DMAEN");}
  // Resets do not clear the PCNs (only RECALIBRATE does, A/B p.24): PCN not checked here.
  for(unsigned i=0;i<4;i++){auto s=sense();need(s[0]==(0xc0|i),"reset interrupt for each drive");}
  cmd({3,0xdf,0x02});need(d.msr==0x80,"specify, DMA");
 }
 void seek(unsigned u,unsigned c,unsigned st0=0x20){cmd({15,u,c});irq();auto s=sense();need(s[0]==(st0|u)&&s[1]==c,"seek to "+std::to_string(c));}
 void recal(unsigned u,unsigned st0=0x20){cmd({7,u});irq();auto s=sense();need(s[0]==(st0|u)&&s[1]==0,"recalibrate ST0 "+std::to_string(st0)+" got "+std::to_string(s[0])+" "+std::to_string(s[1]));}
 void rw(unsigned op,unsigned u,unsigned c,unsigned h,unsigned s,unsigned eot){cmd({op,u|h<<2,c,h,s,2,eot,0x1b,0xff});}
 size_t at(unsigned u,unsigned c,unsigned h,unsigned s){return ((size_t(c)*sides_of[medium[u]]+h)*spt_of[medium[u]]+s-1)*512;}
 // Read sectors s..s+n-1 with TC on the last byte and check the data.
 std::vector<unsigned> read(unsigned u,unsigned c,unsigned h,unsigned s,unsigned n,unsigned eot,unsigned op=0x46){
  rw(op,u,c,h,s,eot);size_t base=at(u,c,h,s);
  for(unsigned i=0;i<n*512;i++)need(byte(false,0,i==n*512-1)==image[u][base+i],"sector data");
  irq();return result();
 }
 std::vector<unsigned> miss(unsigned op,unsigned u,unsigned c,unsigned h,unsigned s,uint64_t minimum){
  unsigned before=requests;rw(op,u,c,h,s,s);uint64_t t=irq();auto r=result();
  need(t+20>=minimum,"no address mark: fails after two index holes");need(requests==before&&!d.drq,"no data moved");return r;
 }
};
int main(int argc,char**argv){Verilated::commandArgs(argc,argv);try{
 const uint64_t missing=480000;
 Lab l;
 // RST: held in soft reset, IRQ and DMA not driven, 250 kbit/s. The first
 // access other than an operations register write enters Base mode.
 phase="base mode";need(l.d.mode==0&&!l.d.irq_enable&&!l.d.drq_enable&&l.d.control==2,"after RST");
 l.insert(0,T720,M720);
 unsigned m=l.io(false,4);need(l.d.mode==1&&l.d.irq_enable&&(m&0x100)==0,"MSR read enters Base mode");
 l.irq(200000);for(unsigned i=0;i<4;i++){auto s=l.sense();need(s[0]==(0xc0|i),"reset interrupts in Base mode");}
 l.cmd({4,0});need(l.result(1)[0]==0x30,"ST3: ready always, track 0, no write protect");
 l.d.write_protected=1;l.cmd({4,4});need(l.result(1)[0]==0x7c,"ST3: write protect in bits 6 and 3, head");l.d.write_protected=0;
 // Base mode selects drives from the command: no motor bits needed.
 l.cmd({3,0xdf,0x02});l.recal(0);need(l.d.drive_select==1&&l.d.motor_on==0,"Base mode decodes the unit select");
 auto r=l.read(0,0,0,1,1,9);need(r[0]==0&&r[1]==0&&r[5]==2,"Base mode read");cases++;
 // Base PIO accepts TC without DACK.
 l.cmd({3,0xdf,0x03});phase="base pio";l.rw(0x46,0,0,0,1,9);
 for(unsigned i=0;i<512;i++){unsigned n=0;while((l.d.msr&0xe0)!=0xe0&&n++<100000)l.cycle();need(n<100000,"PIO byte");l.d.tc=i==511;need((l.io(false,5)&255)==l.image[0][i],"PIO data");l.d.tc=0;}
 l.irq();r=l.result();need(r[0]==0&&r[1]==0&&r[5]==2,"Base mode PIO: TC ends the command");cases++;
 // Register decode: A0 low with WR is illegal, port 2 cannot be read.
 phase="decode";need((l.io(true,4,0x55)&0x100)!=0,"write to the status register is illegal");
 need(l.io(false,2)==0x100,"operations register is write only");
 need((l.io(false,3)&0x100)&&(l.io(false,6)&0x100),"ports 3 and 6 not decoded");cases++;

 // PC AT mode, DMA and IRQ qualified by DMAEN.
 phase="at mode";l.at_mode(0x14);
 need(l.d.irq_enable==0,"DMAEN 0: IRQ and DMA not driven");
 l.cmd({15,0,3});l.delay(1500000);need(!l.d.irq&&(l.d.msr&0x11)==0x01,"seek done, IRQ withheld without DMAEN, D0B set until SENSE INTERRUPT STATUS");
 need(l.io(true,2,0x1c)==0,"DMAEN on");need(l.d.irq&&l.d.irq_enable,"pending IRQ appears with DMAEN");auto s=l.sense();need(s[0]==0x20&&s[1]==3&&(l.d.msr&1)==0,"seek sense clears D0B");
 l.rw(0x46,0,3,0,1,9);{unsigned n=0;while(!l.d.drq&&n++<100000)l.cycle();need(l.d.drq,"DRQ with DMAEN");}
 need(l.io(true,2,0x14)==0,"DMAEN off");need(!l.d.drq&&!l.d.dma_ready,"DRQ and DACK qualified by DMAEN");need(l.io(true,2,0x1c)==0,"DMAEN on");
 for(unsigned i=0;i<512;i++)need(l.byte(false,0,i==511)==l.image[0][l.at(0,3,0,1)+i],"PC AT read");l.irq();r=l.result();need(r[0]==0&&r[1]==0,"PC AT read result");cases++;
 // PC AT mode: drive select and motor from the operations register.
 need(l.d.drive_select==1&&l.d.motor_on==1,"DS1 and MO1");need(l.io(true,2,0x2d)==0,"select B");need(l.d.drive_select==2&&l.d.motor_on==2,"DS2 and MO2");
 need(l.io(true,2,0x1e)==0,"OR1 set");need(l.d.drive_select==0,"OR1 must be 0 for DS1/DS2");
 l.rw(0x46,0,3,0,1,9);l.irq();r=l.result();need((r[0]&0xc0)==0x40&&r[1]==1,"no drive selected: no index pulses, missing address mark");
 need(l.io(true,2,0x1c)==0,"select A");cases++;
 // Soft reset keeps the data rate and the mode; RST restores 250 kbit/s.
 phase="resets";need(l.io(true,7,0)==0x0,"control register write");need(l.d.control==0,"500 kbit/s");
 need(l.io(true,2,0x18)==0&&l.io(true,2,0x1c)==0,"soft reset");need(l.d.control==0&&l.d.mode==3,"SRST keeps rate and mode");
 l.irq();for(unsigned i=0;i<4;i++)l.sense();
 l.d.reset=1;l.cycle();l.d.reset=0;l.cycle();need(l.d.control==2&&l.d.mode==0&&!l.d.irq,"RST: 250 kbit/s, Base mode pending");cases++;

 // 720K medium in a 1.44M drive at 250 kbit/s: data, timing, write.
 phase="720K";l.insert(0,T144,M720);l.at_mode();need(l.io(true,7,2)==0,"250 kbit/s");l.recal(0);
 r=l.read(0,0,0,1,2,9);need(r[1]==0&&r[5]==3,"720K read");
 need(l.last_wait>1500&&l.last_wait<1540,"250 kbit/s byte slot: "+std::to_string(l.last_wait));
 l.seek(0,79);r=l.read(0,79,1,9,1,9);need(r[1]==0&&r[3]==80&&r[5]==1,"720K last sector");
 l.rw(0x45,0,79,1,8,9);for(unsigned i=0;i<512;i++)l.byte(true,i^0xa5,i==511);l.irq();r=l.result();need(r[1]==0,"720K write");
 for(unsigned i=0;i<512;i++)need(l.image[0][l.at(0,79,1,8)+i]==uint8_t(i^0xa5),"720K write lands in the image");cases++;
 // The same medium read at 500 kbit/s: no address mark.
 phase="mismatch";need(l.io(true,7,0)==0,"500 kbit/s");r=l.miss(0x46,0,79,1,1,missing);
 need(r[0]==0x44&&r[1]==1&&r[2]==0,"wrong rate: ST1 missing address mark");
 l.cmd({0x4a,4});l.irq();r=l.result();need(r[0]==0x44&&r[1]==1,"READ ID at the wrong rate");
 need(l.io(true,7,2)==0,"250 kbit/s");r=l.miss(0x06,0,79,1,1,missing);need(r[0]==0x44&&r[1]==1,"FM read of MFM medium");
 r=l.read(0,79,1,1,1,9);need(r[1]==0,"right rate reads again");cases++;

 // 1.44M medium at 500 kbit/s.
 phase="1.44M";l.insert(0,T144,M144);l.at_mode();need(l.io(true,7,0)==0,"500 kbit/s");need(l.d.rpm==0,"RPM off at CR0=0");
 // RST does not move the head: it is still at cylinder 79, beyond 77 steps.
 l.recal(0,0x70);l.recal(0);
 r=l.read(0,0,0,1,1,18);need(r[1]==0,"1.44M read");need(l.last_wait>750&&l.last_wait<775,"500 kbit/s byte slot: "+std::to_string(l.last_wait));
 r=l.read(0,0,0,17,4,18,0xc6);need(r[1]==0&&r[3]==0&&r[4]==1&&r[5]==3,"1.44M multitrack across heads");
 // Seek timing follows the rate: SRT D is 3 ms per step at 500 kbit/s (6 at 250).
 {l.cmd({3,0xdf,0x02});l.cmd({15,0,10});uint64_t t=l.irq();s=l.sense();need(s[1]==10,"seek");// Ten pulses, the first at once: nine intervals, the first up to 1 ms short (A/B p.24).
 need(t+48000+200>=9*144000&&t<=9*144000+200,"SRT D is 3 ms per step at 500 kbit/s: "+std::to_string(t));}
 l.seek(0,79);r=l.read(0,79,1,18,1,18);need(r[1]==0&&r[3]==80,"1.44M last sector");
 l.rw(0x45,0,79,1,18,18);for(unsigned i=0;i<512;i++)l.byte(true,uint8_t(i*3),i==511);l.irq();r=l.result();need(r[1]==0,"1.44M write");
 need(l.image[0][l.image[0].size()-1]==uint8_t(511*3),"1.44M write is the last sector of the image");
 phase="format";l.seek(0,5);l.cmd({0x4d,4,2,18,0x54,0xf6});
 for(unsigned sct=1;sct<=18;sct++){unsigned id[4]={5,1,sct,2};for(unsigned f=0;f<4;f++)l.byte(true,id[f],sct==18&&f==3);}
 l.irq();r=l.result();need(r[1]==0,"format 18 sectors");for(unsigned i=0;i<18*512;i++)need(l.image[0][l.at(0,5,1,1)+i]==0xf6,"format fill");
 need(l.image[0][l.at(0,5,0,18)+511]!=0xf6&&l.image[0][l.at(0,6,0,1)]!=0xf6,"format writes one track");cases++;
 phase="1.44M mismatch";need(l.io(true,7,2)==0,"250 kbit/s");r=l.miss(0x46,0,5,1,1,missing);need(r[1]==1,"HD medium at 250 kbit/s");
 need(l.io(true,7,1)==0,"300 kbit/s");r=l.miss(0x46,0,5,1,1,missing);need(r[1]==1,"HD medium at 300 kbit/s");cases++;
 // Unreadable media.
 l.insert(0,T720,M144);need(l.io(true,7,0)==0,"500 kbit/s");r=l.miss(0x46,0,5,1,1,missing);need(r[1]==1,"HD medium in a 720K drive");
 l.insert(0,T144,MNONE);r=l.miss(0x46,0,5,1,1,missing);need(r[1]==1,"unformatted medium");
 l.d.media_present=0;l.rw(0x46,0,5,1,1,1);l.irq();r=l.result();need(r[0]==0x44&&r[1]==1,"no disk: no index pulses, missing address mark");l.d.media_present=1;cases++;

 // 77 steps: RECALIBRATE from cylinder 79 gives up two cylinders short.
 phase="recalibrate";l.insert(0,T144,M144);l.cmd({3,0xff,0x02});l.seek(0,79);
 l.recal(0,0x70);l.cmd({4,0});need((l.result(1)[0]&0x10)==0,"head not at track 0");
 l.rw(0x46,0,0,0,1,1);l.irq();r=l.result();need(r[0]==0x40&&r[1]==4&&r[2]==0x10,"head two cylinders out: wrong cylinder");
 l.cmd({0x4a,0});l.irq();r=l.result();need(r[0]==0&&r[3]==2,"READ ID sees cylinder 2");
 l.recal(0);l.cmd({4,0});need(l.result(1)[0]&0x10,"second recalibrate reaches track 0");
 r=l.read(0,0,0,1,1,1);need(r[1]==0,"read after the second recalibrate");
 l.seek(0,77);l.recal(0);r=l.read(0,0,0,1,1,1);need(r[1]==0,"77 cylinders in one recalibrate");cases++;
 // Drive B not installed: TRACK 00 never comes.
 // PC AT mode: the operations register selects the drive the command works on (A/B p.4, p.11).
 need(l.io(true,2,0x2d)==0,"select B");l.recal(1,0x70);l.cmd({4,1});need(l.result(1)[0]==0x21,"ST3 of an empty drive bay");cases++;

 // 1.2M drive: 1.2M medium at 500 kbit/s, 360K medium double-stepped at 300.
 phase="1.2M";l.insert(1,T12,M12);need(l.io(true,2,0x2d)==0&&l.io(true,7,0)==0,"drive B, 500 kbit/s");l.recal(1);
 l.seek(1,40);r=l.read(1,40,1,15,1,15);need(r[1]==0&&r[3]==41,"1.2M last sector of a cylinder");
 phase="360K in 1.2M";l.insert(1,T12,M360);need(l.io(true,7,1)==0,"300 kbit/s");need(l.d.rpm,"RPM at CR0=1");
 l.seek(1,20);r=l.read(1,10,0,1,2,9);need(r[1]==0&&r[3]==10&&r[5]==3,"double-stepped 360K read");
 need(l.last_wait>1270&&l.last_wait<1290,"300 kbit/s byte slot: "+std::to_string(l.last_wait));
 l.seek(1,21);r=l.miss(0x46,1,10,0,1,missing);need(r[1]==1,"between two tracks of a 360K medium");
 l.seek(1,10);l.rw(0x46,1,10,0,1,1);l.irq();r=l.result();need(r[1]==4&&r[2]==0x10,"single-stepped: wrong cylinder");
 need(l.io(true,7,2)==0,"250 kbit/s");l.seek(1,20);r=l.miss(0x46,1,10,0,1,missing);need(r[1]==1,"360K in a 1.2M drive at 250 kbit/s");
 // A two-speed drive slows down with RPM: 360K at 250 kbit/s.
 l.d.two_speed_spindle=1;need(l.io(true,7,1)==0,"250 kbit/s with RPM");r=l.read(1,10,0,1,1,9);need(r[1]==0,"two-speed drive at 250 kbit/s");
 need(l.last_wait>1500&&l.last_wait<1540,"two-speed byte slot is 250 kbit/s");
 need(l.io(true,7,0)==0,"500 kbit/s");l.insert(1,T12,M12);l.seek(1,0);r=l.read(1,0,0,1,1,15);need(r[1]==0,"two-speed drive at full speed for 1.2M");
 l.d.two_speed_spindle=0;cases++;
 // 360K drive, single-sided 180K medium.
 phase="360K drive";l.insert(1,T360,M180);need(l.io(true,7,2)==0,"250 kbit/s");l.seek(1,39);r=l.read(1,39,0,9,1,9);need(r[1]==0,"180K last sector");
 r=l.miss(0x46,1,39,1,1,missing);need(r[0]==0x45&&r[1]==1,"side 1 of a single-sided medium");
 // No NR on the WD37C65 (A/B p.8 Table 3): a seek past the last cylinder ends
 // with SE and PCN 40; the drive's head stops at cylinder 39.
 l.cmd({15,1,40});l.irq();s=l.sense();need(s[0]==0x21&&s[1]==40,"seek past cylinder 39 of a 360K drive");
 l.rw(0x46,1,40,0,1,1);l.irq();r=l.result();need(r[0]==0x41&&r[1]==4&&r[2]==0x10,"head at 39: wrong cylinder");
 // PCN 40 with the head at 39: SEEK 39 steps out to 38. RECALIBRATE agrees them again.
 l.seek(1,39);l.cmd({0x4a,1});l.irq();r=l.result();need(r[3]==38,"READ ID: head on cylinder 38");
 l.recal(1);l.seek(1,39);r=l.read(1,39,0,1,1,9);need(r[1]==0,"back on cylinder 39");cases++;

 // Disk change: the status of DCHG of the selected drive on bit 7 of port 7,
 // 1 while the pin is low (A/B p.3, p.4).
 phase="disk change";l.insert(0,T144,M144);l.insert(1,T360,M360);need(l.io(true,2,0x1c)==0,"select A");
 l.d.disk_changed=1;unsigned v=l.io(false,7);need((v&0xff)==0x80&&(v>>16)==0x80&&!(v&0x100),"changed: bit 7 high, only bit 7 driven");
 l.d.disk_changed=0;need((l.io(false,7)&0xff)==0x00,"not changed: bit 7 low");
 l.d.disk_changed=3;need(l.io(true,2,0x0c)==0,"no motor: no drive selected");need((l.io(false,7)&0xff)==0x00,"no drive selected: bit 7 low");
 l.d.disk_changed=2;need(l.io(true,2,0x2d)==0,"select B");need((l.io(false,7)&0xff)==0x00,"360K drive has no DCHG");
 // Only the selected drive's line counts.
 l.insert(1,T144,M144);l.d.disk_changed=1;need((l.io(false,7)&0xff)==0x00,"unselected drive ignored: A changed, B selected");
 l.d.disk_changed=2;need((l.io(false,7)&0xff)==0x80,"B changed, B selected");
 need(l.io(true,2,0x1c)==0,"select A");need((l.io(false,7)&0xff)==0x00,"unselected drive ignored: B changed, A selected");
 l.d.disk_changed=1;l.d.dchg_enable=0;v=l.io(false,7);need((v>>16)==0&&(v&0xff)==0,"DCHGEN high: bit 7 not driven");l.d.dchg_enable=1;
 l.insert(1,T360,M360);
 // A step pulse is what clears a drive's DSKCHG latch.
 l.cmd({3,0xdf,0x02});l.recal(0);{unsigned p=l.steps[0];l.cmd({7,0});l.irq();l.sense();need(l.steps[0]==p,"recalibrate at track 0 does not step");}
 {unsigned p=l.steps[0];l.cmd({15,0,1});l.irq();l.sense();need(l.steps[0]==p+1,"seek to cylinder 1 steps");}
 l.d.disk_changed=0;cases++;

 // PC AT mode, non-DMA: TC needs DACK, so the transfer runs to EOT.
 phase="at pio";need(l.io(true,7,0)==0,"500 kbit/s");l.recal(0);l.cmd({3,0xdf,0x03});l.rw(0x46,0,0,0,1,1);
 for(unsigned i=0;i<512;i++){unsigned n=0;while((l.d.msr&0xe0)!=0xe0&&n++<100000)l.cycle();need(n<100000,"PIO byte");l.d.tc=i==511;need((l.io(false,5)&255)==l.image[0][i],"PIO data");l.d.tc=0;}
 l.irq();r=l.result();need(r[0]==0x40&&r[1]==0x80,"PC AT PIO ends with end of cylinder");cases++;

 // Special mode: soft reset with MSEL 1 and both motor enables off, then a
 // control register read. Drives are selected by the command again.
 phase="special";need(l.io(true,2,0x80)==0,"MSEL, SRST");l.io(false,7);need(l.d.mode==2,"Special mode");
 need(l.io(true,2,0x8c)==0,"release");l.irq();for(unsigned i=0;i<4;i++)l.sense();l.cmd({3,0xdf,0x02});
 l.insert(1,T720,M720);need(l.io(true,7,2)==0,"250 kbit/s");l.recal(1);r=l.read(1,0,1,2,1,9);need(r[1]==0&&l.d.drive_select==2&&l.d.motor_on==0,"Special mode read on unit 1");
 need(l.io(true,2,0x84)==0,"DMAEN off");need(!l.d.irq_enable,"Special mode qualifies IRQ with DMAEN");need(l.io(true,2,0x8c)==0,"DMAEN on");
 need(l.io(true,2,0x08)==0,"MSEL 0, SRST");l.io(false,7);need(l.d.mode==3,"back to PC AT mode");cases++;

 std::cout<<"{\"passed\":true,\"cases\":"<<cases<<",\"property_checks\":"<<checks<<",\"cycles\":"<<l.now<<",\"backend_requests\":"<<l.requests<<",\"physical_hardware_validated\":false}\n";return 0;
}catch(const std::exception&e){std::cerr<<e.what()<<'\n';return 2;}}
