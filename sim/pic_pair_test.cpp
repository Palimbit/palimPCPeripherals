// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// Master/slave pair of palim_pic8259_core (CASCADE=1) wired as on the IBM PC
// AT and initialised with the AT BIOS sequence (master 11h 08h 04h 01h, slave
// 11h 70h 02h 01h). The test is the board: each INTA pulse goes to both chips,
// the vector is taken from the single chip that sets rsp_drive, and two or no
// drivers are reported. Expectations come from the Intel 8259A data sheet
// (231468-003) and the IBM 5170 Technical Reference (6280070), not from any
// other implementation.
#include "Vpic_pair_lab.h"
#include "verilated.h"
#include <cstdint>
#include <iostream>
#include <stdexcept>
#include <string>
unsigned checks=0,cases=0;
void need(bool b,const std::string&s){checks++;if(!b)throw std::runtime_error(s);}
struct Resp{unsigned rdata;bool error,drive;};
struct Ack{int vector;unsigned drivers;bool cas_drive;unsigned cas;unsigned m_vector,s_vector;};
static const bool M=false,S=true;
static const unsigned at_order[15]={0,1,8,9,10,11,12,13,14,15,3,4,5,6,7};
unsigned at_vector(unsigned n){return n<8?0x08+n:0x70+n-8;}
struct Pair{
 VerilatedContext c;Vpic_pair_lab d{&c};uint64_t cycles=0;unsigned pins_now=0;
 long at=-1;unsigned pins_then=0; // the lines change `at` clocks from now, in the middle of an access
 void cycle(){if(at>=0&&at--==0)d.irq=pins_then;d.clk=0;d.eval();c.timeInc(1);d.clk=1;d.eval();c.timeInc(1);d.clk=0;d.eval();cycles++;}
 Pair(){d.bus_reset=1;cycle();d.bus_reset=0;cycle();}
 void request(bool chip,bool wr,unsigned a,unsigned v,bool ack){
  if(chip==M){d.m_valid=1;d.m_write=wr;d.m_address=a;d.m_wdata=v;d.m_inta=ack;}
  else{d.s_valid=1;d.s_write=wr;d.s_address=a;d.s_wdata=v;d.s_inta=ack;}
 }
 Resp take(bool chip){
  if(chip==M){need(d.m_rsp_valid,"master reply");return {d.m_rdata,bool(d.m_error),bool(d.m_rsp_drive)};}
  need(d.s_rsp_valid,"slave reply");return {d.s_rdata,bool(d.s_error),bool(d.s_rsp_drive)};
 }
 void drain(){d.m_rsp_ready=1;d.s_rsp_ready=1;cycle();d.m_rsp_ready=0;d.s_rsp_ready=0;}
 unsigned io(bool chip,bool wr,unsigned a,unsigned v=0){
  request(chip,wr,a,v,false);d.eval();need(chip==M?d.m_ready:d.s_ready,"PIC request ready");cycle();d.m_valid=0;d.s_valid=0;
  Resp r=take(chip);need(!(chip==M?d.m_rsp_inta:d.s_rsp_inta)&&!r.drive,"register reply is not a vector");drain();return r.rdata|(unsigned(r.error)<<8);
 }
 void wr(bool chip,unsigned a,unsigned v,const char*what="supported command"){need(io(chip,true,a,v)==0,std::string(what)+(chip==M?" (master ":" (slave ")+std::to_string(a)+","+std::to_string(v)+")");}
 unsigned rd(bool chip,unsigned a){return io(chip,false,a);}
 unsigned irr(bool chip){wr(chip,0,0x0a);return rd(chip,0);}
 unsigned isr(bool chip){wr(chip,0,0x0b);unsigned v=rd(chip,0);wr(chip,0,0x0a);return v;}
 void pins(unsigned v){pins_now=v;d.irq=v;cycle();cycle();}
 void release(){d.inta_end=1;cycle();d.inta_end=0;}
 // One INTA pulse to the chips the board selects (normally both).
 void pulse(bool to_m,bool to_s,Resp&m,Resp&s){
  if(to_m)request(M,false,0,0,true);if(to_s)request(S,false,0,0,true);d.eval();
  need((!to_m||d.m_ready)&&(!to_s||d.s_ready),"INTA request ready");cycle();d.m_valid=0;d.s_valid=0;d.m_inta=0;d.s_inta=0;
  m={255,false,false};s={255,false,false};if(to_m)m=take(M);if(to_s)s=take(S);drain();
 }
 Ack second(){
  Resp m,s;bool cd=d.cas_drive;unsigned cv=d.cas;pulse(true,true,m,s);need(!m.error&&!s.error,"second INTA accepted");
  need(d.cas_drive==cd&&(!cd||d.cas==cv),"CAS held through the second pulse");
  Ack a{-1,unsigned(m.drive)+unsigned(s.drive),cd,cv,m.drive?m.rdata:256u,s.drive?s.rdata:256u};
  if(a.drivers==1)a.vector=m.drive?m.rdata:s.rdata;
  release();need(!d.cas_drive&&d.cas==0,"CAS low after the second pulse");return a;
 }
 Ack ack(){
  Resp m,s;pulse(true,true,m,s);need(!m.error&&!s.error&&!m.drive&&!s.drive,"first INTA puts nothing on the data bus");
  need(d.cas_drive||d.cas==0,"CAS low when not driven");release();return second();
 }
 void serve(unsigned n){
  Ack a=ack();need(a.drivers<2,"two vector drivers for IRQ"+std::to_string(n));
  if(n>=8){need(a.drivers==1&&a.s_vector==at_vector(n)&&a.cas_drive&&a.cas==2,"slave vector for IRQ"+std::to_string(n));
   need((d.m_isr&4)&&(d.s_isr&(1U<<(n-8))),"slave service sets master IS2 and slave IS bit");}
  else{need(a.drivers==1&&a.m_vector==at_vector(n)&&!a.cas_drive,"master vector for IRQ"+std::to_string(n));
   need(d.m_isr&(1U<<n),"master IS bit");}
 }
 void eoi(unsigned n){if(n>=8)wr(S,0,0x20);wr(M,0,0x20);}
 void init_at(unsigned m3=0x04,unsigned s3=0x02,unsigned m4=0x01,unsigned s4=0x01){
  pins(0);const char*w="IBM AT initialization";
  wr(M,0,0x11,w);wr(M,1,0x08,w);wr(M,1,m3,w);wr(M,1,m4,w);
  wr(S,0,0x11,w);wr(S,1,0x70,w);wr(S,1,s3,w);wr(S,1,s4,w);
  need(d.m_initialized&&d.s_initialized&&d.m_imr==0&&d.s_imr==0&&d.m_isr==0&&d.s_isr==0&&!d.cpu_int,w);
 }
 unsigned poll(bool chip){wr(chip,0,0x0c);return rd(chip,0);}
 // Slave request `first` waits; `second` rises k clocks from the first OCW3,
 // or with it when k<0. Both chips are polled, then INT is served while it is
 // high. True if each request was reported once.
 bool served(bool special_mask,bool slave_eoi,unsigned first,unsigned second,long k){
  unsigned got[8]={};const unsigned both=1U<<first|1U<<second;
  init_at();if(special_mask)wr(S,0,0x68);
  pins((k<0?both:1U<<first)<<8);if(k>=0){at=k;pins_then=both<<8;}
  need(poll(M)==0x82,"master poll reports IR2");unsigned v=poll(S);need((v&0xf8)==0x80,"slave poll reports a request");got[v&7]++;
  if(slave_eoi)wr(S,0,0x20);wr(M,0,0x20);for(unsigned n=0;n<40;n++)cycle();
  for(unsigned n=0;n<4&&d.cpu_int;n++){Ack a=ack();need(a.drivers==1&&(a.vector&0xf8)==0x70,"slave vector after the polls");got[a.vector&7]++;
   if(slave_eoi)wr(S,0,0x20);wr(M,0,0x20);cycle();cycle();}
  for(unsigned n=0;n<8;n++)if(got[n]!=(both>>n&1))return false;
  return true;
 }
};
int main(){try{
 Pair p;
 // IBM 5170 POST sequence; IMR cleared by ICW1 (data sheet p.10 b).
 p.init_at();need(p.rd(M,1)==0&&p.rd(S,1)==0&&p.irr(M)==0&&p.irr(S)==0,"IBM AT initialization: IMR and IRR");cases++;
 // ICW3 is a separate step: without it the chip still waits for ICW4 (Figure 6).
 p.pins(0);p.wr(M,0,0x11);p.wr(M,1,0x08);p.wr(M,1,0x01);need(!p.d.m_initialized,"ICW3 step precedes ICW4");
 need(p.io(M,true,0,0x20)==256&&!p.d.m_initialized,"OCW2 before ICW4 is rejected");p.wr(M,1,0x01);need(p.d.m_initialized,"ICW4 after ICW3");cases++;
 // Vectors for IRQ0-15: master drives non-cascaded levels, the slave addressed by CAS=2 drives IRQ8-15.
 for(unsigned n=0;n<16;n++){if(n==2)continue;
  p.init_at();p.pins(1U<<n);need(p.d.cpu_int,"INT for IRQ"+std::to_string(n));p.serve(n);
  if(n>=8){need(p.d.m_isr==4&&p.d.s_isr==(1U<<(n-8)),"only IS2 and the slave level");p.wr(S,0,0x20);
   need(p.d.s_isr==0&&p.d.m_isr==4,"EOI to the slave leaves master IS2");p.wr(M,0,0x20);}
  else{need(p.d.m_isr==(1U<<n)&&p.d.s_isr==0,"only the master level");p.wr(M,0,0x20);}
  need(p.d.m_isr==0&&p.d.s_isr==0&&!p.d.cpu_int,"EOI clears service");cases++;
 }
 // Unaddressed slave: a higher master level is served first, the slave keeps its request.
 p.init_at();p.pins(0x101);p.serve(0);need(p.d.s_isr==0&&(p.d.s_irr&1),"unaddressed slave keeps its request");
 p.wr(M,0,0x20);p.serve(8);p.eoi(8);cases++;
 // Every combination of the fifteen IRQs: served in AT priority order 0,1,8-15,3-7.
 for(unsigned combo=1;combo<32768;combo++){
  unsigned mask=(combo&3)|((combo>>2)<<3);p.init_at();p.pins(mask);
  for(unsigned k=0;k<15;k++){unsigned n=at_order[k];if(!(mask&(1U<<n)))continue;need(p.d.cpu_int,"pending IRQ raises INT");p.serve(n);p.eoi(n);}
  need(!p.d.cpu_int&&p.d.m_isr==0&&p.d.s_isr==0,"all combinations served once");cases++;
 }
 // Nesting across the chips (fully nested mode).
 p.init_at();p.pins(1U<<3);p.serve(3);p.pins(p.pins_now|0x100);need(p.d.cpu_int,"IRQ8 preempts IRQ3 through IR2");p.serve(8);
 need(p.d.m_isr==0x0c&&p.d.s_isr==1,"nested IS bits on both chips");
 p.pins(p.pins_now|0x200);need(!p.d.s_int&&!p.d.cpu_int,"IRQ9 blocked by slave IS0");
 p.pins(p.pins_now|0x002);need(p.d.cpu_int,"IRQ1 preempts IRQ8");p.serve(1);p.wr(M,0,0x20);need(p.d.m_isr==0x0c,"non-specific EOI clears the highest master level");
 p.wr(S,0,0x20);need(p.d.s_isr==0&&p.d.s_int&&!p.d.cpu_int,"slave in service on master IS2 masks its own further requests");
 p.wr(M,0,0x62);need(p.d.m_isr==0x08&&p.d.cpu_int,"specific EOI 62h releases IR2");p.serve(9);
 p.wr(S,0,0x61);p.wr(M,0,0x62);need(p.d.m_isr==0x08&&p.d.s_isr==0,"specific EOIs on both chips");
 p.wr(M,0,0x20);need(p.d.m_isr==0,"IRQ3 ended last");cases++;
 // A higher slave level while a lower one is in service: blocked by IS2 in normal nesting...
 p.init_at();p.pins(0x200);p.serve(9);p.pins(0x300);need(p.d.s_int&&!p.d.cpu_int,"normal nesting: slave locked out while IS2");
 p.eoi(9);need(p.d.cpu_int,"IRQ8 after both EOIs");p.serve(8);p.eoi(8);cases++;
 // ...and accepted in special fully nested mode (master ICW4 11h), data sheet p.18.
 p.init_at(0x04,0x02,0x11,0x01);p.pins(0x200);p.serve(9);p.pins(0x300);need(p.d.cpu_int,"SFNM: higher slave level reaches the CPU while IS2");
 p.serve(8);need(p.d.m_isr==4&&p.d.s_isr==3,"SFNM nests inside the slave");
 p.wr(S,0,0x20);need(p.isr(S)==2,"SFNM: slave ISR not empty, no master EOI");p.wr(S,0,0x20);need(p.isr(S)==0,"SFNM: slave ISR empty");p.wr(M,0,0x20);
 need(p.d.m_isr==0,"SFNM: master EOI last");
 p.pins(0x10);p.serve(4);p.pins(0);p.pins(0x10);need(!p.d.cpu_int,"SFNM keeps normal nesting on inputs without a slave");p.wr(M,0,0x20);need(p.d.cpu_int,"SFNM: new IR4 edge after EOI");p.serve(4);p.wr(M,0,0x20);cases++;
 // Masks on both chips; IRR is not affected by IMR (p.17).
 p.init_at();p.wr(M,1,0x04);p.pins(0x100);need(p.d.s_int&&!p.d.cpu_int&&(p.irr(M)&4),"master IMR bit 2 masks the slave");
 p.wr(M,1,0x00);need(p.d.cpu_int,"unmasked IR2");p.serve(8);p.eoi(8);
 p.init_at();p.wr(S,1,0x01);p.pins(0x300);need(p.irr(S)==3&&p.d.cpu_int,"slave IMR leaves IRR");p.serve(9);
 need(p.rd(S,1)==1&&p.rd(M,1)==0,"IMR reads");p.eoi(9);p.wr(S,1,0);p.serve(8);p.eoi(8);
 p.init_at();p.wr(S,1,0xff);p.pins(0xff00);need(!p.d.s_int&&!p.d.cpu_int,"all slave levels masked");cases++;
 // IRR/ISR status reads on both chips.
 p.init_at();p.pins(0x0418);need(p.irr(M)==0x1c&&p.irr(S)==0x04,"IRR reads on both chips");p.serve(10);
 need(p.isr(M)==0x04&&p.isr(S)==0x04&&p.irr(S)==0&&p.irr(M)==0x18,"ISR reads on both chips");p.eoi(10);p.serve(3);p.wr(M,0,0x20);p.serve(4);p.wr(M,0,0x20);cases++;
 // Default level 7 (p.7, p.18): a withdrawn master request gives 0Fh without IS7 or CAS.
 p.init_at();p.pins(0x10);need(p.d.cpu_int,"transient IRQ4");p.pins(0);
 {Ack a=p.ack();need(a.drivers==1&&a.m_vector==0x0f&&!a.cas_drive&&p.d.m_isr==0,"spurious IR7 from the master");}
 // A request withdrawn before any first INTA is a master default IR7 too, slave silent.
 p.init_at();p.pins(0x200);need(p.d.cpu_int,"transient IRQ9");p.pins(0);
 {Ack a=p.ack();need(a.drivers==1&&a.m_vector==0x0f&&!a.cas_drive&&p.d.m_isr==0&&p.d.s_isr==0,"withdrawn slave request before INTA: master IR7");}
 // The slave freezes later than the master (asynchronous window): slave default IR7 = 77h, IS2 set, slave IS clear.
 p.init_at();p.pins(0x200);
 {Resp m,s;p.pulse(true,false,m,s);need(p.d.cas_drive&&p.d.cas==2&&p.d.m_isr==4,"master selects IR2");p.pins(0);
  p.pulse(false,true,m,s);need(!s.drive&&!s.error,"slave first pulse");p.release();Ack a=p.second();
  need(a.drivers==1&&a.s_vector==0x77&&p.d.s_isr==0&&p.d.m_isr==4,"spurious IR15 from the slave");p.wr(M,0,0x20);need(p.d.m_isr==0,"master EOI after spurious IR15");}
 cases++;
 // Poll on each chip (p.16): read acts as acknowledge, I bit and level.
 p.init_at();p.pins(0x0800);p.wr(M,0,0x0c);need(p.rd(M,0)==0x82&&p.d.m_isr==4,"master poll reports IR2");
 p.wr(S,0,0x0c);need(p.rd(S,0)==0x83&&p.d.s_isr==8,"slave poll reports level 3");p.wr(S,0,0x0c);need(p.rd(S,0)==0,"slave poll with nothing pending");
 p.eoi(11);need(!p.d.cpu_int,"polled request consumed");cases++;
 // Both chips polled while another slave request waits or comes: INT of the slave
 // falls after the poll read, so the edge triggered master sees that request.
 {unsigned lost[3]={};const long clocks=25;
  for(long k=0;k<clocks;k++,cases+=3){lost[0]+=!p.served(false,true,2,1,k);lost[1]+=!p.served(true,true,2,3,k);lost[2]+=!p.served(true,false,2,3,k);}
  need(!lost[0]&&!lost[1]&&!lost[2],"request lost during the polls, of "+std::to_string(clocks)+": higher level "+std::to_string(lost[0])+
   ", special mask mode "+std::to_string(lost[1])+", there without EOI of the slave "+std::to_string(lost[2]));
  need(p.served(false,true,1,2,-1),"polls: lower request that waited");
  need(p.served(true,true,2,3,-1),"polls: special mask mode, request that waited");
  need(p.served(true,false,2,3,-1),"polls: special mask mode without EOI of the slave, request that waited");
  p.init_at();p.pins(0x0400);need(p.poll(M)==0x82&&p.poll(S)==0x82,"polls: one request");
  need(!p.d.cpu_int&&!p.d.s_int,"INT low after the polls");p.eoi(10);p.cycle();need(!p.d.cpu_int,"nothing left after the EOI");cases+=4;}
 // AEOI on master and slave (ICW4 03h; 1985 and later parts, p.15).
 p.init_at(0x04,0x02,0x03,0x03);p.pins(0x0400);{Ack a=p.ack();need(a.drivers==1&&a.s_vector==0x72&&p.d.m_isr==0&&p.d.s_isr==0,"AEOI on both chips at the second pulse release");}
 // Rotation in AEOI (OCW2 80h) on the slave: a sequence it did not answer does not rotate it.
 p.init_at(0x04,0x02,0x03,0x03);p.wr(S,0,0x80);p.pins(0x8201);
 {Ack a=p.ack();need(a.drivers==1&&a.m_vector==0x08,"AEOI IRQ0 first");a=p.ack();need(a.drivers==1&&a.s_vector==0x71,"unaddressed slave does not rotate on AEOI");
  a=p.ack();need(a.drivers==1&&a.s_vector==0x77,"rotated slave serves IRQ15");}cases++;
 // Buffered mode (p.11, p.18): ICW4 M/S gives the role, master 0Dh, slave 09h.
 p.pins(0);p.wr(M,0,0x11);p.wr(M,1,0x08);p.wr(M,1,0x04);p.wr(M,1,0x0d);p.wr(S,0,0x11);p.wr(S,1,0x70);p.wr(S,1,0x02);p.wr(S,1,0x09);
 p.pins(0x2000);p.serve(13);p.eoi(13);
 p.pins(0);p.wr(S,0,0x11);p.wr(S,1,0x70);p.wr(S,1,0x02);p.wr(S,1,0x0d);p.pins(0x0200);
 {Ack a=p.ack();need(a.drivers==0&&p.d.s_isr==2,"ICW4 M/S=1 makes the SP=0 chip a master");}cases++;
 // Negative controls: wrong programming must show.
 p.init_at(0x04,0x03);p.pins(0x100);
 {Ack a=p.ack();need(a.drivers==0&&a.cas_drive&&a.cas==2,"wrong slave ID: no chip drives the vector");need(p.d.s_isr==0&&(p.d.s_irr&1)&&p.d.m_isr==4,"wrong slave ID: slave not serviced");}
 p.init_at(0x00,0x02);p.pins(0x100);
 {Ack a=p.ack();need(a.drivers==1&&a.m_vector==0x0a&&!a.cas_drive&&p.d.s_isr==0,"master ICW3 without IR2: master supplies 0Ah");}
 p.init_at(0x04,0x00);p.pins(0x08);
 {Ack a=p.ack();need(a.drivers==2&&a.m_vector==0x0b&&a.s_vector==0x77,"slave ID 0 matches idle CAS: two drivers");}
 p.pins(0);p.wr(S,0,0x11);p.wr(S,1,0x70);p.wr(S,1,0x02);need(p.io(S,true,1,0x11)==256&&!p.d.s_initialized,"SFNM rejected in a slave");
 need(p.io(S,true,0,0x10)==256&&!p.d.s_initialized,"IC4=0 (MCS-80) still rejected");cases++;
 std::cout<<"{\"passed\":true,\"cases\":"<<cases<<",\"property_checks\":"<<checks<<",\"irq_combinations\":32767,\"cycles\":"<<p.cycles<<"}\n";return 0;
 }catch(const std::exception&e){std::cerr<<e.what()<<'\n';return 2;}}
