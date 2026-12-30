// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// The no_drive input: a unit with no drive on the cable never sees TRACK 00.
// RECALIBRATE gives up after 77 step pulses with SE and EC (ST0 70h plus the
// unit), SENSE DRIVE STATUS shows TRACK 0 clear and SEEK still ends normally.
// A fitted drive next to it is unchanged. Run with ENABLE_B=1.
#include "Vfdc_lab.h"
#include "verilated.h"
#include <vector>
#include <iostream>
#include <stdexcept>
#include <string>
unsigned checks=0;std::string phase="init";
void need(bool b,const std::string&s){checks++;if(!b)throw std::runtime_error(s+" ("+phase+")");}
// 48 MHz clock, SPECIFY SRT=Fh: one step every 2 ms at 250 kbit/s.
const unsigned long long STEP_CLOCKS=2000ULL*48;
struct Lab{
 VerilatedContext c;Vfdc_lab d{&c};unsigned long long cycles=0;
 void cycle(){d.clk=0;d.media_ready=1;d.media_rsp_valid=0;d.eval();d.clk=1;d.eval();c.timeInc(1);d.clk=0;d.eval();c.timeInc(1);cycles++;}
 void delay(unsigned n){for(unsigned i=0;i<n;i++)cycle();}
 Lab(unsigned no_drive,bool fast){d.fast=fast;d.no_drive=no_drive;d.a_single_sided=0;d.a_8spt=d.a_10spt=0;
  d.drive_ready=d.media_present=d.drive_b_ready=d.media_b_present=1;d.cold_reset=1;cycle();d.cold_reset=0;}
 unsigned io(bool w,unsigned a,unsigned v=0){
  d.io_valid=1;d.io_write=w;d.io_address=a;d.io_wdata=v;d.io_rsp_ready=0;d.eval();need(d.io_ready,"FDC I/O ready");cycle();d.io_valid=0;unsigned r=d.io_rdata|(unsigned(d.io_error)<<8);
  d.io_rsp_ready=1;cycle();d.io_rsp_ready=0;return r;
 }
 void wr(unsigned v){unsigned n=0;while(!(d.msr&128)&&n++<100000)cycle();need(n<100000,"FDC RQM before command");need(io(true,5,v)==0,"FDC command byte");}
 unsigned rd(){unsigned n=0;while((d.msr&192)!=192&&n++<100000)cycle();need(n<100000,"FDC result watchdog");return io(false,5);}
 void cmd(std::initializer_list<unsigned> b){for(unsigned v:b)wr(v);cycle();}
 std::vector<unsigned> result(unsigned count){std::vector<unsigned> r;for(unsigned i=0;i<count;i++)r.push_back(rd());return r;}
 void irq(){unsigned n=0;while(!d.irq6&&n++<40000000)cycle();need(d.irq6,"FDC completion IRQ watchdog");}
 void init(){need(io(true,2,0x3c)==0,"DOR reset release");delay(50000);need(d.irq6,"reset ready interrupt");
  for(unsigned i=0;i<4;i++){cmd({8});auto r=result(2);need(r[0]==(0xc0|i)&&r[1]==0,"reset sense interrupt queue");}
  cmd({3,0xff,0});need(d.msr==0x80,"Specify DMA idle");}
 // SEEK (to>=0) or RECALIBRATE (to<0) on a unit: clocks to the interrupt,
 // then SENSE INTERRUPT STATUS.
 unsigned long long move(unsigned unit,int to,unsigned&st0,unsigned&pcn){
  io(true,2,unit?0x3d:0x1c);unsigned long long c0=cycles;
  if(to<0)cmd({7,unit});else cmd({15,unit,unsigned(to)});
  if(!d.fast)need(d.msr&(1u<<unit),"drive busy bit while stepping");
  irq();unsigned long long t=cycles-c0;cmd({8});auto r=result(2);st0=r[0];pcn=r[1];return t;
 }
 unsigned st3(unsigned unit){cmd({4,unit});return result(1)[0];}
};
struct Record{std::string name;unsigned long long clocks;unsigned st0,pcn,st3;};
std::vector<Record> records;
// Step time of n pulses; the command and the controller microsecond add a
// few clocks.
void timed(unsigned long long t,unsigned steps,bool fast,const std::string&s){
 if(fast)need(t<200,s+": fast ends at once");
 else need(t>=steps*STEP_CLOCKS && t<steps*STEP_CLOCKS+200,s+": "+std::to_string(steps)+" step times");
}
void absent_b(bool fast){
 phase=std::string("absent B")+(fast?" fast":"");Lab l(2,fast);l.init();unsigned st0,pcn;
 auto t=l.move(1,-1,st0,pcn);
 need(st0==0x71&&pcn==0,"absent B: RECALIBRATE ST0 71h");timed(t,77,fast,"absent B RECALIBRATE");
 unsigned s3=l.st3(1);need(s3==0x21,"absent B: SENSE DRIVE STATUS TRACK 0 clear");
 records.push_back({phase+" RECALIBRATE B",t,st0,pcn,s3});
 auto t2=l.move(1,-1,st0,pcn);need(st0==0x71&&pcn==0,"absent B: second RECALIBRATE ST0 71h");timed(t2,77,fast,"absent B second RECALIBRATE");
 auto t3=l.move(1,10,st0,pcn);need(st0==0x21&&pcn==10,"absent B: SEEK ends normally");timed(t3,10,fast,"absent B SEEK");
 need(l.st3(1)==0x21,"absent B: TRACK 0 clear after SEEK");
 auto t4=l.move(0,-1,st0,pcn);need(st0==0x20&&pcn==0,"absent B: drive A RECALIBRATE normal");
 s3=l.st3(0);need(s3==0x30,"absent B: drive A TRACK 0 set");
 records.push_back({phase+" RECALIBRATE A",t4,st0,pcn,s3});
}
void present_b(){
 phase="present B";Lab l(0,false);l.init();unsigned st0,pcn;
 auto t=l.move(1,5,st0,pcn);need(st0==0x21&&pcn==5,"present B: SEEK 5");timed(t,5,false,"present B SEEK");
 need(l.st3(1)==0x21,"present B: TRACK 0 clear at cylinder 5");
 t=l.move(1,-1,st0,pcn);need(st0==0x21&&pcn==0,"present B: RECALIBRATE ST0 21h");timed(t,5,false,"present B RECALIBRATE");
 unsigned s3=l.st3(1);need(s3==0x31,"present B: SENSE DRIVE STATUS TRACK 0 set");
 records.push_back({phase+" RECALIBRATE B from 5",t,st0,pcn,s3});
 t=l.move(0,-1,st0,pcn);need(st0==0x20&&pcn==0,"present B: drive A RECALIBRATE");
 s3=l.st3(0);need(s3==0x30,"present B: drive A TRACK 0 set");
 records.push_back({phase+" RECALIBRATE A",t,st0,pcn,s3});
}
void absent_a(){
 phase="absent A";Lab l(1,false);l.init();unsigned st0,pcn;
 auto t=l.move(0,-1,st0,pcn);
 need(st0==0x70&&pcn==0,"absent A: RECALIBRATE ST0 70h");timed(t,77,false,"absent A RECALIBRATE");
 unsigned s3=l.st3(0);need(s3==0x20,"absent A: SENSE DRIVE STATUS TRACK 0 clear");
 records.push_back({phase+" RECALIBRATE A",t,st0,pcn,s3});
 t=l.move(1,-1,st0,pcn);need(st0==0x21&&pcn==0,"absent A: drive B RECALIBRATE normal");
 s3=l.st3(1);need(s3==0x31,"absent A: drive B TRACK 0 set");
 records.push_back({phase+" RECALIBRATE B",t,st0,pcn,s3});
}
int main(){try{
 absent_b(false);absent_b(true);present_b();absent_a();
 std::cout<<"{\"passed\":true,\"property_checks\":"<<checks<<",\"results\":[";
 for(size_t i=0;i<records.size();i++){auto&r=records[i];
  std::cout<<(i?",":"")<<"{\"case\":\""<<r.name<<"\",\"clocks\":"<<r.clocks<<",\"st0\":"<<r.st0<<",\"pcn\":"<<r.pcn<<",\"st3\":"<<r.st3<<"}";}
 std::cout<<"]}\n";return 0;
}catch(const std::exception&e){std::cerr<<e.what()<<'\n';return 2;}}
