// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// Measure the public 48 MHz -> 1.8432 MHz enable contract, independent of RTL state.
#include "Vpalim_uart_clock48.h"
#include "verilated.h"
#include <iostream>
#include <stdexcept>
int main(){try{
 VerilatedContext c;Vpalim_uart_clock48 d{&c};unsigned checks=0;
 auto cycle=[&](){d.clk=0;d.eval();bool tick=d.tick1843;d.clk=1;d.eval();c.timeInc(1);return tick;};
 for(unsigned offset=0;offset<625;offset++){
  d.reset=1;if(cycle())throw std::runtime_error("UART enable suppressed in reset");d.reset=0;
  unsigned ticks=0,last=0;
  for(unsigned n=1;n<=1250+offset;n++){
   bool tick=cycle();ticks+=tick;checks++;
   if(ticks!=(24*n)/625)throw std::runtime_error("UART oscillator ratio");
   if(tick){if(last&&n-last!=26&&n-last!=27)throw std::runtime_error("UART enable spacing");last=n;}
  }
 }
 std::cout<<"{\"passed\":true,\"reset_phases\":625,\"checks\":"<<checks<<",\"source_Hz\":48000000,\"enable_Hz\":1843200}\n";return 0;
}catch(const std::exception&e){std::cerr<<e.what()<<'\n';return 1;}}
