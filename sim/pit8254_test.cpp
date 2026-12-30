// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// palim_pit8254 against the Intel 8254 data sheet (231164-005, September
// 1993; printed page numbers): the mode waveforms of Figures 15 to 20 (p.11-16)
// cell by cell, the counting rules of each mode for binary and BCD counts up
// to 0 (65536 or 10000), the access formats, the counter latch command, the
// read-back command of Figure 13 and Figure 12's null count, and the error
// flag for programming the data sheet does not allow.
#include "Vpalim_pit8254.h"
#include "verilated.h"
#include <cstdint>
#include <iostream>
#include <stdexcept>
#include <string>
#include <vector>
static uint64_t needs=0;
static void need(bool b,const std::string& s){needs++;if(!b)throw std::runtime_error(s);}
static unsigned bcd(unsigned v){unsigned r=0;for(unsigned s=0;s<16;s+=4){r|=(v%10)<<s;v/=10;}return r;}
struct Cell{int count;int out;};   // after one CLK pulse; count -1 = not checked (N in the figures)
struct Bench{
    VerilatedContext c;Vpalim_pit8254 d{&c};
    uint64_t clocks=0,pulses=0,checks=0;unsigned cases=0,tick=0,gate=7;
    void step(){d.clk=0;d.clk_tick=tick;d.gate=gate;d.eval();c.timeInc(1);d.clk=1;d.eval();clocks++;c.timeInc(1);d.clk=0;d.eval();}
    void reset(){d.reset=1;d.valid=0;d.rsp_ready=0;d.write=0;d.address=0;d.wdata=0;tick=0;gate=7;step();step();d.reset=0;step();}
    unsigned io(unsigned a,bool w,unsigned v,bool err){
        d.address=a;d.write=w;d.wdata=v;d.valid=1;tick=0;d.eval();unsigned n=0;
        while(!d.ready){step();need(++n<100,"bus watchdog");}
        step();d.valid=0;d.eval();need(d.rsp_valid,"missing response");unsigned r=d.rdata;
        if(bool(d.error)!=err)throw std::runtime_error("error flag at port "+std::to_string(a)+" data "+std::to_string(v));
        d.rsp_ready=1;step();d.rsp_ready=0;d.eval();checks++;return r;
    }
    void out(unsigned a,unsigned v,bool err=false){io(a,true,v,err);}
    unsigned in(unsigned a,bool err=false){return io(a,false,0,err);}
    // One CLK pulse of counter(s) `mask`: a one-clock enable, then two idle clocks.
    void pulse(unsigned mask=1){tick=mask;step();tick=0;step();step();pulses++;}
    void fast(unsigned mask=1){tick=mask;step();tick=0;pulses++;}
    unsigned ce(unsigned n){return unsigned((d.count_probe>>(16*n))&0xffff);}
    unsigned o(unsigned n){return (d.out>>n)&1;}
    unsigned read16(unsigned n){unsigned lo=in(n);unsigned hi=in(n);return lo|(hi<<8);}
    unsigned status(unsigned n){return (d.status_probe>>(8*n))&0xff;}
    void setgate(unsigned n,unsigned v){gate=(gate&~(1u<<n))|(v<<n);step();}
    // A short GATE pulse between CLK pulses: the trigger flip-flop must keep it (p.17).
    void trigger(unsigned n=0){setgate(n,1);setgate(n,0);}
    void expect(unsigned n,const Cell& x,const std::string& what){
        checks++;
        if(x.count>=0 && ce(n)!=unsigned(x.count))throw std::runtime_error(what+": count "+std::to_string(ce(n))+" expected "+std::to_string(x.count));
        if(o(n)!=unsigned(x.out))throw std::runtime_error(what+": OUT "+std::to_string(o(n))+" expected "+std::to_string(x.out));
    }
    void cells(const std::vector<Cell>& v,const std::string& what,unsigned n=0){
        for(size_t i=0;i<v.size();i++){pulse(1u<<n);expect(n,v[i],what+" cell "+std::to_string(i+1));}
    }

    // Figures 15-20 (p.11-16). Each starts with "CW" and "LSB": counter 0, LSB only, binary.
    void figures(){
        // Figure 15, Mode 0.
        reset();out(3,0x10);need(o(0)==0,"Figure 15: OUT low after the control word");out(0,4);
        cells({{4,0},{3,0},{2,0},{1,0},{0,1},{0xffff,1},{0xfffe,1}},"Figure 15 top");cases++;
        reset();out(3,0x10);out(0,3);
        cells({{3,0},{2,0}},"Figure 15 middle");setgate(0,0);cells({{2,0},{2,0}},"Figure 15 middle, GATE low");
        setgate(0,1);cells({{1,0},{0,1},{0xffff,1}},"Figure 15 middle");cases++;
        reset();out(3,0x10);out(0,3);cells({{3,0},{2,0},{1,0}},"Figure 15 bottom");out(0,2);
        cells({{2,0},{1,0},{0,1},{0xffff,1}},"Figure 15 bottom, new count");cases++;
        // Figure 16, Mode 1: GATE low except for triggers.
        reset();gate=6;out(3,0x12);need(o(0)==1,"Figure 16: OUT high after the control word");out(0,3);
        cells({{-1,1}},"Figure 16 top, no trigger");trigger();
        cells({{3,0},{2,0},{1,0},{0,1},{0xffff,1}},"Figure 16 top");trigger();cells({{3,0},{2,0}},"Figure 16 top, second trigger");cases++;
        reset();gate=6;out(3,0x12);out(0,3);trigger();cells({{3,0},{2,0},{1,0}},"Figure 16 middle");trigger();
        cells({{3,0},{2,0},{1,0},{0,1}},"Figure 16 middle, retrigger");cases++;
        reset();gate=6;out(3,0x12);out(0,2);trigger();cells({{2,0},{1,0},{0,1},{0xffff,1}},"Figure 16 bottom");out(0,4);
        cells({{0xfffe,1}},"Figure 16 bottom, new count without trigger");trigger();cells({{4,0},{3,0}},"Figure 16 bottom, trigger");cases++;
        // Figure 17, Mode 2.
        reset();out(3,0x14);need(o(0)==1,"Figure 17: OUT high after the control word");out(0,3);
        cells({{3,1},{2,1},{1,0},{3,1},{2,1},{1,0},{3,1}},"Figure 17 top");cases++;
        reset();out(3,0x14);out(0,3);cells({{3,1},{2,1}},"Figure 17 middle");setgate(0,0);
        cells({{2,1}},"Figure 17 middle, GATE low");setgate(0,1);cells({{3,1},{2,1},{1,0},{3,1}},"Figure 17 middle, trigger");cases++;
        reset();out(3,0x14);out(0,4);cells({{4,1},{3,1}},"Figure 17 bottom");out(0,5);
        cells({{2,1},{1,0},{5,1},{4,1},{3,1}},"Figure 17 bottom, new count at the end of the period");cases++;
        // The same with the new count written in the service clock of the first load.
        for(unsigned mode:{2U,3U}){
            reset();out(3,0x10|mode<<1);out(0,4);
            d.address=0;d.write=1;d.wdata=6;d.valid=1;tick=1;step();tick=0;d.valid=0;d.rsp_ready=1;step();d.rsp_ready=0;step();pulses++;
            expect(0,{4,1},"new count in the clock of the first load");
            if(mode==2)cells({{3,1},{2,1},{1,0},{6,1},{5,1}},"Mode 2, new count waits for the end of the period");
            else cells({{2,1},{6,0},{4,0},{2,0},{6,1}},"Mode 3, new count waits for the end of the half-cycle");
            cases++;
        }
        // Figure 18, Mode 3.
        reset();out(3,0x16);need(o(0)==1,"Figure 18: OUT high after the control word");out(0,4);
        cells({{4,1},{2,1},{4,0},{2,0},{4,1},{2,1},{4,0},{2,0},{4,1}},"Figure 18 top");cases++;
        reset();out(3,0x16);out(0,5);
        cells({{4,1},{2,1},{0,1},{4,0},{2,0},{4,1},{2,1},{0,1},{4,0},{2,0},{4,1}},"Figure 18 middle (odd count)");cases++;
        reset();out(3,0x16);out(0,4);cells({{4,1},{2,1},{4,0},{2,0}},"Figure 18 bottom");setgate(0,0);
        need(o(0)==1,"Figure 18 bottom: GATE low sets OUT high at once");
        cells({{2,1},{2,1}},"Figure 18 bottom, GATE low");setgate(0,1);
        cells({{4,1},{2,1},{4,0},{2,0},{4,1}},"Figure 18 bottom, trigger");cases++;
        // Figure 19, Mode 4.
        reset();out(3,0x18);need(o(0)==1,"Figure 19: OUT high after the control word");out(0,3);
        cells({{3,1},{2,1},{1,1},{0,0},{0xffff,1},{0xfffe,1},{0xfffd,1}},"Figure 19 top");cases++;
        reset();gate=6;out(3,0x18);out(0,3);cells({{3,1},{3,1},{3,1}},"Figure 19 middle, GATE low");setgate(0,1);
        cells({{2,1},{1,1},{0,0},{0xffff,1}},"Figure 19 middle");cases++;
        reset();out(3,0x18);out(0,3);cells({{3,1},{2,1},{1,1}},"Figure 19 bottom");out(0,2);
        cells({{2,1},{1,1},{0,0},{0xffff,1}},"Figure 19 bottom, new count");cases++;
        // Figure 20, Mode 5.
        reset();gate=6;out(3,0x1a);need(o(0)==1,"Figure 20: OUT high after the control word");out(0,3);
        cells({{-1,1}},"Figure 20 top, no trigger");trigger();
        cells({{3,1},{2,1},{1,1},{0,0},{0xffff,1}},"Figure 20 top");trigger();cells({{3,1}},"Figure 20 top, second trigger");cases++;
        reset();gate=6;out(3,0x1a);out(0,3);trigger();cells({{3,1},{2,1}},"Figure 20 middle");trigger();
        cells({{3,1},{2,1},{1,1},{0,0},{0xffff,1}},"Figure 20 middle, retrigger");cases++;
        reset();gate=6;out(3,0x1a);out(0,3);trigger();cells({{3,1},{2,1},{1,1},{0,0},{0xffff,1}},"Figure 20 bottom");
        out(0,5);cells({{0xfffe,1}},"Figure 20 bottom, new count without trigger");trigger();
        cells({{5,1},{4,1}},"Figure 20 bottom, trigger");cases++;
    }

    // Program counter 1 (so counter 0's wiring is not assumed) with LSB then MSB.
    void program(unsigned mode,bool decimal,unsigned n){
        out(3,0x70|(mode<<1)|(decimal?1:0));out(1,n&255);out(1,n>>8);
    }
    // The counting rules of p.10-17 for one initial count; `value` is the
    // count in pulses (0 means 65536 or 10000).
    void rules(unsigned mode,bool decimal,unsigned value){
        const unsigned full=decimal ? 10000:65536,n=value ? value:full,raw=decimal ? (value ? bcd(value):0):value;
        std::string tag="mode "+std::to_string(mode)+(decimal?" BCD ":" binary ")+std::to_string(n);
        reset();gate=(mode==1 || mode==5) ? 5:7;program(mode,decimal,raw);
        need((status(1)&0x40)!=0,tag+": null count after the count write");
        if(mode==1 || mode==5){for(int i=0;i<3;i++){fast(2);need(o(1)==1,tag+": no trigger, OUT stays high");}trigger(1);}
        // Load pulse; it does not decrement (p.10, p.15, p.16).
        fast(2);need((status(1)&0x40)==0,tag+": null count clears when the count is loaded");
        need(ce(1)==(mode==3 ? (raw&0xfffe):raw),tag+": loaded count");
        unsigned k=1;
        switch(mode){
        case 0: // OUT high N+1 pulses after the write, then stays high (p.10).
            while(o(1)==0 && k<=n+1){fast(2);k++;}
            need(k==n+1 && o(1)==1,tag+": OUT high N+1 pulses after the count");
            for(int i=0;i<5;i++){fast(2);need(o(1)==1,tag+": OUT stays high");}
            need(ce(1)==(decimal ? bcd(full-5):unsigned(65536-5)),tag+": counter wraps and keeps counting");break;
        case 1: // OUT low for N pulses from the pulse after the trigger (p.10).
            need(o(1)==0,tag+": OUT low on the pulse after the trigger");
            while(o(1)==0 && k<=n+1){fast(2);k++;}
            need(k==n+1,tag+": one-shot N pulses long");
            for(int i=0;i<5;i++){fast(2);need(o(1)==1,tag+": one shot only");}break;
        case 2: // OUT low one pulse every N, the first N pulses after the write (p.10).
            for(unsigned period=0;period<3;period++)for(unsigned i=(period?1:2);i<=n;i++){
                if(period || i>1){fast(2);k++;}
                need(o(1)==(i==n ? 0u:1u),tag+": rate generator OUT at pulse "+std::to_string(k));}
            break;
        case 3: // Square wave: high (N+1)/2, low (N-1)/2 for odd N, N/2 each for even (p.13).
            for(unsigned period=0;period<3;period++)for(unsigned i=1;i<=n;i++){
                if(period || i>1){fast(2);k++;}
                need(o(1)==(i<=(n+1)/2 ? 1u:0u),tag+": square wave OUT at pulse "+std::to_string(k));}
            break;
        case 4: case 5: // One strobe, N+1 pulses after the write or trigger (p.15, p.16).
            while(o(1)==1 && k<=n+1){fast(2);k++;}
            need(k==n+1 && o(1)==0,tag+": strobe N+1 pulses after the start");
            fast(2);need(o(1)==1,tag+": strobe one pulse long");
            for(unsigned i=0;i<full+4;i++){fast(2);need(o(1)==1,tag+": no second strobe after the counter wraps");}
            break;
        }
        cases++;
    }
    void all_rules(){
        const unsigned binary[]={1,2,3,4,5,0x55,0x100,0x1235,0xffff,0};
        const unsigned decimal[]={1,2,3,9,10,11,99,100,1001,9999,0};
        for(unsigned mode=0;mode<6;mode++){
            for(unsigned v:binary)if(!((mode==2 || mode==3) && v==1))rules(mode,false,v);
            for(unsigned v:decimal)if(!((mode==2 || mode==3) && v==1))rules(mode,true,v);
        }
    }

    // Counts written while counting, the effect of each mode (p.10-16).
    void rewrites(){
        // Mode 0, two bytes: the first byte stops counting and sets OUT low at once (p.10).
        reset();out(3,0x30);out(0,0x10);out(0,0);for(int i=0;i<20;i++)pulse();need(o(0)==1,"mode 0 terminal count");
        out(0,0x05);need(o(0)==0,"mode 0: first byte sets OUT low at once");
        unsigned held=ce(0);for(int i=0;i<4;i++){pulse();need(ce(0)==held,"mode 0: first byte disables counting");}
        out(0,0x00);cells({{5,0},{4,0},{3,0},{2,0},{1,0},{0,1}},"mode 0: second byte, then N+1 pulses");cases++;
        // Mode 4, two bytes: the first byte has no effect on counting (p.15).
        reset();out(3,0x38);out(0,0x20);out(0,0);pulse();pulse();need(ce(0)==0x1f,"mode 4 counting");
        out(0,0x03);pulse();need(ce(0)==0x1e,"mode 4: first byte has no effect on counting");
        out(0,0x00);cells({{3,1},{2,1},{1,1},{0,0},{0xffff,1}},"mode 4: retriggered by software");cases++;
        // Mode 3, new count: loaded at the end of the current half-cycle (p.12-13).
        reset();out(3,0x16);out(0,10);cells({{10,1},{8,1}},"mode 3 new count");out(0,6);
        cells({{6,1},{4,1},{2,1},{6,0},{4,0},{2,0},{6,1}},"mode 3 new count at the end of the half-cycle");cases++;
        // ... unless a trigger comes first: then on the next pulse (p.12-13).
        reset();out(3,0x16);out(0,10);cells({{10,1},{8,1}},"mode 3 trigger");out(0,6);setgate(0,0);setgate(0,1);
        cells({{6,1},{4,1},{2,1},{6,0}},"mode 3 trigger loads the new count");cases++;
        // Mode 2, trigger after a new count (p.12).
        reset();out(3,0x14);out(0,8);cells({{8,1},{7,1}},"mode 2 trigger");out(0,3);setgate(0,0);setgate(0,1);
        cells({{3,1},{2,1},{1,0},{3,1}},"mode 2 trigger loads the new count");cases++;
        // Mode 1, new count during the one-shot: no effect until retriggered (p.10).
        reset();gate=6;out(3,0x12);out(0,5);trigger();cells({{5,0},{4,0}},"mode 1 new count");out(0,2);
        cells({{3,0},{2,0},{1,0},{0,1}},"mode 1: current one-shot not affected");trigger();cells({{2,0},{1,0},{0,1}},"mode 1: retrigger with the new count");cases++;
        // Mode 2 initial count 0: 65536 pulses per period; mode 3 BCD 0: 10000.
        reset();out(3,0x14);out(0,0);fast();need(ce(0)==0,"mode 2 count 0 loaded");for(unsigned i=1;i<65536;i++)fast();
        need(ce(0)==1 && o(0)==0,"mode 2 count 0: OUT low at pulse 65536");fast();need(ce(0)==0 && o(0)==1,"mode 2 count 0 reload");cases++;
        reset();out(3,0x37);out(0,0);out(0,0);fast();need(ce(0)==0,"BCD count 0 loaded");fast();need(ce(0)==0x9998,"BCD mode 3 counts down by two from 10000");
        for(unsigned i=2;i<5000;i++)fast();need(o(0)==1 && ce(0)==2,"BCD mode 3 half period");fast();need(o(0)==0 && ce(0)==0,"BCD mode 3: OUT low after 5000 pulses");cases++;
        // A control word stops the counter until the next count (p.17); M2 is a don't care in modes 2 and 3 (Figure 7).
        reset();out(3,0x1c);out(0,4);cells({{4,1},{3,1},{2,1},{1,0},{4,1}},"mode 6 is mode 2");need(status(0)==0x9c,"status keeps the mode bits as written");
        out(3,0x1e);need(status(0)==0xde,"mode 7 status: OUT high, null count, bits as written");unsigned stopped=ce(0);
        for(int i=0;i<3;i++){pulse();need(ce(0)==stopped && o(0)==1,"control word: no counting before the count");}
        out(0,4);cells({{4,1},{2,1},{4,0},{2,0},{4,1}},"mode 7 is mode 3");cases++;
    }

    // Access formats, the counter latch command and the read-back command (p.5-9).
    void reads(){
        // One-byte formats: the other byte of CR is zero (p.5); only that byte is read.
        reset();out(3,0x20);out(0,0x02);pulse();need(ce(0)==0x0200,"MSB only: count 0200h");pulse();need(in(0)==0x01,"MSB only read");cases++;
        reset();out(3,0x10);out(0,0x80);pulse();pulse();need(in(0)==0x7f && in(0)==0x7f,"LSB only read");cases++;
        // Counter latch command: held while counting, read LSB then MSB, then the latch follows CE again.
        reset();out(3,0x34);out(0,0x34);out(0,0x12);pulse();pulse();out(3,0x00);
        for(int i=0;i<5;i++)pulse();
        out(3,0x00); // a second latch before the read is ignored (p.8)
        need(in(0)==0x33,"latched LSB");pulse();need(in(0)==0x12,"latched MSB, held while counting");
        unsigned now=ce(0);need(in(0)==(now&255),"unlatched: reads follow CE again");cases++;
        // Reads and writes interleaved (p.8): read LSB, write LSB, read MSB, write MSB.
        reset();out(3,0x34);out(0,0x00);out(0,0x10);pulse();out(3,0x00);unsigned lo=in(0);out(0,0x22);unsigned hi=in(0);out(0,0x01);
        need(lo==0x00 && hi==0x10,"interleaved reads give the latched count");
        cells({{0xfff,1},{0xffe,1}},"interleaved: current period not affected");cases++;
        // A control word clears a pending latch (p.8, "or the counter is reprogrammed").
        reset();out(3,0x10);out(0,9);pulse();out(3,0x00);out(3,0x10);out(0,7);pulse();need(in(0)==7,"reprogramming discards the latch");cases++;
        // Read-back: the command sequence of Figure 13 with no reads in between.
        reset();
        out(3,0x34);out(0,0x00);out(0,0x30);         // counter 0, mode 2
        out(3,0x7a);out(1,0x00);out(1,0x20);gate=5;   // counter 1, mode 5, not yet triggered
        out(3,0xb6);out(2,0x00);out(2,0x40);         // counter 2, mode 3
        for(int i=0;i<4;i++)pulse(7);
        out(3,0xc2);                                  // count and status of counter 0
        unsigned c0=ce(0),s0=status(0);
        out(3,0xe4);unsigned s1=status(1);            // status of counter 1
        need((s1&0x40)!=0,"counter 1 waits for its trigger: null count set");
        trigger(1);pulse(7);                          // counter 1 loads: null count clears, count changes
        out(3,0xec);unsigned s2=status(2);            // status of counters 2 and 1: only 2 is latched
        pulse(7);out(3,0xd8);unsigned c2=ce(2);       // count of counter 2
        pulse(7);out(3,0xc4);unsigned c1=ce(1);       // count and status of counter 1: count only
        pulse(7);out(3,0xe2,false);                   // status of counter 0 again: ignored
        need(in(0)==s0,"Figure 13: counter 0 status");need(read16(0)==c0,"Figure 13: counter 0 count");
        out(3,0x34,false);                            // reprogramming counter 0 leaves the others latched
        for(int i=0;i<3;i++)pulse(7);
        need(in(1)==s1,"Figure 13: counter 1 status from the first command");
        need(read16(1)==c1,"Figure 13: counter 1 count");
        need(in(2)==s2,"Figure 13: counter 2 status");
        need(read16(2)==c2,"Figure 13: counter 2 count");
        need(read16(1)==ce(1),"Figure 13: counter 1 unlatched after its read");
        need((s0&0x3f)==0x34 && (s1&0x3f)==0x3a && (s2&0x3f)==0x36,"Figure 11: status bits 5-0 are the control word");
        cases++;
        // Status first whichever was latched first; status of OUT and null count (p.9, Figure 11).
        reset();out(3,0x10);out(0,3);out(3,0x00);out(3,0xe2);unsigned st=in(0);
        need(st==0x50,"status: OUT low, null count, mode 0 LSB");need(in(0)==ce(0),"then the count latched first");
        pulse();pulse();pulse();pulse();out(3,0xe2);need(in(0)==0x90,"status: OUT high, count loaded");cases++;
        // Count and status latched together, two-byte count: status, LSB, MSB, then unlatched.
        reset();out(3,0x36);out(0,0x10);out(0,0x27);pulse();pulse();out(3,0xc2);for(int i=0;i<3;i++)pulse();
        need(in(0)==0xb6 && in(0)==0x0e && in(0)==0x27,"count and status latched together");
        need(in(0)==(ce(0)&255),"then unlatched");in(0);cases++;
        // Figure 12: null count is per counter, set by the control word and the count write, cleared by the load.
        reset();out(3,0x14);out(0,5);pulse();out(3,0x56);need((status(0)&0x40)==0 && (status(1)&0x40)!=0,"Figure 12 note 1");cases++;
        reset();out(3,0x34);out(0,4);out(0,0);pulse();need((status(0)&0x40)==0,"null count after load");
        out(0,6);need((status(0)&0x40)==0,"Figure 12 note 2: first byte does not set null count");
        out(0,0);need((status(0)&0x40)!=0,"Figure 12 note 2: second byte sets null count");
        pulse();pulse();pulse();need((status(0)&0x40)!=0,"null count until the end of the period");pulse();need((status(0)&0x40)==0 && ce(0)==6,"null count clears at the reload");cases++;
        // The error flag: programming outside the data sheet, carried out all the same.
        reset();in(3,true);out(3,0xc3,true);out(3,0x14);out(0,1,true);out(3,0x16);out(0,1,true);out(0,2);
        out(3,0x11);out(0,0x0a,true);out(0,0x09);out(3,0x10);out(0,1);out(3,0x18);out(0,1);cases++;
    }
    void run_all(){
        figures();rewrites();reads();all_rules();
        std::cout<<"{\"passed\":true,\"cases\":"<<cases<<",\"clk_pulses\":"<<pulses<<",\"cycles\":"<<clocks<<",\"checks\":"<<checks+needs<<"}\n";
    }
};
int main(){try{Bench b;b.run_all();return 0;}catch(const std::exception&e){std::cerr<<e.what()<<'\n';return 2;}}
