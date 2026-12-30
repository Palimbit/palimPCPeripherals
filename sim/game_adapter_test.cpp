// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// palim_game_adapter as software sees port 201h, against the IBM Game Control
// Adapter (6361493, printed pages 1-9) and the IBM 5150 Technical Reference
// (6025005, August 1981, p.2-117 to 2-120): OUT fires the four one-shots, IN
// gives D7-D4 the switches (1 open, 0 pressed) and D3-D0 the one-shots (1
// while timing); the time is 24.2 us + 0.011 us x r (6361493 p.5; 6025005
// p.2-119). The bench is the board: a 48 MHz service clock and a 1 MHz tick
// (one every 48 clocks), the default TICK_HZ.
#include "Vpalim_game_adapter.h"
#include "verilated.h"
#include <cmath>
#include <cstdint>
#include <iostream>
#include <stdexcept>
#include <string>
static uint64_t needs=0;
static void need(bool b,const std::string& s){needs++;if(!b)throw std::runtime_error(s);}
static const uint64_t TICK_HZ=1000000,CAP_PF=10000,PERMILLE=1100,SERIES=2200;
static const uint64_t DEN=TICK_HZ*CAP_PF*PERMILLE;
static const uint64_t NUM=4096000000000000000ull,STEP=((NUM/DEN)<<8)+(((NUM%DEN)<<8)+DEN/2)/DEN;
static uint64_t model_ticks(uint64_t r){r+=SERIES;return ((r<<20)+STEP-1)/STEP;}
// The adapter's equation, in microseconds (= ticks at 1 MHz).
static double ibm_us(uint64_t r){return 24.2+0.011*double(r);}
// MiSTer analog axis, -128..127, to the potentiometer: (a + 128) x 392 ohm.
static uint64_t mister_ohms(int a){return uint64_t(a+128)*392;}
struct Bench{
    VerilatedContext c;Vpalim_game_adapter d{&c};uint64_t clocks=0,ticks=0;unsigned cases=0,phase=0;
    uint64_t ohms[4]={0,0,0,0};
    void put(){for(int n=0;n<4;n++){uint64_t r=ohms[n]&0x1ffff;
            for(int b=0;b<17;b++){int bit=17*n+b;uint32_t m=1u<<(bit%32);
                if((r>>b)&1)d.axis_ohms[bit/32]|=m;else d.axis_ohms[bit/32]&=~m;}}}
    void step(){bool t=++phase==48;if(t){phase=0;ticks++;}
        d.clk=0;d.tick=t;put();d.eval();c.timeInc(1);d.clk=1;d.eval();clocks++;c.timeInc(1);d.clk=0;d.eval();}
    void reset(){d.reset=1;d.valid=0;d.write=0;d.wdata=0;d.rsp_ready=0;d.button=0;d.axis_open=0;step();step();d.reset=0;step();}
    unsigned io(bool w,unsigned v){
        d.write=w;d.wdata=v;d.valid=1;d.eval();unsigned n=0;
        while(!d.ready){step();need(++n<100,"bus watchdog");}
        step();d.valid=0;d.eval();need(d.rsp_valid && !d.error,"I/O at port 201h");unsigned r=d.rdata;
        d.rsp_ready=1;step();d.rsp_ready=0;d.eval();return r;
    }
    void out201(unsigned v=0){io(true,v);}
    unsigned in201(){return io(false,0);}
    void wait_us(uint64_t us){uint64_t t=ticks+us;while(ticks<t)step();}
    // Fire, then poll IN 201h as software does; returns the microseconds until
    // bit n reads 0, measured from the clock that took the OUT.
    double poll(int n,uint64_t limit_us){
        out201();uint64_t c0=clocks-2;   // the OUT was accepted two clocks ago
        while(in201()&(1u<<n))need(clocks-c0<limit_us*48,"bit "+std::to_string(n)+" stays 1");
        return double(clocks-c0)/48.0;
    }
    // The exact length of the one-shot, in ticks, from its output.
    uint64_t width(int n,uint64_t limit){out201();need((d.oneshot>>n)&1,"one-shot starts at the OUT");
        uint64_t t0=ticks;while((d.oneshot>>n)&1){step();need(ticks-t0<=limit,"one-shot did not end");}return ticks-t0;}
    void idle(){
        need(in201()==0xf0,"idle: switches open read 1, one-shots 0 (F0h)");
        need(d.oneshot==0,"idle one-shots");cases++;
    }
    void formula(){
        // Time = 24.2 us + 0.011 (r) us, r from 0 to 100 kohm, the 17-bit limit beyond.
        const uint64_t rs[]={0,1000,2200,10000,25000,47000,50000,75000,100000,131071};
        for(uint64_t r:rs){
            ohms[0]=r;uint64_t w=width(0,3000);
            need(w+1>=model_ticks(r) && w<=model_ticks(r)+1,"one-shot ticks for r="+std::to_string(r)+": "+std::to_string(w));
            need(std::fabs(double(w)-ibm_us(r))<=2.0,"24.2 us + 0.011 us/ohm within the tick: r="+std::to_string(r)+" got "+std::to_string(w));
            wait_us(5);
            for(int n=0;n<4;n++){ohms[n]=r;}
            double us=poll(3,3000);
            need(us>=ibm_us(r)-1.0 && us<=ibm_us(r)+3.0,"IN 201h bit 3 polling: r="+std::to_string(r)+" "+std::to_string(us)+" us");
            wait_us(5);cases++;
        }
        for(int n=0;n<4;n++)ohms[n]=0;
    }
    void four_axes(){
        // "their digital pulse will all go high simultaneously and will reset
        // independently according to the input resistance value" (p.2-120).
        ohms[0]=100000;ohms[1]=10000;ohms[2]=50000;ohms[3]=0;
        out201();unsigned v=in201();need((v&15)==15,"all four bits high after the OUT");
        uint64_t t0=ticks,end[4]={0,0,0,0};unsigned last=15;
        while(last){unsigned now=in201()&15;for(int n=0;n<4;n++)if((last>>n&1) && !(now>>n&1))end[n]=ticks-t0;
            need((now&~last)==0,"a bit that fell does not rise again");last=now;need(ticks-t0<2000,"four axes");}
        need(end[3]<end[1] && end[1]<end[2] && end[2]<end[0],"bits fall in the order of their resistances");
        for(int n=0;n<4;n++)need(std::fabs(double(end[n])-ibm_us(ohms[n]))<=3.0,"axis "+std::to_string(n)+" time");
        cases++;
    }
    void buttons(){
        // D7-D4: B#2 B#1 A#2 A#1; 1 open, 0 pressed, not debounced (p.2-118, p.2-120).
        for(unsigned b=0;b<16;b++){d.button=b;step();need((in201()>>4)==(15&~b),"switches "+std::to_string(b));}
        d.button=5;step();need(in201()==0xa0,"A#1 and B#1 pressed: A0h");
        d.button=1;step();unsigned a=in201();d.button=0;step();unsigned b=in201();d.button=1;step();unsigned c=in201();
        need(a==0xe0 && b==0xf0 && c==0xe0,"no debouncing: each read shows the switch as it is");
        d.button=0;cases++;
    }
    void read_does_not_fire(){
        // Only a write fires the one-shots (FIRE = CS and IOW, logic diagram p.9).
        for(int i=0;i<50;i++)need((in201()&15)==0,"IN 201h does not fire");
        need(d.oneshot==0,"no one-shot after reads");cases++;
    }
    void retrigger(){
        // A second OUT while timing: running one-shots keep their period, ended ones start again.
        ohms[0]=100000;ohms[1]=2200;ohms[2]=ohms[3]=0;out201();uint64_t t0=ticks;
        wait_us(200);need(d.oneshot==1,"axis 0 timing, axis 1 ended");
        out201();need((d.oneshot&3)==3,"second OUT restarts axis 1");
        uint64_t t1=ticks;while(d.oneshot&2)step();
        need(std::fabs(double(ticks-t1)-ibm_us(2200))<=2.0,"axis 1 full period after the second OUT");
        while(d.oneshot&1)step();
        need(std::fabs(double(ticks-t0)-ibm_us(100000))<=2.0,"axis 0 not extended by the second OUT");
        // Data written is ignored.
        uint64_t w1=width(1,200);ohms[1]=2200;out201(0x55);uint64_t t2=ticks;while(d.oneshot&2)step();
        need(ticks-t2==w1 || ticks-t2+1==w1 || ticks-t2==w1+1,"written data has no effect");
        cases++;
    }
    void open_axis(){
        // A joystick that is not connected: no current into the timing
        // capacitor, the bit stays 1 and further OUTs do not change it.
        d.axis_open=4;ohms[0]=ohms[1]=ohms[2]=ohms[3]=50000;out201();
        uint64_t t0=ticks;while(ticks-t0<100000){step();}
        need((in201()&15)==4,"open axis 2 still 1 after 100 ms, the others 0");
        for(int i=0;i<3;i++){out201();wait_us(1000);need((in201()&15)==4,"OUT with axis 2 open: the others time out again");}
        d.axis_open=0;uint64_t t1=ticks;while(d.oneshot&4)step();
        need(std::fabs(double(ticks-t1)-ibm_us(50000))<=2.0,"connected: the bit falls one period later");
        need(in201()==0xf0,"all idle");cases++;
    }
    void mister(){
        // The documented board mapping from a MiSTer analog axis: durations rise
        // monotonically from -128 to 127; centre 0 is 50176 ohm.
        uint64_t prev=0;
        for(int a=-128;a<=127;a++){ohms[0]=mister_ohms(a);uint64_t w=width(0,3000);
            need(a==-128 || w>prev+3,"MiSTer axis monotonic at "+std::to_string(a));prev=w;
            need(std::fabs(double(w)-ibm_us(mister_ohms(a)))<=2.0,"MiSTer axis "+std::to_string(a));}
        ohms[0]=mister_ohms(0);need(std::fabs(double(width(0,3000))-ibm_us(50176))<=1.5,"centre");
        cases++;
    }
    void held_response(){
        // An accepted response is held until consumed; no second access meanwhile.
        d.button=2;d.write=0;d.valid=1;d.eval();step();d.valid=0;d.eval();
        need(d.rsp_valid && !d.ready,"response pending");unsigned r=d.rdata;d.button=0;
        for(int i=0;i<10;i++){step();need(d.rsp_valid && d.rdata==r && !d.ready,"held response");}
        need(r==0xd0,"held value taken at the access");d.rsp_ready=1;step();d.rsp_ready=0;d.eval();
        need(!d.rsp_valid && d.ready,"consumed");need(d.operations>0,"operations counted");cases++;
    }
    void run_all(){
        reset();idle();formula();four_axes();buttons();read_does_not_fire();retrigger();open_axis();mister();held_response();
        std::cout<<"{\"passed\":true,\"cases\":"<<cases<<",\"cycles\":"<<clocks<<",\"ticks\":"<<ticks
            <<",\"step_q20\":"<<STEP<<",\"ticks_r0\":"<<model_ticks(0)<<",\"ticks_r100k\":"<<model_ticks(100000)
            <<",\"operations\":"<<d.operations<<",\"checks\":"<<needs<<"}\n";
    }
};
int main(){try{Bench b;b.run_all();return 0;}catch(const std::exception&e){std::cerr<<e.what()<<'\n';return 2;}}
