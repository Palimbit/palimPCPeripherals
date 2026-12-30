// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
#include "Vrtc_calendar_math_lab.h"
#include "verilated.h"
#include <array>
#include <iostream>
#include <stdexcept>
uint64_t checks=0,cases=0;
struct Lab{VerilatedContext c;Vrtc_calendar_math_lab d{&c};
 void check(){++checks;if(!d.equivalent)throw std::runtime_error("RTC calendar cone mismatch");}
 void cycle(){d.clk=0;d.eval();check();d.clk=1;d.eval();check();d.clk=0;d.eval();check();}
 Lab(){d.bus_reset=1;cycle();d.bus_reset=0;cycle();}
 void seed(unsigned a,unsigned v){d.seed_address=a;d.seed_data=v;d.seed_valid=1;d.eval();if(!d.seed_ready)throw std::runtime_error("seed not ready");cycle();d.seed_valid=0;cycle();}
 void run(const std::array<unsigned,7>& values,unsigned control){
  const unsigned address[7]={0,2,4,6,7,8,9};
  for(unsigned i=0;i<7;i++)seed(address[i],values[i]);
  seed(11,control);seed(1,values[0]);seed(3,values[1]);seed(5,values[2]);cases++;check();
 }
};
unsigned encode(unsigned n,bool binary){return binary?n:(n/10)*16+n%10;}
int main(){try{Lab l;
 const std::array<std::array<unsigned,7>,6> examples={{{55,34,12,4,14,3,24},{59,59,23,7,31,12,99},{59,59,23,7,29,2,24},{59,59,1,1,28,4,24},{59,59,1,1,27,10,24},{59,59,23,7,30,11,24}}};
 for(bool binary:{false,true})for(bool h24:{false,true})for(auto example:examples){
  std::array<unsigned,7> values;
  for(unsigned i=0;i<7;i++)values[i]=encode(example[i],binary);
  if(!h24){unsigned hour=example[2];values[2]=encode(hour%12?hour%12:12,binary)|(hour>=12?128:0);}
  for(unsigned field=0;field<7;field++)for(unsigned raw=0;raw<256;raw++){
   auto v=values;v[field]=raw;l.run(v,(binary?4:0)|(h24?2:0)|1);
  }
 }
 uint32_t random=0x1640bcd2;
 for(unsigned i=0;i<50000;i++){
  std::array<unsigned,7> v;
  for(auto &n:v){random^=random<<13;random^=random>>17;random^=random<<5;n=random&255;}
  l.run(v,(random>>16)&7);
 }
 std::cout<<"{\"passed\":true,\"cases\":"<<cases<<",\"checks\":"<<checks<<",\"raw_field_sweeps\":43008,\"random_calendars\":50000}\n";
 }catch(const std::exception&e){std::cerr<<e.what()<<'\n';return 2;}}
