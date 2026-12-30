// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// The machine, the board and the card around palim_battery_rtc, for its tests.
// The board side is a one-sector cache that writes back like those of the
// cores. PLACE is that of the lab.
#pragma once
#include "Vbattery_file_lab.h"
#include "verilated.h"
#include <array>
#include <deque>
#include <iostream>
#include <map>
#include <random>
#include <stdexcept>
#include <string>
#include <vector>
using File=std::array<uint8_t,512>;
unsigned checks=0;
void need(bool b,const std::string&s){checks++;if(!b)throw std::runtime_error(s);}
#ifndef BATTERY_PLACE
#define BATTERY_PLACE 2
#endif
constexpr unsigned PLACE=BATTERY_PLACE;
// The format, written independently of the RTL.
uint8_t check_byte(const File&f,unsigned place=PLACE){unsigned s=0;for(unsigned i=0;i<64;i++)s-=f[place*64+i]+1;return uint8_t(s);}
struct Card{
 std::map<std::pair<unsigned,unsigned>,File> sector;std::array<bool,4> in{};unsigned writes=0,file_writes=0,reads=0;
};
struct Lab{
 VerilatedContext c;Vbattery_file_lab d{&c};std::mt19937 rng{1};
 Card card;uint64_t now=0;
 // Board: one request, one cached sector.
 File cache{};bool have=false,dirty=false;unsigned cu=0,cl=0;
 bool open=false,ow=false,odel=false;unsigned ou=0,ol=0,oo=0,ov=0;int wait=0;bool fault=false;unsigned miss=300,hit=2;
 bool fail_next=false;unsigned file_requests=0;
 bool asked=false,disk_asked=false; // a request without its response yet
 // Machine: model of the bytes that only it writes.
 std::array<int,64> nv{};unsigned tick_div=0,tick_every=4;bool clock_on=true;
 unsigned busy_seen=0,guest_wait=0,worst_wait=0;
 Lab(){for(auto&x:nv)x=-1;d.rsp_ready=1;d.disk_rsp_ready=1;d.media_ready=1;d.reset=1;cycle();cycle();d.reset=0;cycle();}
 void sync(){if(dirty){card.sector[{cu,cl}]=cache;card.writes++;if(cu==3)card.file_writes++;dirty=false;}}
 void cycle(){
  d.tick32768=clock_on&&++tick_div%tick_every==0;
  d.clk=0;d.eval();
  need(!d.rsp_valid||asked,"a response that the machine did not ask for");need(!d.disk_rsp_valid||disk_asked,"a response that the disks did not ask for");
  if(d.rsp_valid&&d.rsp_ready)asked=false;if(d.valid&&d.ready)asked=true;
  if(d.disk_rsp_valid&&d.disk_rsp_ready)disk_asked=false;if(d.disk_valid&&d.disk_ready)disk_asked=true;
  bool take=d.media_valid&&d.media_ready,rsp=d.media_rsp_valid&&d.media_rsp_ready;
  if(take){ow=d.media_write;ou=d.media_unit;ol=d.media_lba;oo=d.media_offset;ov=d.media_wdata;odel=d.media_mark_deleted;}
  busy_seen+=d.busy;
  c.timeInc(1);d.clk=1;d.eval();c.timeInc(1);d.clk=0;now++;
  if(rsp)d.media_rsp_valid=0;
  if(open&&--wait==0){
   open=false;d.media_rsp_valid=1;d.media_rdata=0;d.media_error=fault;
   if(!fault){
    if(!(have&&cu==ou&&cl==ol)){sync();cu=ou;cl=ol;cache=card.sector[{ou,ol}];card.reads++;have=true;}
    if(ow){cache[oo]=ov;dirty=true;if(oo==511)sync();}else d.media_rdata=cache[oo];
   }
  }
  if(take){open=true;fault=!card.in[ou]||(ou==3&&ol!=0);if(ou==3){file_requests++;need(!odel,"no deleted mark in the file");if(fail_next){fault=true;fail_next=false;}}
   wait=(have&&cu==ou&&cl==ol)||fault?hit:miss;if(ow&&oo==511)wait+=miss;}
  d.media_ready=!open&&!d.media_rsp_valid;d.eval();
 }
 void run(unsigned n){while(n--)cycle();}
 // One second of the chip, up to just after its update.
 void second(){unsigned g=0;while(!d.uip&&++g<400000)cycle();while(d.uip&&++g<400000)cycle();need(g<400000,"the clock runs");cycle();}
 void seconds(unsigned n){while(n--)second();}
 // The card file is replaced: the board drops what it had of the old one.
 void mount(const File&f){eject();card.sector[{3,0}]=f;card.in[3]=true;d.present=1;d.load=1;cycle();d.load=0;}
 void eject(){if(have&&cu==3){have=false;dirty=false;}if(open&&ou==3){fault=true;}card.in[3]=false;d.present=0;}
 void settle(){unsigned g=0;d.eval();while(d.busy&&++g<200000)cycle();need(g<200000,"a load ends");}
 void factory(){for(unsigned a=0;a<64;a++){d.seed_valid=1;d.seed_address=a;d.seed_data=a>=6&&a<9?1:a==10?0x26:a==11?2:a==13?0x80:a>=14?(a*7)&255:0;d.eval();while(!d.seed_ready)cycle();cycle();if(a>=14)nv[a]=d.seed_data;}d.seed_valid=0;cycle();}
 uint8_t peek(unsigned a){d.seed_address=a;d.eval();return d.image_data;}
 unsigned io(bool w,unsigned a,unsigned v=0,unsigned stall=0){
  d.valid=1;d.write=w;d.address=a;d.wdata=v;d.rsp_ready=stall==0;d.eval();unsigned g=0;while(!d.ready&&++g<100000)cycle();
  need(g<100000,"the machine is served");worst_wait=std::max(worst_wait,g);cycle();d.valid=0;d.eval();
  need(d.rsp_valid,"one response for the machine");unsigned r=d.rdata;
  while(stall--){cycle();need(d.rsp_valid&&d.rdata==r,"held response of the machine");}
  d.rsp_ready=1;d.eval();cycle();return r;}
 void wr(unsigned a,unsigned v){io(true,0,a);io(true,1,v);nv[a]=v;}
 unsigned rd(unsigned a){io(true,0,a);return io(false,1);}
 File&file(){return card.sector[{3,0}];}
 void valid_file(const char*what){need(file()[511]==check_byte(file()),std::string(what)+": check byte");}
 void match(const char*what){valid_file(what);for(unsigned a=14;a<64;a++)need(file()[PLACE*64+a]==nv[a],std::string(what)+": byte "+std::to_string(a));}
};
File zero(){return File{};}
File sample(unsigned seed,unsigned place=PLACE){File f{};std::mt19937 r(seed);for(unsigned i=0;i<64;i++)f[place*64+i]=r();
 uint8_t*b=&f[place*64];b[0]=0x15;b[1]=0;b[2]=0x42;b[3]=0;b[4]=0x21;b[5]=0;b[6]=5;b[7]=0x24;b[8]=0x12;b[9]=0x87;b[10]=0x26;b[11]=2;b[12]=b[13]=0x80;f[511]=check_byte(f,place);return f;}
