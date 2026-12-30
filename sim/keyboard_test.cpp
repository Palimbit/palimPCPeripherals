// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
#include "Vcpu_keyboard_lab.h"
#include "verilated.h"
#include <iostream>
#include <stdexcept>
#include <string>
unsigned checks=0,cases=0;
void need(bool b,const std::string&s){checks++;if(!b)throw std::runtime_error(s);}
struct Lab{
 VerilatedContext c;Vcpu_keyboard_lab d{&c};unsigned cycles=0,resets=0,last_transition=0;bool observe=false,old_clock=true,old_data=true;
 void cycle(){d.clk=0;d.eval();c.timeInc(1);d.clk=1;d.eval();c.timeInc(1);d.clk=0;d.eval();cycles++;if(d.qualified_reset)resets++;
  if(observe&&(d.tx_clock_probe!=old_clock||d.tx_data_probe!=old_data)){
   need(cycles-last_transition>=240,"keyboard sender minimum5us transition separation");need(!(d.tx_clock_probe!=old_clock&&d.tx_data_probe!=old_data),"keyboard sender no simultaneous line transitions");last_transition=cycles;
  }
  old_clock=d.tx_clock_probe;old_data=d.tx_data_probe;}
 void wait(unsigned n){for(unsigned i=0;i<n;i++)cycle();}
 Lab(){d.external_clock=d.external_data=1;d.cold_reset=1;cycle();d.cold_reset=0;}
 unsigned io(bool w,unsigned a,unsigned v=0,unsigned stall=0){d.valid=1;d.write=w;d.address=a;d.wdata=v;d.rsp_ready=0;d.eval();need(d.ready,"keyboard port ready");cycle();d.valid=0;unsigned r=d.rdata|(unsigned(d.error)<<8);for(unsigned i=0;i<stall;i++){cycle();need(d.rsp_valid&&(d.rdata|(unsigned(d.error)<<8))==r,"held key snapshot");}d.rsp_ready=1;cycle();d.rsp_ready=0;return r;}
 void host(unsigned code,bool pressed){unsigned end=cycles+20000;d.event_code=code;d.event_pressed=pressed;d.event_valid=1;d.eval();while(!d.event_ready&&cycles<end)cycle();need(d.event_ready,"host event watchdog");cycle();d.event_valid=0;}
 unsigned key(unsigned budget=20000){unsigned end=cycles+budget;while(!d.irq1&&cycles<end)cycle();need(d.irq1&&d.ack,"received key IRQ and ACK");unsigned v=io(false,0x60,0,17);need(!d.irq1&&!d.ack,"port A read clears IRQ and releases ACK");return v;}
 void raw(unsigned v){for(int bit=7;bit>=0;bit--){d.external_data=(v>>bit)&1;wait(240);d.external_clock=0;wait(240);d.external_data=1;wait(240);d.external_clock=1;wait(240);}}
};
int main(){try{
 Lab l;l.io(true,0x61,0x40);
 for(unsigned v=0;v<256;v++){l.raw(v);unsigned got=l.key();need(got==v,"all MSB-first eight-bit receiver values want="+std::to_string(v)+" got="+std::to_string(got));cases++;}
 l.d.attached=1;need(l.key()==0xaa,"power-up AA self-test");l.wait(2000);l.observe=true;l.last_transition=l.cycles-240;
 for(unsigned v=1;v<=0x74;v++){l.host(v,true);need(l.key()==v,"host make serialized");l.host(v,false);need(l.key()==(v|128),"host break serialized");cases+=2;}
 for(unsigned b=0;b<8;b++){
  if(b<6)l.d.joystick=1<<b;else l.d.mouse_buttons=1<<(b-6);
  unsigned code=b<6?0x7c-b:b==6?0x7e:0x7d;need(l.key()==code,"1512 joystick/mouse make map");
  l.d.joystick=l.d.mouse_buttons=0;need(l.key()==(code|128),"1512 joystick/mouse break map");cases+=2;
 }
 l.observe=false;
 // Host cannot overrun the pending latch; eight queued bytes apply backpressure.
 l.host(0x1e,true);unsigned end=l.cycles+20000;while(!l.d.irq1&&l.cycles<end)l.cycle();need(l.d.irq1,"blocked ACK pending");
 for(unsigned i=0;i<8;i++)l.host(0x20+i,true);l.d.event_valid=1;l.d.eval();need(!l.d.event_ready,"FIFO full backpressure");l.d.event_valid=0;
 need(l.key()==0x1e,"first ACK key preserved");for(unsigned i=0;i<8;i++)need(l.key()==0x20+i,"queued key order");
 l.host(0x27,false);need(l.key()==0xa7,"release repeat key");l.wait(2000);
 // Short CLK-low never resets; threshold is >=480000 service periods.
 unsigned old=l.resets;l.io(true,0x61,0);l.wait(479900);need(l.resets==old,"sub10ms clock low does not reset");l.io(true,0x61,0x40);l.wait(20000);need(l.resets==old&&!l.d.irq1,"short reset produces no AA");
 l.io(true,0x61,0);l.wait(480100);need(l.resets==old+1&&!l.d.irq1,"qualified10ms reset held and one-shot");l.wait(1000);need(l.resets==old+1,"long hold does not repeat reset");l.io(true,0x61,0x40);need(l.key()==0xaa,"qualified release sends AA");
 // Typematic timing is measured in actual48MHz cycles, not accelerated.
 l.host(0x1e,true);unsigned start=l.cycles;need(l.key()==0x1e,"typematic first make");const unsigned delay=l.d.repeat_delay_ms*48000;l.wait(delay-1000000);need(!l.d.irq1,"no typematic before the delay");need(l.key(1200000)==0x1e&&l.cycles-start>=delay&&l.cycles-start<delay+20000,"repeat delay");unsigned first=l.cycles;need(l.key(4200000)==0x1e&&l.cycles-first>=3900000,"83ms repeat interval");l.host(0x1e,false);need(l.key()==0x9e,"typematic release break");l.wait(4100000);need(!l.d.irq1,"release stops typematic");
 std::cout<<"{\"passed\":true,\"cases\":"<<cases<<",\"property_checks\":"<<checks<<",\"repeat_delay_ms\":"<<l.d.repeat_delay_ms<<",\"raw_values\":256,\"host_make_break\":232,\"pad_make_break\":16,\"service_cycles\":"<<l.cycles<<"}\n";return 0;
 }catch(const std::exception&e){std::cerr<<e.what()<<'\n';return 2;}}
