// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// palim_pit8254 wired and programmed as on the IBM PC AT (IBM 5170 Technical
// Reference 6280070, September 1985; printed page numbers): CLK 0-2 at
// 1.19318 MHz from a 48 MHz service clock, GATE 0 and 1 tied high, GATE 2 from
// port 61h bit 0 (p.1-22). The bench stands in for the board: it makes the
// CLK enable, keeps port 61h, toggles the refresh bit on OUT 1 (p.1-23) and
// ANDs OUT 2 with the speaker data bit. The BIOS sequences are those of the
// POST and BIOS listings (p.5-39, 5-40, 5-46, 5-59, 5-60, 5-83, 5-157).
#include "Vpalim_pit8254.h"
#include "verilated.h"
#include <cstdint>
#include <iostream>
#include <stdexcept>
#include <string>
static uint64_t needs=0;
static void need(bool b,const std::string& s){needs++;if(!b)throw std::runtime_error(s);}
struct Bench{
    VerilatedContext c;Vpalim_pit8254 d{&c};
    uint64_t clocks=0,ticks=0,write_tick=0;unsigned cases=0;
    // 48 MHz service clock; CLK = 14.31818 MHz / 12 = 1193181.8 Hz: one tick
    // per 28800000/715909 service clocks on average.
    uint32_t phase=0;unsigned port61=0;bool refresh_bit=false,out1_q=true;
    uint64_t out0_rises=0,out1_rises=0,speaker_edges=0;bool out0_q=false,spk_q=false;
    void step(){
        phase+=715909;unsigned t=0;if(phase>=28800000){phase-=28800000;t=7;ticks++;}
        d.clk=0;d.clk_tick=t;d.gate=3|((port61&1)<<2);d.eval();c.timeInc(1);d.clk=1;d.eval();clocks++;c.timeInc(1);d.clk=0;d.eval();
        bool o0=d.out&1,o1=(d.out>>1)&1,spk=((d.out>>2)&1) && (port61&2);
        if(o0 && !out0_q)out0_rises++;
        if(o1 && !out1_q){out1_rises++;refresh_bit=!refresh_bit;}
        if(spk!=spk_q)speaker_edges++;
        out0_q=o0;out1_q=o1;spk_q=spk;
    }
    void reset(){d.reset=1;d.valid=0;d.rsp_ready=0;d.write=0;d.address=0;d.wdata=0;port61=0;step();step();d.reset=0;step();}
    unsigned io(unsigned a,bool w,unsigned v){
        d.address=a;d.write=w;d.wdata=v;d.valid=1;d.eval();unsigned n=0;
        while(!d.ready){step();need(++n<100,"bus watchdog");}
        step();write_tick=ticks;d.valid=0;d.eval();need(d.rsp_valid && !d.error,"I/O at port 4"+std::to_string(a)+"h");unsigned r=d.rdata;
        d.rsp_ready=1;step();d.rsp_ready=0;d.eval();for(int i=0;i<8;i++)step(); // I/O delay (JMP $+2)
        return r;
    }
    void out(unsigned a,unsigned v){io(a-0x40,true,v);}
    unsigned in(unsigned a){return io(a-0x40,false,0);}
    // Port 61h as the board gives it: bit 4 refresh toggle, bit 5 OUT 2 (p.5-32 EQUs).
    unsigned in61(){return (port61&3)|(refresh_bit?0x10:0)|(((d.out>>2)&1)?0x20:0);}
    unsigned o(unsigned n){return (d.out>>n)&1;}
    void until_ticks(uint64_t t){t+=ticks;while(ticks<t)step();}
    // Ticks from now to the next rising edge of OUT n, and the low and high widths of the next period.
    uint64_t to_rise(unsigned n,uint64_t limit){uint64_t t0=ticks;bool q=o(n);
        while(ticks-t0<limit){step();bool v=o(n);if(v && !q)return ticks-t0;q=v;}
        throw std::runtime_error("no rising edge on OUT "+std::to_string(n));}
    void widths(unsigned n,uint64_t& high,uint64_t& low,uint64_t limit){
        to_rise(n,limit);uint64_t t0=ticks;while(o(n))step();high=ticks-t0;t0=ticks;while(!o(n))step();low=ticks-t0;}

    void post(){
        // p.5-39: timer 1, LSB only, mode 2, count 0; latch and read until every
        // bit of the LSB has been seen at 1, then at 0.
        out(0x43,0x54);out(0x41,0);
        unsigned seen=0,tries=0;while(seen!=0xff){out(0x43,0x40);seen|=in(0x41);need(++tries<5000,"POST: timer 1 all bits on");}
        unsigned all=0xff;tries=0;while(all){out(0x43,0x40);all&=in(0x41);need(++tries<5000,"POST: timer 1 all bits off");}
        cases++;
        // p.5-40: start refresh, count 18 (B0 12, E6 41).
        out(0x41,18);
        // p.5-46: the refresh bit of port 61h must toggle; WAITF (p.5-83) counts its
        // half cycles of 15.085731 us.
        // Mode 2 takes the new count at the end of the current period (p.12),
        // here the count 0 of p.5-39: up to 65536 pulses.
        to_rise(1,65537);for(int i=0;i<4;i++)need(to_rise(1,100)==18,"refresh: period of 18 CLK pulses");
        uint64_t hi,lo;widths(1,hi,lo,100);need(hi==17 && lo==1,"refresh: rate generator, OUT 1 low one CLK in 18");
        unsigned prev=in61()&0x10,toggles=0;uint64_t c0=clocks;
        while(toggles<1035){step();unsigned b=in61()&0x10;if(b!=prev){toggles++;prev=b;}}
        double us=double(clocks-c0)/48.0,expected=1035*18/1.19318181818;
        need(us>expected-16 && us<expected+16,"WAITF: 1035 half cycles take 1035 x 15.0857 us");cases++;
        // p.5-59: timer 0, LSB only, mode 0; IRQ 0 is the rising edge of OUT 0.
        // Pulses are counted from the write: a tick in the clock that takes the
        // write counts before it.
        out(0x43,0x10);need(o(0)==0,"mode 0: OUT 0 low after the control word");out(0x40,0x2c);uint64_t w=write_tick;
        to_rise(0,1000);need(ticks-w==0x2c+1,"timer 0 mode 0: IRQ 0 after N+1 CLK pulses");
        out(0x40,0xff);w=write_tick;need(o(0)==0,"new count: OUT 0 low");to_rise(0,1000);
        need(ticks-w==0x100,"timer 0 mode 0, count FFh: IRQ 0 after 256 pulses");cases++;
        // p.5-60: timer 0, LSB then MSB, mode 3, count 0 = 65536: 18.2 Hz.
        out(0x43,0x36);out(0x40,0);out(0x40,0);
        widths(0,hi,lo,140000);need(hi==32768 && lo==32768,"timer 0 mode 3 count 0: 32768 high, 32768 low");
        uint64_t c1=clocks;to_rise(0,140000);double hz=48e6/double(clocks-c1);
        need(hz>18.20 && hz<18.21,"timer 0: 18.2065 Hz");cases++;
        // FFFFh: odd, 32768 high and 32767 low (p.13).
        out(0x43,0x36);out(0x40,0xff);out(0x40,0xff);widths(0,hi,lo,140000);
        need(hi==32768 && lo==32767,"timer 0 mode 3 count FFFFh: 32768 high, 32767 low");cases++;
    }
    void beep(){
        // p.5-83 BEEP with the divisor of p.5-157 (1331, 896 Hz): B6h, LSB, MSB,
        // then GATE2 and SPK2 in port 61h.
        out(0x43,0xb6);out(0x42,1331&255);out(0x42,1331>>8);
        need(o(2)==1 && (in61()&0x20),"speaker off: OUT 2 high, port 61h bit 5 set");
        until_ticks(3000);need(o(2)==1 && speaker_edges==0,"GATE 2 low: no tone");
        port61|=3;step();uint64_t hi,lo;widths(2,hi,lo,4000);
        need(hi==666 && lo==665,"speaker: 1331 gives 666 high and 665 low");
        uint64_t e0=speaker_edges,c0=clocks;until_ticks(1331*50);
        double hz=double(speaker_edges-e0)/2.0/(double(clocks-c0)/48e6);
        need(hz>895 && hz<898,"speaker: 896 Hz");
        bool saw=false;for(int i=0;i<1331*48 && !saw;i++){step();if(!o(2))saw=true;}need(saw,"speaker running: OUT 2 low half");
        port61&=~3u;step();step();need(o(2)==1,"GATE 2 low: OUT 2 high at once");
        until_ticks(2000);need(o(2)==1,"speaker stopped");cases++;
        // Read-back of all three counters as the board runs (Figure 10): status bytes
        // carry the control words the BIOS wrote.
        out(0x43,0xee);unsigned s0=in(0x40),s1=in(0x41),s2=in(0x42);
        need((s0&0x7f)==0x36 && (s1&0x7f)==0x14 && (s2&0x7f)==0x36,"read-back status of the three AT counters");cases++;
    }
    void run_all(){
        reset();post();beep();
        std::cout<<"{\"passed\":true,\"cases\":"<<cases<<",\"cycles\":"<<clocks<<",\"clk_ticks\":"<<ticks
            <<",\"irq0_edges\":"<<out0_rises<<",\"refresh_edges\":"<<out1_rises<<",\"checks\":"<<needs<<"}\n";
    }
};
int main(){try{Bench b;b.run_all();return 0;}catch(const std::exception&e){std::cerr<<e.what()<<'\n';return 2;}}
