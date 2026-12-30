// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
#include "Vrtc_bcd_math_lab.h"
#include "verilated.h"
#include <iostream>
int main(){VerilatedContext context;Vrtc_bcd_math_lab d{&context};unsigned checks=0;
 for(unsigned raw=0;raw<256;raw++)for(unsigned increment=0;increment<2;increment++){
  unsigned value=(raw>>4)*10+(raw&15)+increment;
  unsigned decade=value>=90?9:value/10;
  unsigned expected=(decade<<4)|((value-decade*10)&15);
  d.raw=raw;d.increment=increment;d.eval();checks++;
  if(d.result!=expected){std::cerr<<"BCD raw arithmetic mismatch raw="<<raw<<" increment="<<increment<<" expected="<<expected<<" actual="<<unsigned(d.result)<<'\n';return 2;}
 }
 std::cout<<"{\"passed\":true,\"raw_byte_cases\":256,\"increment_values\":2,\"checks\":"<<checks<<"}\n";
}
