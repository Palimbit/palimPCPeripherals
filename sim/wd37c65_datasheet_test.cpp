// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// palim_wd37c65 against the rules of the WD37C65/A/B data sheet (A/B p.N)
// and, where that scan is unreadable, the WD37C65C one (C p.31-N): register
// decode, LDOR and LDCR, Base, Special and PC AT modes, data rates, every
// command with its status bytes, Table 28, seek and recalibrate step
// counting, parallel seeks, interrupts and their causes, invalid commands,
// DMA and non-DMA transfers, TC qualification, overrun, disk change and the
// interrupt and causes of the poll after a reset. The
// disk images, deleted marks and backend errors are made up by the test.
// Run with MISSING_MARK_CLOCKS 480000 (10 ms at 48 MHz).
#include "Vpalim_wd37c65.h"
#include "verilated.h"
#include <array>
#include <cstdint>
#include <iostream>
#include <map>
#include <set>
#include <stdexcept>
#include <string>
#include <vector>
unsigned checks=0,cases=0;std::string phase="init";
void need(bool b,const std::string&s){checks++;if(!b)throw std::runtime_error(phase+": "+s);}
std::string hex(const std::vector<unsigned>&v){std::string s;char b[8];for(unsigned x:v){snprintf(b,sizeof b," %02x",x);s+=b;}return s;}
enum{T360=0,T12=1,T720=2,T144=3};
enum{M160=0,M180=1,M320=2,M360=3,M720=4,M12=5,M144=6,MNONE=7};
const unsigned spt_of[8]={8,9,8,9,9,15,18,9},sides_of[8]={1,1,2,2,2,2,2,2},cyl_of[8]={40,40,40,40,80,80,80,80};
const uint64_t MISSING=480000;
struct Lab{
 VerilatedContext c;Vpalim_wd37c65 d{&c};
 std::array<std::vector<uint8_t>,2> image;std::array<unsigned,2> medium{};
 std::array<std::set<unsigned>,2> deleted;std::array<std::map<unsigned,unsigned>,2> errors;unsigned error_offset=0;
 bool pending=false;unsigned wait=0,reply=0,reply_error=0,requests=0,writes=0;bool reply_deleted=false;
 std::array<unsigned,2> steps{},started{};uint64_t now=0,last_drq=0;std::vector<uint64_t> drqs;unsigned irq_edges=0;
 unsigned sectors(unsigned u){return cyl_of[medium[u]]*sides_of[medium[u]]*spt_of[medium[u]];}
 void cycle(){
  d.clk=0;d.media_ready=!pending;d.media_rsp_valid=pending&&wait==0;d.media_rdata=reply;d.media_error=reply_error;d.media_deleted=reply_deleted;d.eval();
  bool a=d.media_valid&&d.media_ready,r=d.media_rsp_valid&&d.media_rsp_ready;unsigned u=d.media_unit,l=d.media_lba,o=d.media_offset,v=d.media_wdata;bool w=d.media_write,del=d.media_mark_deleted;
  bool rise=d.drq,irq_before=d.irq;
  d.clk=1;d.eval();c.timeInc(1);d.clk=0;d.eval();c.timeInc(1);now++;
  for(unsigned i=0;i<2;i++){steps[i]+=(d.step_pulse>>i)&1;started[i]+=(d.motion_started>>i)&1;}
  if(!rise&&d.drq){last_drq=now;drqs.push_back(now);}
  if(!irq_before&&d.irq)irq_edges++;
  if(r)pending=false;if(pending&&wait)wait--;
  if(a){
   need(u<2&&l<sectors(u)&&o<512,"backend request inside the image");pending=true;wait=2;requests++;
   reply=image[u][l*512+o];reply_deleted=deleted[u].count(l)>0;reply_error=errors[u].count(l)&&o>=error_offset?errors[u][l]:0;
   if(w){image[u][l*512+o]=v;writes++;if(o==0){if(del)deleted[u].insert(l);else deleted[u].erase(l);}}
  }
 }
 void delay(uint64_t n){for(uint64_t i=0;i<n;i++)cycle();}
 void insert(unsigned u,unsigned t,unsigned m){
  medium[u]=m;image[u].assign(size_t(cyl_of[m])*sides_of[m]*spt_of[m]*512,0);deleted[u].clear();errors[u].clear();
  for(size_t i=0;i<image[u].size();i++)image[u][i]=uint8_t(i*37+(i>>9)*13+u*101+m*7+0x5a);
  unsigned types=d.drive_type&~(3U<<(2*u)),media=d.media_type&~(7U<<(3*u));d.drive_type=types|(t<<(2*u));d.media_type=media|(m<<(3*u));
  d.media_present|=1U<<u;d.drive_installed|=1U<<u;
 }
 Lab(){d.drive_installed=0;d.media_present=0;d.write_protected=0;d.disk_changed=0;d.two_speed_spindle=0;d.dchg_enable=1;d.drive_type=0;d.media_type=0;
  image[0].assign(512,0);image[1].assign(512,0);d.cold_reset=1;d.reset=1;cycle();d.cold_reset=0;cycle();d.reset=0;cycle();}
 // Returns data | error<<8 | driven<<16.
 unsigned io(bool w,unsigned a,unsigned v=0){
  d.io_valid=1;d.io_write=w;d.io_address=a;d.io_wdata=v;d.io_rsp_ready=0;d.eval();need(d.io_ready,"I/O ready");cycle();d.io_valid=0;
  unsigned n=0;while(!d.io_rsp_valid&&n++<10)cycle();need(d.io_rsp_valid,"I/O response");
  unsigned r=d.io_rdata|(unsigned(d.io_error)<<8)|(unsigned(d.io_rdata_driven)<<16);d.io_rsp_ready=1;cycle();d.io_rsp_ready=0;return r;
 }
 void wr(unsigned v){unsigned n=0;while((d.msr&0xc0)!=0x80&&n++<400000)cycle();need(n<400000,"RQM before command byte");need((io(true,5,v)&0x100)==0,"command byte accepted");}
 unsigned rd(){unsigned n=0;while((d.msr&0xc0)!=0xc0&&n++<400000)cycle();need(n<400000,"result byte ready");return io(false,5)&255;}
 void cmd(std::initializer_list<unsigned> b){for(unsigned v:b)wr(v);cycle();}
 std::vector<unsigned> result(unsigned count=7){std::vector<unsigned> r;for(unsigned i=0;i<count;i++)r.push_back(rd());return r;}
 uint64_t irq(uint64_t limit=80000000){uint64_t start=now;while(!d.irq&&now-start<limit)cycle();need(d.irq,"interrupt");return now-start;}
 std::vector<unsigned> sense(){cmd({8});unsigned a=rd();if(a==0x80)return {a};return {a,rd()};}
 void wait_drq(){unsigned n=0;while(!d.drq&&n++<4000000){if(d.irq&&d.state_probe==7){std::string m=phase+": result before data:"+hex(result());throw std::runtime_error(m);}cycle();}need(d.drq,"DMA request");}
 unsigned byte(bool w,unsigned v=0,bool terminal=false){
  wait_drq();d.dma_valid=1;d.dma_write=w;d.dma_wdata=v;d.dma_rsp_ready=1;d.eval();need(d.dma_ready,"DACK accepted");cycle();d.dma_valid=0;
  unsigned r=d.dma_rdata|(unsigned(d.dma_error)<<8);cycle();d.dma_rsp_ready=0;d.dma_complete=1;d.tc=terminal;cycle();d.dma_complete=0;d.tc=0;cycle();return r;
 }
 // Non-DMA byte: wait for RQM with EXM, then the data register.
 unsigned pio(bool w,unsigned v=0,bool terminal=false){
  unsigned n=0;while((d.msr&0xa0)!=0xa0&&n++<400000)cycle();need(n<400000,"non-DMA byte request");
  need(d.irq,"non-DMA byte interrupt");need(((d.msr>>6)&1)==!w,"DIO gives the direction");
  d.tc=terminal;unsigned r=io(w,5,v);d.tc=0;need(!(r&0x100),"non-DMA byte accepted");return r&255;
 }
 void bring_up(unsigned oper=0x1c,unsigned rate=0){
  d.reset=1;cycle();d.reset=0;cycle();
  need(!(io(true,2,0x08)&0x100),"operations register");delay(10);need(io(true,2,oper)==0,"release soft reset");
  need(io(true,7,rate)==0,"control register");irq();for(unsigned i=0;i<4;i++){auto s=sense();need(s[0]==(0xc0|i),"reset interrupt causes");}
  cmd({3,0xff,0x02});
 }
 std::vector<unsigned> seek(unsigned u,unsigned cyl,unsigned st0=0x20){cmd({15,u,cyl});irq();auto s=sense();need(s.size()==2&&s[0]==(st0|(u&7))&&s[1]==cyl,"seek to "+std::to_string(cyl)+":"+hex(s));return s;}
 std::vector<unsigned> recal(unsigned u,unsigned st0=0x20){cmd({7,u});irq();auto s=sense();need(s.size()==2&&s[0]==(st0|(u&7))&&s[1]==0,"recalibrate ST0"+hex(s));return s;}
 void rw(unsigned op,unsigned u,unsigned cy,unsigned h,unsigned s,unsigned eot,unsigned n=2,unsigned last=0xff){cmd({op,u|h<<2,cy,h,s,n,eot,0x1b,last});}
 size_t at(unsigned u,unsigned cy,unsigned h,unsigned s){return ((size_t(cy)*sides_of[medium[u]]+h)*spt_of[medium[u]]+s-1)*512;}
 unsigned lba(unsigned u,unsigned cy,unsigned h,unsigned s){return unsigned(at(u,cy,h,s)/512);}
 // Read n bytes by DMA, TC on the last one, and check them against the image.
 void dma_read(unsigned u,size_t base,unsigned n,bool terminal=true){for(unsigned i=0;i<n;i++)need((byte(false,0,terminal&&i==n-1)&255)==image[u][base+i],"sector data");}
 std::vector<unsigned> read(unsigned op,unsigned u,unsigned cy,unsigned h,unsigned s,unsigned n,unsigned eot){rw(op,u,cy,h,s,eot);dma_read(u,at(u,cy,h,s),n*512);irq();return result();}
 std::vector<unsigned> read_id(unsigned u,unsigned h=0){cmd({0x4a,u|h<<2});irq();return result();}
};
int main(int argc,char**argv){Verilated::commandArgs(argc,argv);try{
 Lab l;std::vector<unsigned> r,s;

 // ------------------------------------------------ registers and RST
 phase="RST";
 // RST: held in soft reset, IRQ and DMA not driven, 250 kbit/s (A/B p.11, p.12).
 need(l.d.mode==0&&l.d.msr==0&&!l.d.irq_enable&&!l.d.drq_enable&&l.d.control==2&&l.d.drive_select==0,"after RST");
 // The first chip access is consumed by the soft reset: a command byte is
 // ignored and Base mode starts (A/B p.11).
 need(l.io(true,5,0x08)==0xff0000,"first access during soft reset");need(l.d.mode==1&&l.d.irq_enable,"first access starts Base mode");
 l.delay(100);need((l.d.msr&0xd0)==0x80,"Base mode idle");
 // Reset interrupt: one cause per drive, IC 11 (A/B p.12, p.24 Table 31).
 l.irq(200000);for(unsigned i=0;i<4;i++){s=l.sense();need(s.size()==2&&s[0]==(0xc0|i)&&s[1]==0,"reset causes C0-C3:"+hex(s));}
 need(!l.d.irq,"no cause left");s=l.sense();need(s.size()==1&&s[0]==0x80,"SENSE INTERRUPT STATUS without a cause is invalid");
 phase="decode";
 // Table 7 (A/B p.10): A0 = 0 with WR is illegal; LDOR is write only; the
 // board decodes nothing at 0, 1, 3 and 6.
 need(l.io(true,4,0x55)==0xff0100,"write to the status register is illegal");
 need(l.io(false,2)==0x100,"operations register is write only");
 for(unsigned a:{0u,1u,3u,6u})need(l.io(false,a)==0x100&&l.io(true,a,0)==0x100,"port "+std::to_string(a)+" not decoded");
 // LDCR latches the two LSBs (A/B p.7).
 need(l.io(true,7,0xfe)==0&&l.d.control==2&&l.io(true,7,0xfd)==0&&l.d.control==1,"control register keeps two bits");
 // Reading the data register outside a result or non-DMA transfer.
 need((l.io(false,5)&0x100)!=0,"data register not readable while idle");
 cases++;

 // ------------------------------------------------------------- modes
 phase="modes";l.insert(0,T144,M144);l.insert(1,T720,M720);
 // Base mode: drives selected by the command unit, 1 of 4 (A/B p.4).
 need(l.io(true,7,0)==0,"500 kbit/s");l.cmd({3,0xff,0x02});
 for(unsigned u=0;u<4;u++){l.cmd({4,u});r=l.result(1);need(l.d.drive_select==(1u<<u)&&l.d.motor_on==0,"Base mode decodes unit "+std::to_string(u));
  need((r[0]&0x23)==(0x20|u),"ST3 ready and unit");}
 need(l.d.rpm==0,"no RPM outside PC AT mode");
 // Writing LDOR in Base mode selects PC AT mode (A/B p.11).
 need(l.io(true,2,0x1c)==0&&l.d.mode==3,"LDOR write: PC AT mode");
 need(l.d.drive_select==1&&l.d.motor_on==1,"DS1 and MO1 from DSEL and MOEN1");
 need(l.io(true,2,0x2d)==0&&l.d.drive_select==2&&l.d.motor_on==2,"DS2 and MO2");
 need(l.io(true,2,0x3c)==0&&l.d.drive_select==1&&l.d.motor_on==3,"both motors, DSEL 0");
 need(l.io(true,2,0x0c)==0&&l.d.drive_select==0,"no motor enable: no drive selected");
 need(l.io(true,2,0x1e)==0&&l.d.drive_select==0,"OR1 must be 0 for DS1/DS2 (A/B p.11)");
 need(l.io(true,7,1)==0&&l.d.rpm&&l.io(true,7,3)==0&&l.d.rpm&&l.io(true,7,2)==0&&!l.d.rpm,"RPM active with CR0 = 1 in PC AT mode");
 // DMAEN qualifies IRQ, DMA and DACK (A/B p.2, p.11).
 need(l.io(true,2,0x14)==0&&!l.d.irq_enable&&!l.d.drq_enable,"DMAEN 0: IRQ and DMA not driven");
 // A soft reset with MSEL 1 and both motor enables off, then a control
 // register read: Special mode (A/B p.11, C p.31-20).
 need(l.io(true,2,0x90)==0,"SRST, MOEN1 on");l.io(false,7);need(l.d.mode==3,"a motor enable blocks the mode switch");
 need(l.io(true,2,0x80)==0,"SRST, MSEL");l.io(false,7);need(l.d.mode==2,"Special mode");
 need(l.io(true,2,0x8c)==0,"release");l.irq();for(unsigned i=0;i<4;i++)l.sense();
 l.cmd({4,1});l.result(1);need(l.d.drive_select==2&&l.d.motor_on==0,"Special mode: DS from the command");
 l.cmd({4,3});l.result(1);need(l.d.drive_select==8,"Special mode: DS4");
 need(l.io(true,2,0x84)==0&&!l.d.irq_enable,"Special mode qualifies IRQ with DMAEN");
 // SRST in Special mode keeps the mode and the data rate (A/B p.12).
 need(l.io(true,7,1)==0,"300 kbit/s");need(l.io(true,2,0x88)==0&&l.io(true,2,0x8c)==0,"soft reset");need(l.d.mode==2&&l.d.control==1,"SRST keeps mode and rate");
 l.irq();for(unsigned i=0;i<4;i++)l.sense();
 // Back to PC AT mode with MSEL 0 (A/B p.11).
 need(l.io(true,2,0x08)==0,"SRST, MSEL 0");l.io(false,7);need(l.d.mode==3,"PC AT mode again");
 need(l.io(true,2,0x1c)==0,"release");l.irq();for(unsigned i=0;i<4;i++)l.sense();
 // RST: Base mode pending, 250 kbit/s (A/B p.12).
 l.d.reset=1;l.cycle();l.d.reset=0;l.cycle();need(l.d.mode==0&&l.d.control==2&&!l.d.irq,"RST");
 cases++;

 // -------------------------------------------- interrupt qualification
 phase="DMAEN";l.bring_up(0x1c,0);
 need(l.io(true,2,0x14)==0,"DMAEN off");l.cmd({15,0,3});l.delay(400000);need(!l.d.irq&&(l.d.msr&1),"seek ended: IRQ withheld, D0B set");
 need(l.io(true,2,0x1c)==0&&l.d.irq,"pending IRQ appears with DMAEN");s=l.sense();need(s[0]==0x20&&s[1]==3&&!(l.d.msr&1),"seek cause; D0B cleared by SENSE INTERRUPT STATUS (A/B p.24)");
 l.rw(0x46,0,3,0,1,18);l.wait_drq();need(l.io(true,2,0x14)==0,"DMAEN off");need(!l.d.drq&&!l.d.dma_ready,"DRQ and DACK qualified by DMAEN");
 need(l.io(true,2,0x1c)==0,"DMAEN on");l.dma_read(0,l.at(0,3,0,1),512);l.irq();r=l.result();need(r[0]==0&&r[1]==0&&r[5]==2,"read after DMAEN gating");
 cases++;

 // ------------------------------------------------------ data rates
 phase="rates";
 // Byte time: 8 bits at the data rate between DRQs (A/B p.13 Table 9):
 // 16 us at 500, 26.67 at 300, 32 at 250 kbit/s; 48 MHz clock.
 struct{unsigned cr,type,medium,clocks;}rt[]={{0,T144,M144,768},{1,T12,M360,1280},{2,T720,M720,1536}};
 for(auto&k:rt){
  l.insert(0,k.type,k.medium);need(l.io(true,7,k.cr)==0,"rate");l.recal(0);
  l.rw(0x46,0,0,0,1,1);l.drqs.clear();l.dma_read(0,l.at(0,0,0,1),512);l.irq();r=l.result();need(r[0]==0&&r[1]==0,"rate read");
  unsigned lo=~0u,hi=0;for(size_t i=1;i<l.drqs.size();i++){unsigned v=unsigned(l.drqs[i]-l.drqs[i-1]);lo=std::min(lo,v);hi=std::max(hi,v);}
  need(l.drqs.size()==512&&lo==k.clocks&&hi==k.clocks,"byte time "+std::to_string(lo)+".."+std::to_string(hi)+" for "+std::to_string(k.clocks));
 }
 // CR 01 with the DRV pin low: 250 kbit/s, the 16 MHz clock (A/B p.3, p.7).
 l.insert(0,T12,M360);l.d.two_speed_spindle=1;need(l.io(true,7,1)==0,"CR 01, two-speed");l.recal(0);
 l.rw(0x46,0,0,0,1,1);l.drqs.clear();l.dma_read(0,l.at(0,0,0,1),512);l.irq();l.result();need(l.drqs[2]-l.drqs[1]==1536,"two-speed drive at 250 kbit/s");
 l.d.two_speed_spindle=0;
 // CR 11 is 125 kbit/s FM: an MFM command finds no address mark.
 l.insert(0,T720,M720);need(l.io(true,7,3)==0,"125 kbit/s FM");l.rw(0x46,0,0,0,1,1);{uint64_t t=l.irq();r=l.result();need(r[0]==0x40&&r[1]==1&&t+20>=MISSING,"125 kbit/s: missing address mark");}
 // An FM command on an MFM medium at its own rate: no address mark.
 need(l.io(true,7,2)==0,"250 kbit/s");l.rw(0x06,0,0,0,1,1);l.irq();r=l.result();need(r[0]==0x40&&r[1]==1,"FM command on MFM medium");
 cases++;

 // ------------------------------------------- SPECIFY, SENSE DRIVE STATUS
 phase="ST3";l.insert(0,T144,M144);l.bring_up(0x1c,0);l.recal(0);
 // ST3 (A/B p.10 Table 6): bit 7 0, WP in 6 and 3, RY 1, T0, HS, US.
 l.cmd({4,0});need(l.result(1)[0]==0x30,"ST3 at track 0");
 l.d.write_protected=1;l.cmd({4,6});need(l.result(1)[0]==0x7e,"ST3 write protected, head 1, unit 2: PC AT mode reads DS1");l.d.write_protected=0;
 l.seek(0,1);l.cmd({4,0});need(l.result(1)[0]==0x20,"ST3 off track 0");
 // Drive B empty: no TRACK 00, no write protect.
 l.d.drive_installed=1;need(l.io(true,2,0x2d)==0,"select B");l.cmd({4,1});need(l.result(1)[0]==0x21,"ST3 of an empty bay");need(l.io(true,2,0x1c)==0,"select A");
 cases++;

 // ---------------------------------------- SEEK, RECALIBRATE, step count
 phase="seek";l.recal(0);
 {unsigned p0=l.steps[0],m0=l.started[0];l.seek(0,40);need(l.steps[0]==p0+1&&l.started[0]==m0+1,"one step pulse report per command");}
 r=l.read_id(0);need(r[0]==0&&r[3]==40&&r[5]==1&&r[6]==2,"READ ID: head on cylinder 40");
 l.seek(0,37);r=l.read_id(0,1);need(r[0]==4&&r[3]==37&&r[4]==1,"seek out by 3, READ ID on head 1");
 // SRT: (16 - SRT) ms per step at 16 MHz; the first interval up to 1 ms
 // short (A/B p.24, p.25). SRT A: 6 ms, at 500 kbit/s 288000 clocks.
 l.cmd({3,0xaf,0x02});{l.cmd({15,0,42});uint64_t t=l.irq();s=l.sense();need(s[1]==42,"seek 5");need(t<=4*288000+40&&t+48000+40>=4*288000,"SRT A: 6 ms per step: "+std::to_string(t));}
 l.cmd({3,0xff,0x02});
 // A seek to the present cylinder issues no step pulse and ends at once.
 {unsigned p0=l.steps[0];uint64_t t0=l.now;l.seek(0,42);need(l.steps[0]==p0&&l.now-t0<20000,"seek to PCN: no step");}
 // Parallel seeks (A/B p.24): units 0 and 2 at once; both busy bits.
 l.cmd({15,0,60});l.cmd({15,2,10});need((l.d.msr&0x05)==0x05&&(l.d.msr&0x10)==0,"D0B and D2B set, FDC not busy during the seeks");
 // A command other than SEEK, RECALIBRATE, SENSE INTERRUPT STATUS while
 // stepping is invalid (A/B p.8, p.24).
 l.cmd({4});need((l.d.msr&0xd0)==0xd0,"SENSE DRIVE STATUS while stepping is invalid: result phase");r=l.result(1);need(r[0]==0x80,"SENSE DRIVE STATUS while stepping is invalid");
 l.irq();l.delay(1200000);
 s=l.sense();need(s[0]==0x20&&s[1]==60&&(l.d.msr&0x0f)==0x04,"SENSE INTERRUPT STATUS: the lowest unit with a cause first:"+hex(s));
 // Not sensing after a seek interrupt: the next command is invalid (A/B p.25).
 l.cmd({4});need((l.d.msr&0xd0)==0xd0,"SENSE INTERRUPT STATUS required after a seek interrupt: result phase");r=l.result(1);need(r[0]==0x80,"SENSE INTERRUPT STATUS required after a seek interrupt");
 need(l.d.msr&4,"D2B still set");s=l.sense();need(s[0]==0x22&&s[1]==10&&!(l.d.msr&0x0f),"unit 2 cause; busy bits clear:"+hex(s));
 need(!l.d.irq,"no cause left");
 // RECALIBRATE: PCN cleared, step out until TRACK 00; the B stops after 77
 // pulses with SE and EC, IC 01 (A/B p.2, p.19, p.24).
 l.seek(0,79);l.recal(0,0x70);r=l.read_id(0);need(r[3]==2,"77 steps from 79: head at 2");
 l.cmd({4,0});need((l.result(1)[0]&0x10)==0,"not at track 0");
 l.recal(0);r=l.read_id(0);need(r[3]==0,"second recalibrate");
 {unsigned p0=l.steps[0];l.recal(0);need(l.steps[0]==p0,"recalibrate at track 0: no step pulse");}
 l.seek(0,77);l.recal(0);r=l.read_id(0);need(r[3]==0,"77 cylinders in one recalibrate");
 // No drive selected: TRACK 00 never comes.
 need(l.io(true,2,0x0c)==0,"no drive selected");l.recal(1,0x70);need(l.io(true,2,0x1c)==0,"select A");
 // Resets keep the PCNs; only RECALIBRATE clears them (A/B p.24).
 l.seek(0,30);need(l.io(true,2,0x18)==0&&l.io(true,2,0x1c)==0,"soft reset");l.irq();
 for(unsigned i=0;i<4;i++){s=l.sense();need(s[0]==(0xc0|i)&&s[1]==(i==0?30u:i==1?0u:i==2?10u:0u),"reset cause keeps PCN:"+hex(s));}
 r=l.read_id(0);need(r[3]==30,"the head did not move");
 // A seek beyond the drive's last cylinder: SE, PCN = NCN, no NR (A/B p.8).
 l.seek(0,85);r=l.read_id(0);need(r[3]==79,"head stops at 79");l.recal(0,0x70);l.recal(0);
 cases++;

 // --------------------------------------------------------- READ DATA
 phase="read";l.insert(0,T144,M144);l.recal(0);l.seek(0,5);
 // Table 28 (A/B p.21; C p.31-36): C, H, R, N after TC on the last byte.
 r=l.read(0x46,0,5,0,3,2,18);need(r[0]==0&&r[1]==0&&r[2]==0&&r[3]==5&&r[4]==0&&r[5]==5&&r[6]==2,"MT 0, less than EOT: R+1"+hex(r));
 r=l.read(0x46,0,5,0,17,2,18);need(r[0]==0&&r[3]==6&&r[4]==0&&r[5]==1,"MT 0, equal to EOT: C+1, R 1"+hex(r));
 r=l.read(0xc6,0,5,0,17,2,18);need(r[0]==0&&r[3]==5&&r[4]==1&&r[5]==1,"MT 1, head 0, EOT: H complemented, R 1"+hex(r));
 {l.rw(0xc6,0,5,0,18,18);l.dma_read(0,l.at(0,5,0,18),512,false);l.dma_read(0,l.at(0,5,1,1),512);l.irq();r=l.result();
  need(r[0]==4&&r[3]==5&&r[4]==1&&r[5]==2,"MT: sector 1 of side 1 follows the last of side 0"+hex(r));}
 r=l.read(0xc6,0,5,1,18,1,18);need(r[0]==4&&r[3]==6&&r[4]==0&&r[5]==1,"MT 1, head 1, EOT: C+1, H complemented"+hex(r));
 // No TC: the transfer goes past EOT, end of cylinder (A/B p.9 Table 4).
 {l.rw(0x46,0,5,0,18,18);l.dma_read(0,l.at(0,5,0,18),511,false);l.byte(false);l.irq();r=l.result();need(r[0]==0x40&&r[1]==0x80&&r[3]==6&&r[5]==1,"EN without TC"+hex(r));}
 // TC mid-sector: the sector is read to its end, then the command ends.
 {l.rw(0x46,0,5,0,1,18);l.dma_read(0,l.at(0,5,0,1),100);uint64_t t=l.irq();r=l.result();
  need(r[0]==0&&r[5]==2&&t>=410*768,"TC mid-sector: the rest of the sector passes first"+hex(r));}
 // TC mid-sector: the FDC goes on reading the sector and checks its CRC
 // (A/B p.21): all 512 bytes are read from the medium, and a data CRC error
 // in the part after TC ends the command with DE and DD.
 {unsigned before=l.requests;l.rw(0x46,0,5,0,1,18);l.dma_read(0,l.at(0,5,0,1),100);l.irq();r=l.result();
  need(r[0]==0&&r[5]==2&&l.requests-before==512,"TC mid-sector: the whole sector is read from the medium"+hex(r)+" requests "+std::to_string(l.requests-before));}
 {l.errors[0][l.lba(0,5,0,1)]=4;l.error_offset=300;l.rw(0x46,0,5,0,1,18);l.dma_read(0,l.at(0,5,0,1),100);l.irq();r=l.result();
  l.errors[0].erase(l.lba(0,5,0,1));l.error_offset=0;
  need(r[0]==0x40&&r[1]==0x20&&r[2]==0x20,"TC mid-sector: a data CRC error after TC is reported"+hex(r));}
 // No matching sector: ND after two index holes; WC when C differs (A/B p.9).
 {l.rw(0x46,0,5,0,19,19);uint64_t t=l.irq();r=l.result();need(r[0]==0x40&&r[1]==4&&r[2]==0&&t+20>=MISSING,"sector 19: no data"+hex(r));}
 {l.rw(0x46,0,6,0,1,1);l.irq();r=l.result();need(r[0]==0x40&&r[1]==4&&r[2]==0x10,"wrong cylinder: ND and WC"+hex(r));}
 {l.cmd({0x46,0,5,1,1,2,1,0x1b,0xff});l.irq();r=l.result();need(r[0]==0x40&&r[1]==4&&r[2]==0,"H differs from the head: ND"+hex(r));}
 {l.rw(0x46,0,5,0,1,1,3);l.irq();r=l.result();need(r[0]==0x40&&r[1]==4,"N differs: ND"+hex(r));}
 // Backend errors (the backend contract): ND, ID CRC (DE), data CRC (DE, DD).
 l.errors[0][l.lba(0,5,0,2)]=1;l.errors[0][l.lba(0,5,0,3)]=2;l.errors[0][l.lba(0,5,0,4)]=4;
 l.rw(0x46,0,5,0,2,2);l.irq();r=l.result();need(r[0]==0x40&&r[1]==4&&r[2]==0,"backend: not found"+hex(r));
 l.rw(0x46,0,5,0,3,3);l.irq();r=l.result();need(r[0]==0x40&&r[1]==0x20&&r[2]==0,"backend: ID CRC"+hex(r));
 l.rw(0x46,0,5,0,4,4);l.irq();r=l.result();need(r[0]==0x40&&r[1]==0x20&&r[2]==0x20,"backend: data CRC"+hex(r));
 cases++;

 // ------------------------------------------- deleted marks, SK, CM
 phase="deleted";l.errors[0].clear();l.deleted[0].insert(l.lba(0,5,0,7));
 // READ DATA without SK on a deleted sector: read it, CM, end (A/B p.21).
 {l.rw(0x46,0,5,0,6,9);l.dma_read(0,l.at(0,5,0,6),1024,false);l.irq();r=l.result();need(r[0]==0x40&&r[2]==0x40&&r[5]==7,"READ DATA: CM after the deleted sector"+hex(r));}
 {l.rw(0x46,0,5,0,7,7);l.dma_read(0,l.at(0,5,0,7),512);l.irq();r=l.result();need(r[0]==0x40&&r[2]==0x40&&r[5]==7,"READ DATA: CM also with TC on the deleted sector"+hex(r));}
 // With SK the deleted sector is skipped (A/B p.21).
 {l.rw(0x66,0,5,0,6,9);l.dma_read(0,l.at(0,5,0,6),512,false);l.dma_read(0,l.at(0,5,0,8),512);l.irq();r=l.result();need(r[0]==0&&r[2]==0&&r[5]==9,"SK skips the deleted sector"+hex(r));}
 // READ DELETED DATA: the inverse (A/B p.22).
 {l.rw(0x4c,0,5,0,7,7);l.dma_read(0,l.at(0,5,0,7),512);l.irq();r=l.result();need(r[0]==0&&r[2]==0,"READ DELETED DATA of a deleted sector"+hex(r));}
 {l.rw(0x4c,0,5,0,7,8);l.dma_read(0,l.at(0,5,0,7),1024,false);l.irq();r=l.result();need(r[0]==0x40&&r[2]==0x40&&r[5]==8,"READ DELETED DATA: CM on a normal sector"+hex(r));}
 {l.rw(0x6c,0,5,0,6,7);l.dma_read(0,l.at(0,5,0,7),512);l.irq();r=l.result();need(r[0]==0&&r[3]==6&&r[5]==1,"READ DELETED DATA with SK skips sector 6; TC on EOT"+hex(r));}
 cases++;

 // ------------------------------------------------------------ writes
 phase="write";
 // WRITE DELETED DATA writes the deleted mark (A/B p.22).
 l.rw(0x49,0,5,0,10,10);for(unsigned i=0;i<512;i++)l.byte(true,i^0x3c,i==511);l.irq();r=l.result();
 need(r[0]==0&&r[3]==6&&r[5]==1&&l.deleted[0].count(l.lba(0,5,0,10)),"WRITE DELETED DATA"+hex(r));
 for(unsigned i=0;i<512;i++)need(l.image[0][l.at(0,5,0,10)+i]==uint8_t(i^0x3c),"deleted sector data");
 l.rw(0x45,0,5,0,10,11);for(unsigned i=0;i<1024;i++)l.byte(true,uint8_t(i*7),i==1023);l.irq();r=l.result();
 need(r[0]==0&&r[3]==6&&r[5]==1&&!l.deleted[0].count(l.lba(0,5,0,10)),"WRITE DATA, two sectors, normal mark"+hex(r));
 for(unsigned i=0;i<1024;i++)need(l.image[0][l.at(0,5,0,10)+i]==uint8_t(i*7),"written data");
 // TC mid-sector: the rest of the sector is filled with zeros (A/B p.21).
 l.rw(0x45,0,5,0,12,18);for(unsigned i=0;i<10;i++)l.byte(true,0xaa,i==9);l.irq();r=l.result();need(r[0]==0&&r[5]==13,"TC mid-sector write"+hex(r));
 for(unsigned i=0;i<512;i++)need(l.image[0][l.at(0,5,0,12)+i]==(i<10?0xaa:0),"zero fill after TC");
 need(l.image[0][l.at(0,5,0,13)]!=0,"next sector untouched");
 // Write protect: NW (A/B p.9).
 l.d.write_protected=1;{unsigned w0=l.writes;l.rw(0x45,0,5,0,1,1);l.irq();r=l.result();need(r[0]==0x40&&r[1]==2&&l.writes==w0,"NW"+hex(r));}
 l.cmd({0x4d,0,2,18,0x54,0xf6});l.irq();r=l.result();need(r[0]==0x40&&r[1]==2,"FORMAT on a protected disk: NW");l.d.write_protected=0;
 // Overrun: a write byte not given in time (A/B p.22).
 l.rw(0x45,0,5,0,1,1);l.byte(true,1);{l.irq();r=l.result();need(r[0]==0x40&&r[1]==0x10,"write overrun"+hex(r));}
 cases++;

 // -------------------------------------------------- READ A TRACK, READ ID
 phase="read track";
 // From the index: every sector in order, ID compared with the ID register
 // (ND when it differs), ends after EOT sectors (A/B p.22).
 {l.rw(0x42,0,5,0,1,3);l.dma_read(0,l.at(0,5,0,1),1536);l.irq();r=l.result();need(r[0]==0&&r[1]==0,"READ A TRACK of 3 sectors"+hex(r));}
 {l.rw(0x42,0,5,0,4,2);l.dma_read(0,l.at(0,5,0,1),1024);l.irq();r=l.result();need(r[0]==0x40&&r[1]==4,"READ A TRACK starts at the index; ND for the IDs that differ"+hex(r));}
 // It goes on after a CRC error and flags it.
 l.errors[0].clear();l.errors[0][l.lba(0,5,0,2)]=4;
 {l.rw(0x42,0,5,0,1,3);l.dma_read(0,l.at(0,5,0,1),1536);l.irq();r=l.result();need(r[0]==0x40&&r[1]==0x20&&r[2]==0x20,"READ A TRACK flags a data CRC error"+hex(r));}
 l.errors[0].clear();
 r=l.read_id(0,1);need(r[0]==4&&r[3]==5&&r[4]==1&&r[5]==1&&r[6]==2,"READ ID"+hex(r));
 l.insert(0,T144,MNONE);r=l.read_id(0);need(r[0]==0x40&&r[1]==1,"READ ID on an unformatted medium: MA");
 cases++;

 // ------------------------------------------------------------ FORMAT
 phase="format";l.insert(0,T144,M144);l.recal(0);l.seek(0,7);
 // Four DMA requests per sector for C, H, R, N; data field filled with D (A/B p.22).
 l.cmd({0x4d,4,2,18,0x54,0xe5});
 for(unsigned sct=1;sct<=18;sct++){unsigned id[4]={7,1,19-sct,2};for(unsigned f=0;f<4;f++)l.byte(true,id[f],sct==18&&f==3);}
 l.irq();r=l.result();need(r[0]==4&&r[1]==0,"FORMAT of 18 sectors in reverse order"+hex(r));
 for(unsigned i=0;i<18*512;i++)need(l.image[0][l.at(0,7,1,1)+i]==0xe5,"format fill");
 need(l.image[0][l.at(0,7,0,18)+511]!=0xe5&&l.image[0][l.at(0,8,0,1)]!=0xe5,"one track formatted");
 // An ID the image cannot hold: the module stops with ND (image limit).
 l.cmd({0x4d,0,2,18,0x54,0xe5});for(unsigned f:{8u,0u,1u,2u})l.byte(true,f);l.irq();r=l.result();need(r[0]==0x40&&r[1]==4,"FORMAT ID of another cylinder"+hex(r));
 cases++;

 // -------------------------------------------------------------- SCAN
 phase="scan";l.insert(0,T144,M144);l.recal(0);
 // Sector 3 holds the data the host gives; sector 4 a byte below it,
 // sector 5 a byte above. FF on either side always matches (A/B p.23).
 auto put=[&](unsigned sct,int delta){size_t b=l.at(0,0,0,sct);for(unsigned i=0;i<512;i++)l.image[0][b+i]=uint8_t(0x40+(i&0x3f));if(delta)l.image[0][b+100]=uint8_t(0x40+(100&0x3f)+delta);};
 put(3,0);put(4,-1);put(5,1);l.image[0][l.at(0,0,0,3)+7]=0xff;
 auto scan=[&](unsigned op,unsigned sct,unsigned eot,unsigned stp){l.rw(op,0,0,0,sct,eot,2,stp);
  for(unsigned n=0;;n++){unsigned k=0;while(!l.d.drq&&!(l.d.irq&&l.d.state_probe==7)&&k++<4000000)l.cycle();if(!l.d.drq)break;l.byte(true,n%512==9?0xff:uint8_t(0x40+((n%512)&0x3f)));}
  l.irq();return l.result();};
 r=scan(0x51,3,3,1);need(r[0]==0&&r[2]==0x08&&r[3]==1&&r[5]==1,"SCAN EQUAL hit: SH"+hex(r));
 r=scan(0x51,4,5,1);need(r[0]==0&&r[2]==0x04,"SCAN EQUAL not satisfied by EOT: SN"+hex(r));
 r=scan(0x59,4,4,1);need(r[0]==0&&r[2]==0,"SCAN LOW OR EQUAL: disk below the host, satisfied, no SH"+hex(r));
 r=scan(0x59,5,5,1);need(r[0]==0&&r[2]==0x04,"SCAN LOW OR EQUAL: disk above, SN"+hex(r));
 r=scan(0x5d,5,5,1);need(r[0]==0&&r[2]==0,"SCAN HIGH OR EQUAL: disk above, satisfied"+hex(r));
 r=scan(0x5d,4,5,1);need(r[0]==0&&r[2]==0&&r[3]==1&&r[5]==1,"SCAN HIGH OR EQUAL: sector 4 no, sector 5 yes (EOT)"+hex(r));
 // STP 2 (A/B p.23): R + STP each sector; a sector beyond the track is not
 // found and the command ends abnormally.
 r=scan(0x51,15,18,2);need(r[0]==0x40&&r[1]==4,"STP 2 from 15 with EOT 18: 15, 17, then 19 not found"+hex(r));
 r=scan(0x51,15,17,2);need(r[0]==0&&r[2]==0x04,"STP 2 from 15 with EOT 17: SN"+hex(r));
 cases++;

 // ----------------------------------------------------- invalid commands
 phase="invalid";
 // Codes not in Tables 10-25 (fixed bits checked): result 80h, no interrupt (A/B p.25).
 for(unsigned v:{0x00u,0x01u,0x25u,0x29u,0x47u,0x88u,0x8au,0xcdu,0x0bu,0x1fu,0xffu}){
  l.cmd({v});need((l.d.msr&0xd0)==0xd0&&!l.d.irq,"invalid "+std::to_string(v)+": result phase, no interrupt");need(l.rd()==0x80&&(l.d.msr&0xd0)==0x80,"80h");}
 cases++;

 // --------------------------------------------------- non-DMA transfers
 phase="non-DMA";l.cmd({3,0xff,0x03});
 // Base mode: TC counts without DACK in non-DMA transfers (A/B p.2).
 l.d.reset=1;l.cycle();l.d.reset=0;l.cycle();l.io(false,4);l.irq(200000);for(unsigned i=0;i<4;i++)l.sense();
 l.insert(0,T720,M720);l.recal(0);
 l.rw(0x46,0,0,0,1,9);for(unsigned i=0;i<512;i++)need(l.pio(false,0,i==511)==l.image[0][i],"non-DMA read data");
 l.irq();r=l.result();need(r[0]==0&&r[5]==2,"Base mode non-DMA read with TC"+hex(r));
 l.rw(0x45,0,0,1,2,9);for(unsigned i=0;i<512;i++)l.pio(true,i^0x77,i==511);l.irq();r=l.result();need(r[0]==4&&r[5]==3,"non-DMA write"+hex(r));
 for(unsigned i=0;i<512;i++)need(l.image[0][l.at(0,0,1,2)+i]==uint8_t(i^0x77),"non-DMA written data");
 // A data register access in the wrong direction is not a transfer.
 l.rw(0x46,0,0,0,1,1);{unsigned n=0;while((l.d.msr&0xa0)!=0xa0&&n++<100000)l.cycle();}need((l.io(true,5,1)&0x100)!=0,"write during a non-DMA read");
 {unsigned n=0;while(l.d.state_probe!=7&&n++<100000)l.cycle();need(l.d.irq&&(l.d.msr&0x20)==0,"result interrupt");r=l.result();need(r[0]==0x40&&r[1]==0x10,"non-DMA overrun"+hex(r));}
 // PC AT mode: TC needs DACK, so non-DMA commands end with EN (A/B p.2, p.7).
 l.bring_up(0x1c,2);l.insert(0,T720,M720);l.recal(0);l.cmd({3,0xff,0x03});
 l.rw(0x46,0,0,0,1,1);for(unsigned i=0;i<512;i++)l.pio(false,0,i==511);l.irq();r=l.result();need(r[0]==0x40&&r[1]==0x80,"PC AT non-DMA: TC ignored, EN"+hex(r));
 l.cmd({3,0xff,0x02});cases++;

 // --------------------------------------------------- DMA direction, OR
 phase="DMA";
 l.rw(0x46,0,0,0,1,1);l.wait_drq();{unsigned v=l.byte(true,0x11);need(v&0x100,"DMA write cycle during a read: error");}
 {l.irq();r=l.result();need(r[0]==0x40&&r[1]==0x10,"wrong-direction cycle transfers nothing: overrun"+hex(r));}
 // Overrun: a DRQ not served within 13 us at 500 kbit/s (A/B p.21).
 l.rw(0x46,0,0,0,1,1);l.wait_drq();{uint64_t t0=l.now;l.irq();uint64_t t=l.now-t0;r=l.result();need(r[0]==0x40&&r[1]==0x10&&t>=52*24-2&&t<=52*24+4,"read overrun after 52 MCLK: "+std::to_string(t));}
 cases++;

 // ----------------------------------------------------------- disk change
 phase="disk change";l.insert(0,T144,M144);l.insert(1,T360,M360);need(l.io(true,2,0x1c)==0,"select A");
 // The status of DCHG of the selected drive on bit 7 of an LDCR read (A/B
 // p.3): 1 while the pin is low, which the drive does for a changed disk or
 // an open door (A/B p.4); 0 while it is high.
 l.d.disk_changed=1;unsigned v=l.io(false,7);need((v&0xff)==0x80&&(v>>16)==0x80&&!(v&0x100),"changed: bit 7 high, only bit 7 driven");
 l.d.disk_changed=0;need((l.io(false,7)&0xff)==0x00,"not changed: bit 7 low");
 // No drive selected: the pull-up holds the pin high (A/B p.6 Figure 2).
 l.d.disk_changed=3;need(l.io(true,2,0x0c)==0,"no drive");v=l.io(false,7);need((v&0xff)==0x00&&(v>>16)==0x80,"no drive selected: bit 7 low, driven");
 l.d.disk_changed=2;need(l.io(true,2,0x2d)==0,"select B");need((l.io(false,7)&0xff)==0x00,"360K drive: no DSKCHG");
 // Only the selected drive's line reaches the pin.
 l.insert(1,T144,M144);l.d.disk_changed=1;need((l.io(false,7)&0xff)==0x00,"unselected drive ignored: A changed, B selected");
 l.d.disk_changed=2;need((l.io(false,7)&0xff)==0x80,"B changed, B selected");
 need(l.io(true,2,0x1c)==0,"select A");need((l.io(false,7)&0xff)==0x00,"unselected drive ignored: B changed, A selected");
 // DCHGEN high: the chip does not drive the bit (A/B p.3).
 l.d.disk_changed=1;l.d.dchg_enable=0;v=l.io(false,7);need((v>>16)==0&&(v&0xff)==0&&!(v&0x100),"DCHGEN high: bit 7 not driven");l.d.dchg_enable=1;
 need((l.io(false,7)&0xff)==0x80,"DCHGEN low again: bit 7 high");l.insert(1,T360,M360);l.d.disk_changed=0;
 cases++;

 // --------------------------------------------------- polling after a reset
 phase="reset poll";l.insert(0,T144,M144);l.bring_up(0x1c,0);l.recal(0);
 {
  // A soft reset through the operations register, PC AT mode. A poll period
  // is 4096 MCLK, 49152 clocks here (A/B p.12).
  const uint64_t POLL=49152;unsigned e;
  auto soft_reset=[&]{need(l.io(true,2,0x18)==0,"soft reset");l.delay(10);need(l.io(true,2,0x1c)==0,"soft reset released");e=l.irq_edges;};
  // One SENSE INTERRUPT STATUS after the reset: the poll raises one
  // interrupt (A/B p.12) and the command clears it (A/B p.24, p.26); the
  // line stays low, and a seek end is the next cause reported.
  soft_reset();l.irq(2*POLL);s=l.sense();need(s.size()==2&&s[0]==0xc0&&s[1]==0,"reset interrupt: unit 0 first:"+hex(s));
  need(!l.d.irq,"reset interrupt cleared by one SENSE INTERRUPT STATUS");l.delay(3*POLL);need(!l.d.irq&&l.irq_edges==e+1,"reset interrupt does not come back");
  l.cmd({3,0xff,0x02});need(!l.d.irq&&(l.d.msr&0xdf)==0x80,"SPECIFY after one SENSE INTERRUPT STATUS");
  l.cmd({15,0,40});l.irq();need(l.irq_edges==e+2&&(l.d.msr&0x0f)==1,"seek interrupt, D0B set");
  s=l.sense();need(s.size()==2&&s[0]==0x20&&s[1]==40,"seek end reported after one reset SENSE:"+hex(s));need(!l.d.irq&&!(l.d.msr&0x0f),"seek end sensed");
  l.cmd({4,0});r=l.result(1);need(r[0]==0x20,"SENSE DRIVE STATUS after the seek:"+hex(r));
  l.cmd({7,0});l.irq();need(l.irq_edges==e+3,"RECALIBRATE: a new interrupt edge");s=l.sense();need(s.size()==2&&s[0]==0x20&&s[1]==0,"recalibrate end:"+hex(s));
  s=l.sense();need(s.size()==1&&s[0]==0x80,"Ready line changes dropped by another command:"+hex(s));
  r=l.read(0x46,0,0,0,1,1,18);need(r[0]==0&&r[1]==0&&r[2]==0&&r[3]==0&&r[5]==2,"read after one reset SENSE:"+hex(r));
  // Four SENSE INTERRUPT STATUS after the one interrupt: C0h to C3h, the
  // line low from the first.
  soft_reset();l.irq(2*POLL);
  for(unsigned i=0;i<4;i++){s=l.sense();need(s.size()==2&&s[0]==(0xc0|i)&&(i||s[1]==0),"four reset causes:"+hex(s));need(!l.d.irq,"line low between the reset causes");}
  s=l.sense();need(s.size()==1&&s[0]==0x80&&l.irq_edges==e+1,"four causes, one interrupt:"+hex(s));
  l.cmd({3,0xff,0x02});l.seek(0,3);l.recal(0);
  // Two causes read, then another command: the other two are dropped.
  soft_reset();l.irq(2*POLL);s=l.sense();need(s[0]==0xc0,"first cause");s=l.sense();need(s[0]==0xc1&&!l.d.irq,"second cause");
  l.cmd({3,0xff,0x02});s=l.sense();need(s.size()==1&&s[0]==0x80,"causes left are dropped by SPECIFY:"+hex(s));
  // Only SENSE INTERRUPT STATUS clears the reset interrupt (A/B p.26).
  // Other commands are accepted meanwhile: the rule of A/B p.25 is for seek
  // and recalibrate interrupts. The four causes stay until it is cleared.
  soft_reset();l.irq(2*POLL);l.cmd({4,0});r=l.result(1);need(r[0]==0x30,"SENSE DRIVE STATUS before the reset SENSE:"+hex(r));
  l.cmd({3,0xff,0x02});l.delay(100);need(l.d.irq&&l.irq_edges==e+1,"only SENSE INTERRUPT STATUS clears the reset interrupt");
  for(unsigned i=0;i<4;i++){s=l.sense();need(s.size()==2&&s[0]==(0xc0|i),"causes kept until the interrupt is cleared:"+hex(s));need(!l.d.irq,"cleared by the first");}
  // A seek started before the first poll: the poll comes between its step
  // pulses (A/B p.12). The Ready line cause leaves the busy bit of the
  // stepping drive alone, and the seek end raises the line again and is
  // reported before the causes left.
  soft_reset();l.cmd({15,0,10});l.irq(2*POLL);need((l.d.msr&0x0f)==1,"poll during the seek");
  s=l.sense();need(s.size()==2&&s[0]==0xc0,"poll cause during the seek:"+hex(s));need(!l.d.irq&&(l.d.msr&0x0f)==1,"busy bit kept by a Ready line change");
  l.irq();need(l.irq_edges==e+2,"seek end: second interrupt");s=l.sense();need(s.size()==2&&s[0]==0x20&&s[1]==10,"seek end before Ready line changes:"+hex(s));
  need(!l.d.irq&&!(l.d.msr&0x0f),"seek end sensed, line low");
  for(unsigned i=1;i<4;i++){s=l.sense();need(s.size()==2&&s[0]==(0xc0|i)&&!l.d.irq,"causes left after the seek end:"+hex(s));}
  // The same with nothing sensed until the seek has ended: one interrupt,
  // the seek end first, then the four units.
  l.recal(0);soft_reset();l.cmd({15,0,3});l.irq(2*POLL);l.delay(6*POLL);need(l.d.irq&&l.irq_edges==e+1&&(l.d.msr&0x0f)==1,"line held from the poll to the seek end");
  s=l.sense();need(s.size()==2&&s[0]==0x20&&s[1]==3,"unsensed poll: seek end first:"+hex(s));need(!l.d.irq,"line low after the seek end");
  for(unsigned i=0;i<4;i++){s=l.sense();need(s.size()==2&&s[0]==(0xc0|i)&&!l.d.irq,"four causes after the seek end:"+hex(s));}
  l.recal(0);
  // One SENSE INTERRUPT STATUS, with the line watched at each step: no
  // interrupt as ST0 and PCN are read nor after them, SPECIFY, a control
  // register write and a drive select, a pause (0.1 s here), then
  // RECALIBRATE: accepted, one new interrupt, its end reported, and a second
  // RECALIBRATE accepted as well.
  l.seek(0,2);soft_reset();need(l.io(true,2,0x0c)==0,"no drive selected");l.irq(2*POLL);
  l.cmd({8});need(!l.d.irq,"line low once SENSE INTERRUPT STATUS is issued");need(l.rd()==0xc0&&!l.d.irq,"ST0 C0h, line low");need(l.rd()==2&&!l.d.irq,"PCN kept, line low");
  l.delay(2*POLL);need(!l.d.irq&&l.irq_edges==e+1,"no interrupt after the PCN is read");
  l.cmd({3,0xdf,0x02});need(l.io(true,7,0)==0&&l.io(true,2,0x1c)==0,"rate and drive select");l.delay(4800000);need(!l.d.irq&&l.irq_edges==e+1&&l.d.msr==0x80,"idle, line low before RECALIBRATE");
  l.cmd({7,0});need((l.d.msr&0xdf)==0x81,"RECALIBRATE accepted: no result phase");l.irq();need(l.irq_edges==e+2,"RECALIBRATE after the pause: a new interrupt edge");
  s=l.sense();need(s.size()==2&&s[0]==0x20&&s[1]==0&&!l.d.irq&&l.d.msr==0x80,"recalibrate end after the pause:"+hex(s));
  l.cmd({7,0});need((l.d.msr&0xdf)==0x81,"second RECALIBRATE accepted");l.irq();need(l.irq_edges==e+3,"second RECALIBRATE: its own edge");s=l.sense();need(s[0]==0x20&&s[1]==0,"second recalibrate end:"+hex(s));
  // Resets one after another, each with one SENSE INTERRUPT STATUS and
  // SPECIFY, then seeks with SENSE DRIVE STATUS after each: every seek has
  // its own interrupt and its own end.
  for(unsigned k=0;k<3;k++){soft_reset();l.irq(2*POLL);s=l.sense();need(s.size()==2&&s[0]==0xc0&&!l.d.irq,"reset "+std::to_string(k)+": C0h:"+hex(s));l.cmd({3,0xdf,0x02});need(l.irq_edges==e+1,"reset "+std::to_string(k)+": one interrupt");}
  e=l.irq_edges;l.cmd({7,0});l.irq();s=l.sense();need(s[0]==0x20&&s[1]==0,"recalibrate after three resets:"+hex(s));
  {unsigned n=1;for(unsigned cyl:{48u,10u,9u,8u}){l.cmd({15,0,cyl});l.irq();need(l.irq_edges==e+ ++n,"seek to "+std::to_string(cyl)+": its own interrupt");
   s=l.sense();need(s.size()==2&&s[0]==0x20&&s[1]==cyl&&!l.d.irq,"seek end, not a reset cause:"+hex(s));l.cmd({4,0});r=l.result(1);need(r[0]==0x20,"SENSE DRIVE STATUS accepted after the seek:"+hex(r));}}
  l.recal(0);r=l.read(0x46,0,0,0,1,1,18);need(r[0]==0&&r[1]==0&&r[2]==0,"read after the resets:"+hex(r));
 }
 cases++;

 std::cout<<"{\"passed\":true,\"cases\":"<<cases<<",\"property_checks\":"<<checks<<",\"cycles\":"<<l.now<<",\"backend_requests\":"<<l.requests<<",\"physical_hardware_validated\":false}\n";return 0;
}catch(const std::exception&e){std::cerr<<e.what()<<'\n';return 2;}}
