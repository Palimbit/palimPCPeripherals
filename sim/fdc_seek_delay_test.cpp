// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// Independent integer oracle from both consumers' prior distance*(16-SRT)*2000.
#include "Vpalim_fdc765_seek_delay.h"
#include "verilated.h"
#include <cstdint>
#include <cstdio>
int main(int argc,char**argv){
 Verilated::commandArgs(argc,argv);
 Vpalim_fdc765_seek_delay d;
 uint64_t cases=0;
 for(unsigned from=0;from<256;from++)for(unsigned to=0;to<256;to++)
  for(unsigned rate=0;rate<16;rate++)for(unsigned recal=0;recal<2;recal++){
   d.from_cylinder=from;d.to_cylinder=to;d.rate=rate;d.recalibrate=recal;d.eval();
   const unsigned distance=recal?from:from>to?from-to:to-from;
   const unsigned expected=distance*(16-rate)*2000;
   if(d.delay_us!=expected){std::fprintf(stderr,"FDC seek arithmetic mismatch %u %u %u %u\n",from,to,rate,recal);return 2;}
   ++cases;
  }
 std::printf("{\"passed\":true,\"arithmetic_cases\":%llu,\"physical_hardware_validated\":false}\n",static_cast<unsigned long long>(cases));
}
