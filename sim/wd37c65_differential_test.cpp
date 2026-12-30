// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// Differential check of palim_wd37c65 against the frozen
// palim_wd37c65_fdc765_previous. Each side has its own host and sector
// backend with the same disk images; a program of host steps (register
// writes, commands with their DMA or non-DMA transfers, waits for the
// interrupt, SENSE INTERRUPT STATUS) runs on one side while the other is held
// in power-on reset, then on the other. What each step shows (result bytes,
// data, interrupt latency, MSR, I/O errors, control register reads, images)
// is compared. The programs
// are the flows of the wd37c65 suite and seeded random command traffic, each
// program from power-on. The first difference of a program is classified by
// a rule naming the data sheet page that decides it; a difference no rule
// explains fails the test. The images are made up by the test.
#include "Vwd37c65_differential_lab.h"
#include "verilated.h"
#include <algorithm>
#include <array>
#include <cstdint>
#include <functional>
#include <iostream>
#include <map>
#include <set>
#include <sstream>
#include <stdexcept>
#include <string>
#include <type_traits>
#include <vector>
typedef Vwd37c65_differential_lab Top;
#define PINS(X) X(cold_reset) X(reset) X(io_valid) X(io_ready) X(io_write) X(io_address) X(io_wdata) X(io_rsp_valid) X(io_rsp_ready) \
 X(io_rdata) X(io_error) X(io_rdata_driven) X(two_speed_spindle) X(dchg_enable) X(drive_installed) X(drive_type) X(media_type) \
 X(media_present) X(write_protected) X(disk_changed) X(irq) X(drq) X(irq_enable) X(drq_enable) X(tc) X(dma_complete) X(dma_valid) \
 X(dma_ready) X(dma_write) X(dma_wdata) X(dma_rsp_valid) X(dma_rsp_ready) X(dma_rdata) X(dma_error) X(media_valid) X(media_ready) \
 X(media_write) X(media_unit) X(media_lba) X(media_offset) X(media_wdata) X(media_mark_deleted) X(media_rsp_valid) X(media_rsp_ready) \
 X(media_rdata) X(media_error) X(media_deleted) X(drive_select) X(motor_on) X(rpm) X(step_pulse) X(mode) X(control) X(operations) \
 X(msr) X(state_probe) X(motion_us_tick) X(motion_active) X(motion_srt) X(motion_started)
struct Pins{
#define DECL(n) std::remove_reference_t<decltype(Top::n_##n)>* n;
 PINS(DECL)
#undef DECL
};
struct Rng{uint64_t s;uint32_t next(){s^=s<<13;s^=s>>7;s^=s<<17;return uint32_t(s>>11);}unsigned below(unsigned n){return next()%n;}bool chance(unsigned n){return below(n)==0;}};
enum{T360=0,T12=1,T720=2,T144=3};
enum{M160=0,M180=1,M320=2,M360=3,M720=4,M12=5,M144=6,MNONE=7};
const unsigned spt_of[8]={8,9,8,9,9,15,18,9},sides_of[8]={1,1,2,2,2,2,2,2},cyl_of[8]={40,40,40,40,80,80,80,80};
// A host step.
enum Kind{RESET,LDOR,LDCR,READ7,READ4,MEDIA,CMD,WAITIRQ,DELAY,PORT};
struct Step{Kind k;std::vector<unsigned> b,ids;unsigned plan=0,tc=1;unsigned a=0,v=0;std::array<unsigned,2> dt{},mt{};unsigned present=3,installed=3,wp=0,dchg=0,two=0,dchgen=1;std::string note;};
// What a step showed.
struct Seen{std::vector<unsigned> res;unsigned data=0,count=0,stuck=0,io_errors=0,msr=0,val=0;uint64_t latency=0,images=0;bool irq=false,timeout=false,ldcr_read=false;std::string where;
 // Aspects compared separately: what the host reads and the disks hold,
 // the main status register, the time to the interrupt or the result, the
 // I/O error flag, and what a read of the control register address gives
 // (data, error flag and driven bits).
 bool same(int aspect,const Seen&o)const{
  switch(aspect){
   case 0:return res==o.res&&data==o.data&&count==o.count&&stuck==o.stuck&&(ldcr_read||val==o.val)&&irq==o.irq&&timeout==o.timeout&&images==o.images;
   case 1:return msr==o.msr;
   case 2:return latency==o.latency;
   case 3:return io_errors==o.io_errors;
   default:return !ldcr_read||val==o.val;
  }}};
const int ASPECTS=5;
const char*aspect_names[ASPECTS]={"function","msr","timing","io_error","control register read"};
struct Side{
 Top&d;Pins p;std::array<std::vector<uint8_t>,2> image;std::array<unsigned,2> medium{};std::array<std::set<unsigned>,2> deleted;
 bool pending=false;unsigned wait=0,reply=0;bool reply_deleted=false;uint64_t now=0;std::function<void()> other_idle;
 Side(Top&t):d(t){}
 void cycle(){
  *p.media_ready=!pending;*p.media_rsp_valid=pending&&wait==0;*p.media_rdata=reply;*p.media_error=0;*p.media_deleted=reply_deleted;
  d.clk=0;d.eval();
  bool a=*p.media_valid&&*p.media_ready,r=*p.media_rsp_valid&&*p.media_rsp_ready;unsigned u=*p.media_unit,l=*p.media_lba,o=*p.media_offset,v=*p.media_wdata;bool w=*p.media_write,del=*p.media_mark_deleted;
  d.clk=1;d.eval();now++;
  if(r)pending=false;if(pending&&wait)wait--;
  if(a){pending=true;wait=2;size_t at=size_t(l)*512+o;
   if(u<2&&at<image[u].size()){reply=image[u][at];reply_deleted=deleted[u].count(l)>0;if(w){image[u][at]=v;if(o==0){if(del)deleted[u].insert(l);else deleted[u].erase(l);}}}
   else{reply=0xee;reply_deleted=false;}}
 }
 void delay(uint64_t n){for(uint64_t i=0;i<n;i++)cycle();}
 uint64_t hash_images(){uint64_t h=1469598103934665603ULL;for(auto&im:image)for(uint8_t b:im){h^=b;h*=1099511628211ULL;}for(auto&s:deleted)for(unsigned x:s){h^=x;h*=1099511628211ULL;}return h;}
 void media(const Step&s){
  unsigned dt=0,mt=0;
  for(unsigned u=0;u<2;u++){
   dt|=s.dt[u]<<(2*u);mt|=s.mt[u]<<(3*u);
   if(medium[u]!=s.mt[u]||image[u].empty()){medium[u]=s.mt[u];image[u].assign(size_t(cyl_of[s.mt[u]])*sides_of[s.mt[u]]*spt_of[s.mt[u]]*512,0);deleted[u].clear();
    for(size_t i=0;i<image[u].size();i++)image[u][i]=uint8_t(i*37+(i>>9)*13+u*101+s.mt[u]*7+0x5a);
    for(unsigned l=5;l<image[u].size()/512;l+=23)deleted[u].insert(l);}
  }
  *p.drive_type=dt;*p.media_type=mt;*p.media_present=s.present;*p.drive_installed=s.installed;*p.write_protected=s.wp;*p.disk_changed=s.dchg;
  *p.two_speed_spindle=s.two;*p.dchg_enable=s.dchgen;
 }
 // An I/O access; returns data | error << 8 | driven << 16.
 unsigned io(bool w,unsigned a,unsigned v=0){
  *p.io_valid=1;*p.io_write=w;*p.io_address=a;*p.io_wdata=v;*p.io_rsp_ready=0;unsigned n=0;
  while(n++<20){d.clk=0;d.eval();if(*p.io_ready)break;cycle();}
  cycle();*p.io_valid=0;n=0;while(!*p.io_rsp_valid&&n++<20)cycle();
  unsigned r=*p.io_rdata|(unsigned(*p.io_error)<<8)|(unsigned(*p.io_rdata_driven)<<16);*p.io_rsp_ready=1;cycle();*p.io_rsp_ready=0;return r;
 }
 bool result_phase(){return (*p.msr&0xf0)==0xd0;}
 unsigned dma(bool w,unsigned v,bool terminal){
  *p.dma_valid=1;*p.dma_write=w;*p.dma_wdata=v;*p.dma_rsp_ready=1;cycle();*p.dma_valid=0;unsigned r=*p.dma_rdata|(*p.dma_error<<8);cycle();*p.dma_rsp_ready=0;
  *p.dma_complete=1;*p.tc=terminal;cycle();*p.dma_complete=0;*p.tc=0;cycle();return r;
 }
 Seen run(const Step&s,Rng&data_rng){
  Seen o;
  switch(s.k){
   case RESET:*p.reset=1;cycle();*p.reset=0;cycle();break;
   case LDOR:o.val=io(true,2,s.v);break;
   case LDCR:o.val=io(true,7,s.v);break;
   case READ7:o.val=io(false,7);o.ldcr_read=true;break;
   case READ4:o.val=io(false,4);break;
   case PORT:o.val=io(s.v>>8,s.a,s.v&255);break;
   case MEDIA:media(s);cycle();break;
   case DELAY:delay(s.a);break;
   case WAITIRQ:{uint64_t t=now;while(!(*p.irq)&&now-t<s.a)cycle();o.irq=*p.irq;o.latency=now-t;o.timeout=!o.irq;break;}
   case CMD:{
    // Command bytes, each after RQM with DIO 0.
    for(size_t i=0;i<s.b.size();i++){
     unsigned n=0;while((*p.msr&0xc0)!=0x80&&n++<300000&&!result_phase())cycle();
     if((*p.msr&0xc0)!=0x80){o.stuck=unsigned(i)+1;break;}
     if(io(true,5,s.b[i])&0x100)o.io_errors++;
    }
    cycle();
    // Execution: serve DMA and non-DMA requests until the result phase.
    bool host_in=false;unsigned op=s.b.empty()?0:s.b[0]&0x1f;host_in=op==5||op==9||op==13||op==17||op==25||op==29;
    uint64_t t=now;unsigned served=0;
    bool exec_cmd=!o.stuck&&(op==2||op==5||op==6||op==9||op==10||op==12||op==13||op==17||op==25||op==29);
    if(exec_cmd){
     uint64_t idle=0;
     while(!result_phase()&&idle<3000000){
      if(*p.drq&&*p.dma_ready){bool last=s.plan&&served+1==s.plan;unsigned v=host_in?data_rng.next()&255:0;if(host_in&&op==17)v=0;if(op==13&&served<s.ids.size())v=s.ids[served];
       unsigned r=dma(host_in,v,last&&s.tc);if(!host_in){o.data=o.data*131+(r&255);}o.count++;served++;idle=0;continue;}
      if((*p.msr&0xa0)==0xa0){bool last=s.plan&&served+1==s.plan;unsigned v=host_in?data_rng.next()&255:0;if(op==13&&served<s.ids.size())v=s.ids[served];*p.tc=last&&s.tc;
       unsigned r=io(host_in,5,v);*p.tc=0;if(r&0x100)o.io_errors++;if(!host_in)o.data=o.data*131+(r&255);o.count++;served++;idle=0;continue;}
      cycle();idle++;
     }
     o.latency=now-t;o.timeout=!result_phase();o.irq=*p.irq;
    }
    // Result bytes.
    unsigned n=0;
    while(n<12){unsigned k=0;while(!result_phase()&&k++<64)cycle();if(!result_phase())break;o.res.push_back(io(false,5)&255);n++;}
    break;}
  }
  o.msr=*p.msr;
  if(s.k==CMD)o.images=hash_images();
  return o;
 }
};
std::string hex(const std::vector<unsigned>&v){std::string s;char b[8];for(unsigned x:v){snprintf(b,sizeof b,"%02x ",x);s+=b;}return s;}
std::string show(const Step&s){std::ostringstream o;
 static const char*names[]={"RESET","LDOR","LDCR","READ7","READ4","MEDIA","CMD","WAITIRQ","DELAY","PORT"};o<<names[s.k];
 if(s.k==CMD)o<<" ["<<hex(s.b)<<"] plan "<<s.plan;else if(s.k==LDOR||s.k==LDCR)o<<" "<<std::hex<<s.v<<std::dec;
 else if(s.k==MEDIA)o<<" dt "<<s.dt[0]<<"/"<<s.dt[1]<<" mt "<<s.mt[0]<<"/"<<s.mt[1]<<" present "<<s.present<<" inst "<<s.installed;
 else if(s.k==PORT)o<<" "<<s.a<<(s.v>>8?" write":" read");
 return o.str();}
std::string show(const Seen&s){std::ostringstream o;o<<"res ["<<hex(s.res)<<"] data "<<s.count<<"/"<<s.data<<" stuck "<<s.stuck<<" ioerr "<<s.io_errors<<" msr "<<std::hex<<s.msr<<" val "<<s.val<<std::dec<<" irq "<<s.irq<<" lat "<<s.latency<<" to "<<s.timeout;return o.str();}
// ------------------------------------------------------------ programs
struct Program{std::string name;std::vector<Step> steps;};
Step media(unsigned dta,unsigned mta,unsigned dtb,unsigned mtb,unsigned present=3,unsigned installed=3,unsigned wp=0,unsigned dchg=0,unsigned two=0,unsigned dchgen=1){
 Step s{MEDIA};s.dt={dta,dtb};s.mt={mta,mtb};s.present=present;s.installed=installed;s.wp=wp;s.dchg=dchg;s.two=two;s.dchgen=dchgen;return s;}
Step cmd(std::vector<unsigned> b,unsigned plan=0,unsigned tc=1){Step s{CMD};s.b=b;s.plan=plan;s.tc=tc;return s;}
Step format(unsigned u,unsigned h,unsigned c,unsigned sc,unsigned n=2){Step s=cmd({0x4d,u|h<<2,n,sc,0x54,0xe5},sc*4);for(unsigned i=1;i<=sc;i++){s.ids.push_back(c);s.ids.push_back(h);s.ids.push_back(i);s.ids.push_back(2);}return s;}
Step ldor(unsigned v){Step s{LDOR};s.v=v;return s;}
Step ldcr(unsigned v){Step s{LDCR};s.v=v;return s;}
Step waitirq(unsigned limit=8000000){Step s{WAITIRQ};s.a=limit;return s;}
Step delay(unsigned n){Step s{DELAY};s.a=n;return s;}
Step port(unsigned a,bool w,unsigned v=0){Step s{PORT};s.a=a;s.v=(w?256:0)|v;return s;}
// senses: how many SENSE INTERRUPT STATUS commands follow the reset interrupt.
// The IBM AT BIOS issues four, the Olivetti and AMI ones a single one.
void bring_up(std::vector<Step>&p,unsigned rate,unsigned oper=0x1c,unsigned senses=4){p.push_back(ldor(0x08));p.push_back(delay(10));p.push_back(ldor(oper));p.push_back(ldcr(rate));
 p.push_back(waitirq());for(unsigned i=0;i<senses;i++)p.push_back(cmd({8}));p.push_back(cmd({3,0xdf,0x02}));}
void sense_after(std::vector<Step>&p){p.push_back(waitirq());p.push_back(cmd({8}));}
void rw(std::vector<Step>&p,unsigned op,unsigned u,unsigned c,unsigned h,unsigned s,unsigned eot,unsigned plan){p.push_back(cmd({op,u|h<<2,c,h,s,2,eot,0x1b,0xff},plan));}
const char*const ONE_SENSE="one SENSE after the reset",*const DROPPED="poll causes not read are dropped by another command";
// The flows of the wd37c65 suite, in order, as one program per phase.
std::vector<Program> suite_programs(){
 std::vector<Program> v;
 {Program g{"base mode"};auto&p=g.steps;p.push_back(media(T720,M720,T360,M360,1,1));p.push_back(Step{READ4});
  p.push_back(waitirq(400000));for(int i=0;i<4;i++)p.push_back(cmd({8}));p.push_back(cmd({4,0}));p.push_back(cmd({3,0xdf,0x02}));
  p.push_back(cmd({7,0}));sense_after(p);rw(p,0x46,0,0,0,1,9,512);p.push_back(cmd({3,0xdf,0x03}));rw(p,0x46,0,0,0,1,9,512);
  p.push_back(port(4,true,0x55));p.push_back(port(2,false));p.push_back(port(3,false));p.push_back(port(6,false));v.push_back(g);}
 {Program g{"at mode"};auto&p=g.steps;p.push_back(media(T720,M720,T360,M360,1,1));bring_up(p,2,0x14);
  p.push_back(cmd({15,0,3}));p.push_back(delay(1500000));p.push_back(ldor(0x1c));p.push_back(cmd({8}));rw(p,0x46,0,3,0,1,9,512);
  p.push_back(ldor(0x2d));p.push_back(ldor(0x1e));rw(p,0x46,0,3,0,1,9,512);p.push_back(ldor(0x1c));
  p.push_back(ldcr(0));p.push_back(ldor(0x18));p.push_back(ldor(0x1c));p.push_back(waitirq());for(int i=0;i<4;i++)p.push_back(cmd({8}));
  p.push_back(Step{RESET});p.push_back(Step{READ4});v.push_back(g);}
 {Program g{"720K"};auto&p=g.steps;p.push_back(media(T144,M720,T360,M360,1,1));bring_up(p,2);p.push_back(cmd({7,0}));sense_after(p);
  rw(p,0x46,0,0,0,1,9,1024);p.push_back(cmd({15,0,79}));sense_after(p);rw(p,0x46,0,79,1,9,9,512);rw(p,0x45,0,79,1,8,9,512);
  p.push_back(ldcr(0));rw(p,0x46,0,79,1,1,1,0);p.push_back(cmd({0x4a,4}));p.push_back(ldcr(2));rw(p,0x06,0,79,1,1,1,0);rw(p,0x46,0,79,1,1,9,512);v.push_back(g);}
 {Program g{"1.44M"};auto&p=g.steps;p.push_back(media(T144,M144,T360,M360,1,1));bring_up(p,0);p.push_back(cmd({7,0}));sense_after(p);
  rw(p,0x46,0,0,0,1,18,512);rw(p,0xc6,0,0,0,17,18,2048);p.push_back(cmd({15,0,10}));sense_after(p);p.push_back(cmd({15,0,79}));sense_after(p);
  rw(p,0x46,0,79,1,18,18,512);rw(p,0x45,0,79,1,18,18,512);p.push_back(cmd({15,0,5}));sense_after(p);p.push_back(format(0,1,5,18));
  p.push_back(ldcr(2));rw(p,0x46,0,5,1,1,1,0);p.push_back(ldcr(1));rw(p,0x46,0,5,1,1,1,0);
  p.push_back(media(T720,M144,T360,M360,1,1));p.push_back(ldcr(0));rw(p,0x46,0,5,1,1,1,0);p.push_back(media(T144,MNONE,T360,M360,1,1));rw(p,0x46,0,5,1,1,1,0);
  p.push_back(media(T144,MNONE,T360,M360,0,1));rw(p,0x46,0,5,1,1,1,0);v.push_back(g);}
 {Program g{"recalibrate"};auto&p=g.steps;p.push_back(media(T144,M144,T360,M360,1,1));bring_up(p,0);p.push_back(cmd({3,0xff,0x02}));
  p.push_back(cmd({15,0,79}));sense_after(p);p.push_back(cmd({7,0}));sense_after(p);p.push_back(cmd({4,0}));rw(p,0x46,0,0,0,1,1,0);p.push_back(cmd({0x4a,0}));
  p.push_back(cmd({7,0}));sense_after(p);p.push_back(cmd({4,0}));rw(p,0x46,0,0,0,1,1,512);p.push_back(cmd({15,0,77}));sense_after(p);p.push_back(cmd({7,0}));sense_after(p);
  p.push_back(cmd({7,1}));sense_after(p);p.push_back(cmd({4,1}));v.push_back(g);}
 {Program g{"1.2M and 360K"};auto&p=g.steps;p.push_back(media(T144,M144,T12,M12));bring_up(p,0,0x2d);p.push_back(cmd({7,1}));sense_after(p);
  p.push_back(cmd({15,1,40}));sense_after(p);rw(p,0x46,1,40,1,15,15,512);p.push_back(media(T144,M144,T12,M360));p.push_back(ldcr(1));
  p.push_back(cmd({15,1,20}));sense_after(p);rw(p,0x46,1,10,0,1,9,1024);p.push_back(cmd({15,1,21}));sense_after(p);rw(p,0x46,1,10,0,1,1,0);
  p.push_back(cmd({15,1,10}));sense_after(p);rw(p,0x46,1,10,0,1,1,0);p.push_back(ldcr(2));p.push_back(cmd({15,1,20}));sense_after(p);rw(p,0x46,1,10,0,1,1,0);
  p.push_back(media(T144,M144,T12,M360,3,3,0,0,1));p.push_back(ldcr(1));rw(p,0x46,1,10,0,1,9,512);
  p.push_back(media(T144,M144,T360,M180));p.push_back(ldcr(2));p.push_back(cmd({15,1,39}));sense_after(p);rw(p,0x46,1,39,0,9,9,512);rw(p,0x46,1,39,1,1,1,0);
  p.push_back(cmd({15,1,40}));sense_after(p);v.push_back(g);}
 // One SENSE INTERRUPT STATUS after the reset, as the BIOSes of the PCS286, the PCS86 and the M396F do.
 {Program g{ONE_SENSE};auto&p=g.steps;p.push_back(media(T144,M144,T360,M360,1,1));bring_up(p,0,0x1c,1);p.push_back(cmd({7,0}));sense_after(p);p.push_back(cmd({8}));
  p.push_back(cmd({15,0,10}));sense_after(p);rw(p,0x46,0,10,0,1,18,512);v.push_back(g);}
 {Program g{"disk change"};auto&p=g.steps;p.push_back(media(T144,M144,T360,M360));bring_up(p,0);p.push_back(media(T144,M144,T360,M360,3,3,0,1));p.push_back(Step{READ7});
  p.push_back(media(T144,M144,T360,M360,3,3,0,0));p.push_back(Step{READ7});p.push_back(media(T144,M144,T360,M360,3,3,0,3));p.push_back(ldor(0x0c));p.push_back(Step{READ7});
  p.push_back(ldor(0x2d));p.push_back(Step{READ7});p.push_back(media(T144,M144,T360,M360,3,3,0,3,0,0));p.push_back(ldor(0x1c));p.push_back(Step{READ7});v.push_back(g);}
 {Program g{"at pio and special"};auto&p=g.steps;p.push_back(media(T144,M144,T720,M720));bring_up(p,0);p.push_back(cmd({7,0}));sense_after(p);p.push_back(cmd({3,0xdf,0x03}));
  rw(p,0x46,0,0,0,1,1,512);p.push_back(cmd({3,0xdf,0x02}));p.push_back(ldor(0x80));p.push_back(Step{READ7});p.push_back(ldor(0x8c));p.push_back(waitirq());for(int i=0;i<4;i++)p.push_back(cmd({8}));
  p.push_back(ldcr(2));p.push_back(cmd({7,1}));sense_after(p);rw(p,0x46,1,0,1,2,9,512);p.push_back(ldor(0x84));p.push_back(ldor(0x8c));p.push_back(ldor(0x08));p.push_back(Step{READ7});v.push_back(g);}
 // The bring-up with one SENSE INTERRUPT STATUS, then SPECIFY: each later one
 // must find the end of the seek and not a reset cause that nobody read.
 for(unsigned u=0;u<2;u++){Program g{u ? "one sense after the reset, drive B":"one sense after the reset"};auto&p=g.steps;p.push_back(media(T144,M144,T144,M144));
  bring_up(p,0,u ? 0x2d:0x1c,1);p.push_back(cmd({7,u}));sense_after(p);p.push_back(cmd({4,u}));p.push_back(cmd({15,u,10}));sense_after(p);p.push_back(cmd({8}));
  rw(p,0x46,u,10,0,1,18,512);p.push_back(cmd({7,u}));sense_after(p);v.push_back(g);}
 {Program g{"one sense after the reset, 720K, two resets"};auto&p=g.steps;p.push_back(media(T720,M720,T360,M360,1,1));bring_up(p,2,0x1c,1);p.push_back(cmd({15,0,3}));sense_after(p);
  bring_up(p,2,0x1c,1);p.push_back(cmd({7,0}));sense_after(p);rw(p,0x46,0,0,0,1,9,512);v.push_back(g);}
 return v;
}
// Random programs: a bring-up, then commands chosen with weights, any unit,
// head, cylinder, sector, EOT, transfer plan, register writes and media.
Program random_program(Rng&r,unsigned n){
 Program g{"random "+std::to_string(n)};auto&p=g.steps;
 static const unsigned dts[]={T360,T12,T720,T144};
 auto pick_media=[&](){unsigned dt=dts[r.below(4)];unsigned mt=dt==T360?(r.below(4)):dt==T12?(r.chance(2)?M12:M360):dt==T720?M720:(r.chance(2)?M144:M720);if(r.chance(12))mt=r.below(8);return std::pair<unsigned,unsigned>(dt,mt);};
 auto a=pick_media(),b=pick_media();
 p.push_back(media(a.first,a.second,b.first,b.second,r.chance(10)?r.below(4):3,r.chance(10)?r.below(4):3,r.chance(8)?r.below(4):0,0,r.chance(10)?1:0));
 static const unsigned rates[]={0,1,2,3};unsigned rate=a.second==M144||a.second==M12?0:a.first==T12&&a.second<=M360?1:2;if(r.chance(8))rate=rates[r.below(4)];
 bool base=r.chance(8);unsigned oper=r.chance(6)?(r.chance(2)?0x2d:0x0c):0x1c;
 if(base){p.push_back(Step{READ4});p.push_back(waitirq(400000));for(int i=0;i<4;i++)p.push_back(cmd({8}));p.push_back(cmd({3,0xef,0x02}));p.push_back(ldcr(rate));}
 else bring_up(p,rate,oper,r.chance(3)?1:4);
 unsigned count=4+r.below(10);unsigned pcn_hint[2]={0,0};
 static const unsigned rops[]={0x46,0x45,0x4c,0x49,0xc6,0xc5,0x66,0x42,0x51,0x59,0x5d,0x6c,0xe6,0x06};
 for(unsigned i=0;i<count;i++){
  // In PC AT mode mostly the unit of the selected drive.
  unsigned u=r.chance(5)?r.below(4):base?r.below(2):oper==0x2d?1:r.chance(4)?1:0,h=r.below(2),c=r.chance(3)?r.below(84):r.below(10);unsigned spt=18;
  unsigned sct=r.chance(8)?r.below(20):1+r.below(spt),eot=r.chance(6)?r.below(20):std::min(19u,sct+r.below(3));
  switch(r.below(20)){
   case 0:case 1:p.push_back(cmd({15,u|h<<2,c}));pcn_hint[u&1]=c;if(r.chance(4))break;sense_after(p);break;
   case 2:case 3:p.push_back(cmd({7,u}));pcn_hint[u&1]=0;if(r.chance(4))break;sense_after(p);break;
   case 4:p.push_back(cmd({8}));break;
   case 5:p.push_back(cmd({4,u|h<<2}));break;
   case 6:p.push_back(cmd({0x4a,u|h<<2}));break;
   case 7:p.push_back(cmd({3,(0xd0+0x10*r.below(3))|r.below(16),r.chance(10)?1:2}));break;
   case 8:{unsigned sc=r.chance(4)?r.below(20):1+r.below(3);p.push_back(format(u,h,r.chance(3)?r.below(84):pcn_hint[u&1],sc,r.chance(5)?r.below(4):2));break;}
   case 9:p.push_back(ldor(r.chance(3)?r.next()&255:(r.chance(2)?0x1c:0x2d)));break;
   case 10:p.push_back(ldcr(r.below(4)));break;
   case 11:p.push_back(cmd({r.next()&255}));break;
   case 12:p.push_back(Step{READ7});break;
   case 13:p.push_back(delay(r.below(200000)));break;
   default:{unsigned op=rops[r.below(14)];unsigned n=1+r.below(2);unsigned plan=r.chance(6)?0:n*512;if(r.chance(10))plan=1+r.below(600);
    p.push_back(cmd({op,u|h<<2,c,r.chance(10)?r.below(3):h,sct,r.chance(10)?r.below(4):2,eot,0x1b,(op&0x1f)==17||(op&0x1f)==25||(op&0x1f)==29?1+r.below(2):0xff},plan));}
  }
 }
 return g;
}
// ------------------------------------------------------- classification
// Each rule: a name, the data sheet reading the new module follows, and a
// test on the first differing step (s), what came before (prior), and the
// two observations (n new, q previous).
bool decode_new(unsigned b){
 if((b&0x1f)==0x06||(b&0x1f)==0x0c||(b&0x3f)==0x05||(b&0x3f)==0x09||(b&0x1f)==0x11||(b&0x1f)==0x19||(b&0x1f)==0x1d)return true;
 if(!(b&0x80)&&((b&0x1f)==0x02||(b&0x3f)==0x0a||(b&0x3f)==0x0d))return true;
 return b==3||b==4||b==7||b==8||b==15;}
// The host-visible state before step i: the mode and operations register
// the host has set up, and whether a SEEK or RECALIBRATE has not yet been
// reported by SENSE INTERRUPT STATUS (as the new module reported them).
struct Before{unsigned mode=0,oper=0;bool pending=false;bool reset_seen=false;bool at_other=false;};
Before before(const Program&g,const std::vector<Seen>&sn,size_t i){
 Before b;std::array<bool,4> pend{};
 for(size_t k=0;k<i;k++){const Step&s=g.steps[k];
  switch(s.k){
   case RESET:b.mode=0;b.oper=0;pend={};b.reset_seen=true;break;
   case LDOR:if(b.mode<2)b.mode=3;b.oper=s.v;if(!(s.v&4)){pend={};b.reset_seen=true;}break;
   case READ7:if(b.mode==0)b.mode=1;else if(b.mode>=2&&!(b.oper&0x34))b.mode=(b.oper&0x80)?2:3;break;
   case LDCR:case READ4:if(b.mode==0)b.mode=1;break;
   case PORT:if(b.mode==0&&(s.a==4||s.a==5||s.a==7))b.mode=1;break;
   case CMD:if(b.mode==0)b.mode=1;
    // A command in PC AT mode on a unit whose drive is not selected.
    if(b.mode==3&&s.b.size()>=2&&s.b[0]!=3&&s.b[0]!=8&&decode_new(s.b[0])){unsigned v=b.oper;bool ds1=!(v&2)&&!(v&1)&&(v&0x10),ds2=!(v&2)&&(v&1)&&(v&0x20);unsigned u=s.b[1]&3;if(!((ds1&&u==0)||(ds2&&u==1)))b.at_other=true;}
    if(!s.b.empty()&&(s.b[0]==7||s.b[0]==15)&&s.b.size()>=2&&sn[k].res.empty())pend[s.b[1]&3]=true;
    if(!s.b.empty()&&s.b[0]==8&&sn[k].res.size()==2)pend[sn[k].res[0]&3]=false;break;
   default:break;
  }}
 b.pending=pend[0]||pend[1]||pend[2]||pend[3];return b;
}
struct Ctx{const Program&g;size_t i;const Step&s;const Seen&n;const Seen&q;Before b;
 unsigned code()const{return s.k==CMD&&!s.b.empty()?s.b[0]:~0u;}
 bool cmd_is(unsigned op)const{return s.k==CMD&&!s.b.empty()&&(s.b[0]&0x1f)==op;}
 // The unit a step concerns: the command's, or for SENSE INTERRUPT STATUS
 // the one the previous module reported.
 unsigned unit()const{if(code()==8)return q.res.empty()?0:q.res[0]&3;if(s.k==WAITIRQ){const Step*p=prev_cmd();return p&&p->b.size()>=2?p->b[1]&3:0;}return s.b.size()>=2?s.b[1]&3:0;}
 // PC AT mode, and the operations register does not select the unit's drive.
 bool at_other_drive()const{if(b.mode!=3)return false;unsigned v=b.oper;bool ds1=!(v&2)&&!(v&1)&&(v&0x10),ds2=!(v&2)&&(v&1)&&(v&0x20);unsigned u=unit();return !((ds1&&u==0)||(ds2&&u==1));}
 const Step*prev_cmd()const{for(size_t k=i;k-->0;)if(g.steps[k].k==CMD)return &g.steps[k];return nullptr;}
};
struct Rule{int aspect;const char*name;const char*page;std::function<bool(const Ctx&)> match;};
bool data_cmd(unsigned op){op&=0x1f;return op==2||op==5||op==6||op==9||op==10||op==12||op==13||op==17||op==25||op==29;}

bool invalid(const Seen&s){return s.res.size()==1&&s.res[0]==0x80;}
// Since the last reset: the interrupt of the poll, a SENSE INTERRUPT STATUS,
// then a command other than that one.
bool causes_dropped(const Ctx&c){
 int seen=0;
 for(size_t k=0;k<c.i;k++){const Step&s=c.g.steps[k];
  if(s.k==RESET||s.k==LDOR)seen=0;
  else if(seen==0&&s.k==WAITIRQ)seen=1;
  else if(s.k==CMD&&!s.b.empty()){if(seen==1&&s.b[0]==8)seen=2;else if(seen==2&&s.b[0]!=8)seen=3;}}
 return seen==3;
}
std::vector<Rule> rules(){return {
 {0,DROPPED,"A/B p.12, p.26: a reset gives one interrupt, which one SENSE INTERRUPT STATUS clears; docs/wd37c65.md, The poll after a reset, point 4 (a reading). The previous kept the causes of the other units",
  [](const Ctx&c){return c.code()==8&&invalid(c.n)&&c.q.res.size()==2&&(c.q.res[0]&0xc0)==0xc0&&causes_dropped(c);}},
 // ------------------------------------------------------------ function
 {0,"strict command decode","C p.31-26 to 31-32 Tables 15-29 and A/B p.19 Table 24 fix every bit of the command codes but MT, MF, SK; any other code is invalid (A/B p.25). The previous decoded the low five bits",
  [](const Ctx&c){return c.s.k==CMD&&!c.s.b.empty()&&!decode_new(c.s.b[0])&&invalid(c.n);}},
 {0,"invalid after an unsensed seek or during the steps","A/B p.25: a command after a seek or recalibrate interrupt without SENSE INTERRUPT STATUS is invalid; A/B p.8 Table 2, p.24: no command but SEEK, RECALIBRATE, SENSE INTERRUPT STATUS while a drive is stepped. The previous accepted them",
  [](const Ctx&c){return c.s.k==CMD&&c.code()!=8&&invalid(c.n)&&!invalid(c.q)&&c.b.pending;}},
 {0,"reset interrupt causes come at the first poll","A/B p.12: drives are polled every 1.024 ms (2.048 ms at 250 kbit/s); the reset causes appear at the first poll, so an earlier SENSE INTERRUPT STATUS finds none. The previous raised them after half that time",
  [](const Ctx&c){return c.code()==8&&invalid(c.n)&&c.q.res.size()==2&&(c.q.res[0]&0xc0)==0xc0;}},
 {0,"PC AT mode: the operations register selects the drive","A/B p.4 (DS1, DS2 come from the operations register in PC AT mode), p.11 Table 8: a command steps, senses and reads the selected drive whatever its unit bits; with none selected there is no index, no TRACK 00, no write protect (pull-ups, A/B p.6 Figure 2). The previous worked on the unit's own drive, or reported no data",
  [](const Ctx&c){return (c.s.k==CMD||c.s.k==WAITIRQ)&&(c.at_other_drive()||c.b.at_other);}},
 {0,"no NR: units 2 and 3 and seeks past the last cylinder","A/B p.8 Table 3: NR is always 0 (no READY input). Units 2 and 3 have a PCN and select lines (A/B p.4, p.24): with no drive there, TRACK 00 never comes and the index never passes; a seek past the last cylinder ends with SE, PCN = NCN, the head at the end. The previous reported SE NR or NR",
  [](const Ctx&c){return c.s.k==CMD&&!c.q.res.empty()&&(((c.q.res[0]&0x08)&&!(c.n.res.empty()?0:(c.n.res[0]&0x08)))||(c.code()==4&&!(c.q.res[0]&0x20)));}},
 {0,"no index pulses: missing address mark","A/B p.9 Table 4: MA when the index hole has passed twice without an ID. With no disk, an empty bay or no drive selected there is no index; the module reports MA after MISSING_MARK_CLOCKS (the chip would wait). The previous reported ND at once",
  [](const Ctx&c){return c.s.k==CMD&&c.n.res.size()==7&&c.q.res.size()==7&&(c.n.res[1]&0x01)&&(c.q.res[1]&0x04)&&!(c.q.res[1]&0x01);}},
 {0,"ST0 HS is the head select","A/B p.8 Table 3: HS is the state of the head at the interrupt, the HS bit of the command; the previous took bit 0 of the H byte when it ended at once",
  [](const Ctx&c){return c.s.k==CMD&&c.n.res.size()==7&&c.q.res.size()==7&&(c.n.res[0]^c.q.res[0])==0x04&&std::equal(c.n.res.begin()+1,c.n.res.end(),c.q.res.begin()+1);}},
 {0,"end of cylinder: C, H, R, N of Table 28","A/B p.21 Table 28 (C p.31-36 Table 32) gives C+1, R 1 after the final sector; the module reports the same when the transfer goes past EOT without TC (a reading). The previous kept the final sector's ID",
  [](const Ctx&c){return c.s.k==CMD&&c.n.res.size()==7&&c.q.res.size()==7&&(c.n.res[1]&0x80)&&(c.q.res[1]&0x80)&&c.n.res[0]==c.q.res[0]&&c.n.res[2]==c.q.res[2];}},
 {0,"SCAN rules","A/B p.23 and Table 30: every byte of a sector must meet the condition, FF masks, R + STP, SN at EOT, a deleted sector without SK ends the scan as the last one (CM), with SK it is skipped (CM). The previous decided by the first differing byte, ignored deleted marks and stepped by STP 1 or 2 only",
  [](const Ctx&c){unsigned op=c.code()&0x1f;return c.s.k==CMD&&(op==17||op==25||op==29);}},
 {0,"READ A TRACK from the index","A/B p.22: every data field from the index hole, the ID compared with the ID register (ND flagged, the command goes on), CRC errors passed, the end after EOT sectors. The previous read from sector R and refused a mismatch at once",
  [](const Ctx&c){return c.cmd_is(2);}},
 {0,"FORMAT: result ID and TC","A/B p.17 Table 17 (the result ID has no meaning) and p.22 (R incremented after each sector): the module returns the last ID with R + 1; TC ends FORMAT after its sector (a reading). The previous returned the command bytes and ended with OR on TC",
  [](const Ctx&c){return c.cmd_is(13);}},
 {0,"parallel seeks end in another order","A/B p.24: seeks on several units run in parallel and each end is a cause for SENSE INTERRUPT STATUS; with the step timing of p.24 (and a SEEK or RECALIBRATE that restarts a unit being stepped) the units end in another order than in the previous",
  [](const Ctx&c){return c.code()==8&&c.n.res.size()==2&&c.q.res.size()==2&&(c.n.res[0]&0x20)&&(c.q.res[0]&0x20)&&((c.n.res[0]^c.q.res[0])&3);}},
 {0,"PCNs kept through RST and SRST","A/B p.24: the Present Cylinder Registers are cleared only by RECALIBRATE. The previous cleared them on reset",
  [](const Ctx&c){return c.code()==8&&c.n.res.size()==2&&c.q.res.size()==2&&c.n.res[0]==c.q.res[0]&&c.n.res[1]!=c.q.res[1]&&c.b.reset_seen;}},
 {0,"RECALIBRATE from the physical head position","A/B p.24: RECALIBRATE steps until TRACK 00, at most 77 pulses (SE EC); the head is where the drive left it, which differs after a reset (PCNs kept) or a seek past the last cylinder",
  [](const Ctx&c){return c.code()==8&&c.n.res.size()==2&&c.q.res.size()==2&&((c.n.res[0]^c.q.res[0])==0x50);}},
 {0,"sector search compares C, H, R and N","A/B p.14 Table 11 remarks, p.21: the four bytes are compared with each ID field, ND (WC when C differs) after two index holes; R above EOT is searched for. The previous refused some cases at once with other flags",
  [](const Ctx&c){return c.s.k==CMD&&data_cmd(c.code())&&c.n.res.size()==7&&c.q.res.size()==7&&((c.n.res[1]|c.q.res[1])&0x04);}},
 {0,"deleted data mark with TC","A/B p.21: READ DATA without SK sets CM on a deleted mark and ends after the sector, also when TC came on it. The previous ended normally when TC came first",
  [](const Ctx&c){return c.s.k==CMD&&c.n.res.size()==7&&c.q.res.size()==7&&((c.n.res[2]^c.q.res[2])&0x40);}},
 // ---------------------------------------------------------------- MSR
 {1,"drive busy bits until SENSE INTERRUPT STATUS","A/B p.24: D0B-D3B are set during a seek and cleared by SENSE INTERRUPT STATUS. The previous cleared them when the steps ended",
  [](const Ctx&c){return ((c.n.msr^c.q.msr)&0xf0)==0;}},
 // ------------------------------------------------------------- timing
 {2,"polling interval","A/B p.12: the reset interrupt comes at the first poll, 4096 MCLK (1.024 ms at 500 kbit/s, 2.048 ms at 250). The previous took 1024 controller microseconds (half)",
  [](const Ctx&c){const Step*p=c.prev_cmd();return c.s.k==WAITIRQ&&(!p||p->b[0]==8||p->b[0]==3);}},
 {2,"seek timing","A/B p.24: the first step pulse at once, SE after the last one, (16 - SRT) ms between pulses on a free-running 1 ms timer: n steps take n - 1 intervals, the first up to 1 ms short. The previous took n intervals",
  [](const Ctx&c){const Step*p=c.prev_cmd();return c.s.k==WAITIRQ&&p&&(p->b[0]==7||p->b[0]==15);}},
 {2,"data transfer timing","A/B p.13 Table 9, p.21-22: a byte every 64 MCLK from the disk, 52 MCLK for the host before overrun, the sector decided after its CRC bytes; ND after two index holes. The previous counted a byte time from each DMA completion and reported ND at once",
  [](const Ctx&c){return c.s.k==CMD&&data_cmd(c.code());}},
 // ----------------------------------------------------------- I/O error
 {3,"data register access during a transfer","the module's io_error convention, not chip behaviour: an access the chip does not take is flagged; the two modules take non-DMA bytes at different moments",
  [](const Ctx&c){return c.s.k==CMD;}},
 // ------------------------------------------------ control register read
 {4,"disk change status on bit 7","A/B p.3: with DCHGEN low the DCHG input status is placed on DB7; A/B p.4: the input is active low for an open door or a changed diskette. The module reads the status: 1 while the pin is low, 0 while it is high (a reading: the sheet does not give the level). The previous put the pin level on the bit. Nothing else of the read differs: no error flag, only bit 7 driven",
  [](const Ctx&c){return c.s.k==READ7&&(c.n.val^c.q.val)==0x80&&(c.n.val>>16)==0x80&&(c.q.val>>16)==0x80;}},
};}
int main(int argc,char**argv){Verilated::commandArgs(argc,argv);try{
 VerilatedContext ctx;Top d{&ctx};
 Side n(d),q(d);
#define BINDN(x) n.p.x=&d.n_##x;
#define BINDQ(x) q.p.x=&d.p_##x;
 PINS(BINDN) PINS(BINDQ)
 auto hold=[&](Side&s,bool on){*s.p.cold_reset=on;*s.p.reset=on;};
 Rng master{0x9e3779b97f4a7c15ULL};for(int i=1;i<argc;i++)if(std::string(argv[i]).rfind("+seed",0)==0)master.s^=std::stoull(std::string(argv[i]).substr(5))*0x2545f4914f6cdd1dULL;
 std::vector<Program> programs=suite_programs();const unsigned suite_count=unsigned(programs.size());
 bool raw=false;int raw_aspect=0;for(int i=1;i<argc;i++)if(std::string(argv[i]).rfind("+raw",0)==0){raw=true;raw_aspect=std::string(argv[i]).size()>4?argv[i][4]-48:0;}
 const unsigned random_count=argc>1&&std::string(argv[1]).rfind("+",0)!=0?std::stoul(argv[1]):90;
 for(unsigned i=0;i<random_count;i++)programs.push_back(random_program(master,i));
 std::map<std::string,unsigned> counts;std::map<std::string,std::string> example;unsigned identical=0,steps=0;uint64_t cycles=0;
 for(size_t pi=0;pi<programs.size();pi++){
  const Program&g=programs[pi];std::vector<Seen> sn,sq;
  for(int side=0;side<2;side++){
   Side&s=side?q:n;Side&o=side?n:q;hold(o,true);hold(s,true);s.cycle();s.cycle();hold(s,false);s.cycle();
   *s.p.io_valid=0;*s.p.dma_valid=0;*s.p.tc=0;*s.p.dma_complete=0;*s.p.io_rsp_ready=0;*s.p.dma_rsp_ready=0;
   s.pending=false;s.image={};s.medium={};s.deleted={};s.now=0;
   Rng data{0x1234567ULL+pi};std::vector<Seen>&out=side?sq:sn;
   for(const Step&st:g.steps){out.push_back(s.run(st,data));steps++;}
   cycles+=s.now;hold(s,true);if(raw&&raw_aspect==9)std::cout<<"PROG "<<pi<<" side "<<side<<" cycles "<<s.now<<std::endl;
  }
  bool all_same=true;
  size_t kf=0;while(kf<sn.size()&&sn[kf].same(0,sq[kf]))kf++;
  for(int aspect=0;aspect<ASPECTS;aspect++){
   // The function aspect: its first difference. The others: every
   // difference before it (at and after it they follow from it).
   std::vector<size_t> ks;
   if(aspect==0){if(kf<sn.size())ks.push_back(kf);}
   else for(size_t k=0;k<kf;k++)if(!sn[k].same(aspect,sq[k]))ks.push_back(k);
   for(size_t k:ks){
    all_same=false;Ctx c{g,k,g.steps[k],sn[k],sq[k],before(g,sn,k)};std::string cat;
    if(raw){if(aspect==raw_aspect){std::cout<<"DIFF "<<aspect_names[aspect]<<" "<<g.name<<" step "<<k<<": "<<show(g.steps[k])<<"\n new:      "<<show(sn[k])<<"\n previous: "<<show(sq[k])<<"\n";
     std::cout<<"   setup "<<show(g.steps[0])<<"\n";for(size_t j=k>5?k-5:0;j<k;j++)std::cout<<"   before "<<show(g.steps[j])<<" | "<<show(sn[j])<<" | "<<show(sq[j])<<"\n";}continue;}
    for(const Rule&r:rules())if(r.aspect==aspect&&r.match(c)){cat=r.name;break;}
    if(cat.empty()){
     std::ostringstream m;m<<"unexplained difference ("<<aspect_names[aspect]<<") in "<<g.name<<" step "<<k<<": "<<show(g.steps[k])<<"\n new:      "<<show(sn[k])<<"\n previous: "<<show(sq[k])<<"\n setup "<<show(g.steps[0])<<"\n before:";
     for(size_t j=0;j<k;j++)m<<"\n  "<<show(g.steps[j])<<" | "<<show(sn[j])<<" | "<<show(sq[j]);
     throw std::runtime_error(m.str());
    }
    cat=std::string(aspect_names[aspect])+": "+cat;
    counts[cat]++;if(!example.count(cat))example[cat]=g.name+" step "+std::to_string(k)+": "+show(g.steps[k])+" | new "+show(sn[k])+" | previous "+show(sq[k]);
   }
  }
  if(all_same)identical++;
  // The reference has the behaviour of before issue 58: this flow must tell the two apart.
  if(g.name==ONE_SENSE&&!raw&&!counts.count(std::string(aspect_names[0])+": "+DROPPED))
   throw std::runtime_error("one SENSE after a reset: no difference from the reference in the causes left over");
 }
 std::cout<<"{\"passed\":true,\"programs\":"<<programs.size()<<",\"suite_programs\":"<<suite_count<<",\"random_programs\":"<<random_count<<",\"steps\":"<<steps
  <<",\"cycles\":"<<cycles<<",\"identical_programs\":"<<identical<<",\"first_differences\":{";
 bool first=true;for(auto&[k,v]:counts){std::cout<<(first?"":",")<<"\""<<k<<"\":"<<v;first=false;}
 std::cout<<"},\"rules\":[";first=true;for(const Rule&r:rules()){std::cout<<(first?"":",")<<"{\"name\":\""<<r.name<<"\",\"data_sheet\":\""<<r.page<<"\"}";first=false;}
 std::cout<<"],\"examples\":{";first=true;for(auto&[k,v]:example){std::string e;for(char ch:v)e+=ch=='"'?'\'':ch;std::cout<<(first?"":",")<<"\""<<k<<"\":\""<<e<<"\"";first=false;}
 std::cout<<"},\"physical_hardware_validated\":false}\n";return 0;
}catch(const std::exception&e){std::cerr<<e.what()<<'\n';return 2;}}
