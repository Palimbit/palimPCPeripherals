// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
#include "Vcpu_pic_lab.h"
#include "verilated.h"
#include <iostream>
#include <stdexcept>
#include <string>
unsigned checks=0,cases=0;
void need(bool b,const std::string&s){checks++;if(!b)throw std::runtime_error(s);}
struct Lab{
 VerilatedContext c;Vcpu_pic_lab d{&c};
 void cycle(){d.clk=0;d.eval();c.timeInc(1);d.clk=1;d.eval();c.timeInc(1);d.clk=0;d.eval();}
 Lab(){d.bus_reset=1;cycle();d.bus_reset=0;}
 unsigned io(bool wr,unsigned addr,unsigned value=0,bool ack=false,unsigned stall=0){
  d.valid=1;d.write=wr;d.address=addr;d.wdata=value;d.inta=ack;d.rsp_ready=0;d.eval();need(d.ready,"PIC request ready");cycle();d.valid=0;
  unsigned r=d.rdata|(unsigned(d.error)<<8),ops=d.operations,acks=d.acknowledges;
  for(unsigned i=0;i<stall;i++){cycle();need(d.rsp_valid&&!d.ready&&(d.rdata|(unsigned(d.error)<<8))==r&&d.operations==ops&&d.acknowledges==acks,"held PIC reply has one effect");}
  need(d.rsp_valid&&d.rsp_inta==ack,"PIC reply ownership");d.rsp_ready=1;cycle();d.rsp_ready=0;return r;
 }
 void wr(unsigned a,unsigned v){need(io(true,a,v)==0,"supported command");}
 unsigned rd(unsigned a){return io(false,a);}
 void pins(unsigned v){d.irq=v;cycle();cycle();}
 void init(unsigned base=0xd8,bool level=false,bool aeoi=false){pins(0);wr(0,level?0x1b:0x13);wr(1,base);wr(1,aeoi?3:9);need(d.initialized&&d.imr==0&&d.isr==0,"ICW single8086 initialization");}
 void release(){d.inta_end=1;cycle();d.inta_end=0;}
 unsigned ack1(){unsigned r=io(false,0,0,true,7);need(r==255&&d.ack_phase==1,"first INTA has no vector");release();return r;}
 unsigned ack2(){unsigned r=io(false,0,0,true,5);need(d.ack_phase==2,"second INTA waits for release");release();return r;}
};
int main(){try{
 Lab l;need(l.rd(0)==511&&!l.d.interrupt_request,"explicit power-on uninitialized policy");
 // Independent fixed-priority oracle: all 256 masks x all 256 input combinations.
 for(unsigned mask=0;mask<256;mask++)for(unsigned pins=0;pins<256;pins++){
  l.init();l.wr(1,mask);l.pins(pins);unsigned eligible=pins&~mask&255,expected=7;bool found=false;
  for(unsigned i=0;i<8;i++)if(eligible&(1U<<i)){expected=i;found=true;break;}
  need(bool(l.d.interrupt_request)==found&&l.rd(1)==mask&&l.rd(0)==pins,"all masks and IRR do not hide masked requests");
  l.ack1();need(l.d.isr==(found?(1U<<expected):0U),"first INTA sets only selected ISR or no spurious ISR");
  need(l.ack2()==(0xd8|expected),"second INTA vector and priority");
  l.wr(0,0x20);need(l.d.isr==0,"non-specific EOI clears service");cases++;
 }
 for(unsigned bottom=0;bottom<8;bottom++)for(unsigned pins=1;pins<256;pins++){
  l.init(0x27);l.wr(0,0xc0|bottom);l.pins(pins);unsigned winner=7;
  for(unsigned i=1;i<=8;i++){unsigned n=(bottom+i)&7;if(pins&(1<<n)){winner=n;break;}}
  l.ack1();need(l.ack2()==(0x20|winner),"all rotated priorities and vector alignment");cases++;
 }
 // Normal nesting: same/lower blocked, higher can preempt, specific EOI order.
 l.init();l.pins(0x10);l.ack1();need(l.ack2()==0xdc,"IRQ4 vector");l.pins(0x12);need(l.d.interrupt_request,"higher IRQ1 preempts ISR4");l.ack1();need(l.ack2()==0xd9&&l.d.isr==0x12,"nested ISR bits");
 l.pins(0x54);need(!l.d.interrupt_request,"lower priorities blocked by nested ISR1");l.wr(0,0x61);need(l.d.isr==16&&l.d.interrupt_request,"specific EOI releases highest for pending IRQ2");l.ack1();need(l.ack2()==0xda,"pending higher than remaining ISR");l.wr(0,0x62);l.wr(0,0x64);
 l.init();l.pins(0x10);l.ack1();l.ack2();l.pins(0x50);l.wr(1,16);need(!l.d.interrupt_request,"normal mask does not remove ISR priority block");l.wr(0,0x68);need(l.d.interrupt_request,"special mask ignores masked in-service level");l.wr(0,0x20);need(l.d.isr==16,"special mask non-specific EOI skips masked ISR");l.wr(0,0x64);need(l.d.isr==0,"specific EOI still clears masked ISR");
 // Edge latch remains consumed until another low-high, level mode retriggers.
 l.init();l.pins(1);l.ack1();l.ack2();l.wr(0,0x20);need(!l.d.interrupt_request,"held edge cannot retrigger after EOI");l.pins(0);l.pins(1);need(l.d.interrupt_request,"fresh edge rearms request");
 l.init(8,true);l.pins(1);l.ack1();l.ack2();l.wr(0,0x20);need(l.d.interrupt_request,"level mode reasserts while high");
 l.init(0x80);l.pins(2);need(l.d.interrupt_request,"transient request");l.pins(0);l.ack1();need(l.d.isr==0&&l.ack2()==0x87,"withdrawn request yields spurious IRQ7 without ISR");
 // AEOI at physical second-pulse release, not request/response acceptance.
 l.init(0x50,false,true);l.wr(0,0x80);l.pins(3);l.ack1();need(l.io(false,0,0,true)==0x50&&l.d.isr==1&&l.d.ack_phase==2,"AEOI retains ISR during second pulse");l.release();need(l.d.isr==0&&l.d.interrupt_request,"AEOI release clears ISR and rotates to pending IRQ1");l.ack1();need(l.ack2()==0x51,"auto rotation served next pending level");
 // Late higher IRQ cannot replace latched vector between pulses.
 l.init();l.pins(64);l.ack1();l.pins(65);need(l.ack2()==0xde&&l.d.interrupt_request,"frozen selected vector and late higher IRQ");
 // OCW3 IRR/ISR read latch and polling once; reading regular status has no ack.
 l.init();l.pins(8);l.wr(0,0x0c);need(l.rd(0)==0x83&&l.d.isr==8,"poll read accepts pending IRQ");need(l.rd(0)==0,"poll consumed once and IRR default retained");l.wr(0,0x0b);need(l.rd(0)==8&&l.rd(0)==8,"ISR read selection retained");l.wr(0,0x0a);need(l.rd(0)==0&&l.d.isr==8,"reading IRR is not EOI");l.wr(0,0xa0);need(l.d.isr==0,"rotate non-specific EOI");
 // Poll: "Interrupt is frozen from WR to RD" (8259A data sheet p.16).
 l.init();l.pins(8);l.wr(0,0x0c);l.pins(9);need(l.rd(0)==0x83&&l.d.isr==8,"poll result frozen at the OCW3 write");l.wr(0,0x0c);need(l.rd(0)==0x80&&l.d.isr==9,"later request reported by the next poll");
 l.init();l.wr(0,0x0c);l.pins(4);need(l.rd(0)==0&&l.d.isr==0&&l.d.interrupt_request,"request after an empty poll write is not taken");
 l.init();l.pins(8);l.wr(0,0x0c);l.pins(0);need(l.rd(0)==0x83&&l.d.isr==8,"withdrawn request still reported by the frozen poll");cases+=3;
 // Error policies and reset draining, distinct from real unsupported modes.
 l.init();need(l.io(true,0,0x11)==256&&!l.d.initialized,"cascade rejected explicitly");l.init();need(l.io(true,0,0x12)==256,"MCS-80 profile rejected");l.init();l.wr(0,0x13);l.wr(1,8);need(l.io(true,1,0x11)==256&&!l.d.initialized,"SFNM rejected explicitly");
 // Hold VALID through a pending first INTA: cannot count as a second pulse.
 l.init();l.pins(4);l.d.valid=1;l.d.inta=1;l.d.write=0;l.cycle();unsigned acks=l.d.acknowledges;
 for(unsigned i=0;i<13;i++){l.cycle();need(l.d.rsp_valid&&!l.d.ready&&l.d.ack_phase==1&&l.d.acknowledges==acks,"held INTA request has one phase effect");}
 l.d.valid=0;l.d.rsp_ready=1;l.cycle();l.d.rsp_ready=0;l.release();
 l.d.system_reset=1;l.cycle();need(!l.d.initialized&&l.d.isr==0&&l.d.ack_phase==0,"warm reset aborts a half-completed pair");l.d.system_reset=0;
 need(l.io(false,0,0,true)==511&&l.d.ack_phase==0,"second pulse cannot reuse vector after reset");
 l.init();l.wr(1,0xa5);l.d.valid=1;l.d.write=0;l.d.inta=0;l.d.address=1;l.cycle();l.d.valid=0;l.d.system_reset=1;l.cycle();need(l.d.rsp_valid&&l.d.rdata==0xa5&&!l.d.initialized&&!l.d.ready,"warm reset preserves accepted snapshot");l.d.system_reset=0;l.d.rsp_ready=1;l.cycle();l.d.rsp_ready=0;
 std::cout<<"{\"passed\":true,\"cases\":"<<cases<<",\"property_checks\":"<<checks<<",\"mask_irq_combinations\":65536,\"rotated_combinations\":2040}\n";return 0;
 }catch(const std::exception&e){std::cerr<<e.what()<<'\n';return 2;}}
