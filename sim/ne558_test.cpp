// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// palim_ne558 against the NE558 product specification (Philips, 31 August
// 1994; printed pages): "Time period equals RC" (p.378), edge triggering and
// "Output independent of trigger conditions" (p.378), the trigger and reset
// notes 1 and 2 and the open-collector output of note 3 (p.379).
// Built with TICK_HZ=48000000, CAP_PF=10000 and TIME_CONSTANT_PERMILLE=1000
// (component.json): one tick per service clock, C = 0.01 uF, t = RC.
#include "Vpalim_ne558.h"
#include "verilated.h"
#include <cmath>
#include <cstdint>
#include <iostream>
#include <stdexcept>
#include <string>
static uint64_t needs=0;
static void need(bool b,const std::string& s){needs++;if(!b)throw std::runtime_error(s);}
static const uint64_t TICK_HZ=48000000,CAP_PF=10000,PERMILLE=1000;
static const uint64_t DEN=TICK_HZ*CAP_PF*PERMILLE;
static const uint64_t NUM=4096000000000000000ull,STEP=((NUM/DEN)<<8)+(((NUM%DEN)<<8)+DEN/2)/DEN;
// Ticks the model takes for R: the first tick at which the sum reaches R.
static uint64_t model_ticks(uint64_t r){return r==0 ? 1 : ((r<<20)+STEP-1)/STEP;}
// The data sheet's time in ticks: R x C x TICK_HZ.
static double sheet_ticks(uint64_t r){return double(r)*double(CAP_PF)*1e-12*double(TICK_HZ)*double(PERMILLE)/1000.0;}
struct Bench{
    VerilatedContext c;Vpalim_ne558 d{&c};uint64_t clocks=0;unsigned cases=0;bool ticking=true;
    uint64_t ohms[4]={2200,2200,2200,2200};
    void put(){for(int n=0;n<4;n++){uint64_t r=ohms[n]&0x3ffff;
            // 72-bit port: words of 32 bits.
            for(int b=0;b<18;b++){int bit=18*n+b;uint32_t m=1u<<(bit%32);
                if((r>>b)&1)d.timing_ohms[bit/32]|=m;else d.timing_ohms[bit/32]&=~m;}}}
    void step(){d.clk=0;d.tick=ticking;put();d.eval();c.timeInc(1);d.clk=1;d.eval();clocks++;c.timeInc(1);d.clk=0;d.eval();}
    unsigned o(int n){return (d.out>>n)&1;}
    void reset(){d.reset=1;d.reset_pin=1;d.trigger=15;d.timing_open=0;step();step();d.reset=0;step();step();}
    // One trigger pulse: low for one clock, then high again.
    void fire(unsigned mask=15){d.trigger=15&~mask;step();d.trigger=15;}
    uint64_t until_low(int n,uint64_t limit){uint64_t t=0;while(o(n)){step();t++;need(t<=limit,"timer "+std::to_string(n)+" did not end");}return t;}
    void durations(){
        // t = RC over the range: 0 ohm, the adapter's 2.2 kohm alone, and up to
        // 262143 ohm; the model rounds up to whole ticks.
        const uint64_t rs[]={0,1,100,2200,4700,10000,22000,47000,52200,100000,102200,150000,262143};
        for(uint64_t r:rs){
            ohms[0]=r;fire(1);need(o(0)==1,"output off at the trigger");uint64_t t=until_low(0,2*model_ticks(r)+4);
            need(t==model_ticks(r),"t = RC: R="+std::to_string(r)+" took "+std::to_string(t)+" ticks");
            need(double(t)>=sheet_ticks(r)-1e-6 && double(t)<=sheet_ticks(r)+1.0+1e-6,"t = RC within one tick: R="+std::to_string(r));
            for(int i=0;i<5;i++)step();need(o(0)==0,"output sinks after the period");
            cases++;
        }
    }
    void independent(){
        // Four independent timing functions (p.378), fired together.
        ohms[0]=10000;ohms[1]=47000;ohms[2]=2200;ohms[3]=100000;fire();
        uint64_t end[4]={0,0,0,0},t=0;
        while(d.out){step();t++;for(int n=0;n<4;n++)if(!end[n] && !o(n))end[n]=t;need(t<10*48000,"four timers");}
        for(int n=0;n<4;n++)need(end[n]==model_ticks(ohms[n]),"timer "+std::to_string(n)+" independent");
        cases++;
    }
    void retrigger(){
        // A falling edge while timing does not restart or extend the period.
        ohms[0]=47000;ohms[1]=10000;fire(3);uint64_t t=0;
        for(;t<model_ticks(10000)+10;t++)step();
        need(o(0)==1 && o(1)==0,"timer 1 ended, timer 0 still timing");
        fire(3);t++;                       // timer 0 running, timer 1 idle
        need(o(1)==1,"an idle timer starts on the next falling edge");
        uint64_t t1=0;while(o(0)){step();t++;if(o(1))t1++;}
        need(t==model_ticks(47000),"retrigger while timing does not extend the period: "+std::to_string(t));
        while(o(1)){step();t1++;}need(t1+1==model_ticks(10000),"the restarted timer runs a full period");
        cases++;
        // A falling edge in the clock the timer ends starts it again.
        ohms[0]=2200;fire(1);for(uint64_t i=1;i<model_ticks(2200);i++)step();need(o(0)==1,"one tick before the end");
        d.trigger=14;step();d.trigger=15;need(o(0)==1,"trigger at the end restarts");
        need(until_low(0,5000)==model_ticks(2200),"restarted at the end: full period");cases++;
    }
    void trigger_held(){
        // "Output independent of trigger conditions": a trigger held low does
        // not stretch the output, and does not start it again (note 1).
        ohms[0]=4700;d.trigger=14;step();uint64_t t=0;while(o(0)){step();t++;need(t<10000,"held trigger");}
        need(t==model_ticks(4700),"held trigger: period unchanged");
        for(int i=0;i<3000;i++){step();need(o(0)==0,"held low trigger does not fire again");}
        d.trigger=15;step();need(o(0)==0,"rising edge does not fire");
        d.trigger=14;step();need(o(0)==1,"high then low fires");d.trigger=15;until_low(0,10000);cases++;
    }
    void reset_pin(){
        // Note 2: RESET low: outputs low, triggers inhibited.
        ohms[0]=100000;fire(1);for(int i=0;i<100;i++)step();need(o(0),"timing");
        d.reset_pin=0;step();need(o(0)==0,"RESET low: output low at once");
        fire(1);for(int i=0;i<10;i++)step();need(o(0)==0,"RESET low: trigger inhibited");
        // Note 1: after reset the trigger must be brought high and then low.
        d.trigger=14;step();d.reset_pin=1;for(int i=0;i<10;i++)step();need(o(0)==0,"trigger low through reset does not fire");
        d.trigger=15;step();d.trigger=14;step();need(o(0)==1,"high then low after reset fires");
        d.trigger=15;need(until_low(0,60000)==model_ticks(100000),"full period after reset");cases++;
    }
    void open_input(){
        // No timing resistor: the capacitor does not charge, the output stays off.
        d.timing_open=1;ohms[0]=2200;fire(1);
        for(int i=0;i<500000;i++){step();if(!o(0))break;}need(o(0)==1,"open: output stays off");
        fire(1);need(o(0)==1,"open: retrigger changes nothing");
        // Connecting the resistor: the capacitor charges from there.
        d.timing_open=0;need(until_low(0,5000)==model_ticks(2200),"connected: period from the connection");
        // Opening it during the period holds the charge.
        ohms[0]=10000;fire(1);for(int i=0;i<200;i++)step();d.timing_open=1;
        for(int i=0;i<100000;i++)step();need(o(0)==1,"opened mid-period: held");
        d.timing_open=0;need(until_low(0,5000)+200==model_ticks(10000),"reconnected: rest of the period");cases++;
    }
    void no_tick(){
        // Time comes only from the tick enable.
        ohms[0]=2200;ticking=false;fire(1);for(int i=0;i<100000;i++)step();need(o(0)==1,"no tick: no time");
        ticking=true;need(until_low(0,5000)==model_ticks(2200),"tick resumes");cases++;
    }
    void run_all(){
        reset();need(d.out==0,"after reset: all outputs sink");
        durations();independent();retrigger();trigger_held();reset_pin();open_input();no_tick();
        std::cout<<"{\"passed\":true,\"cases\":"<<cases<<",\"cycles\":"<<clocks<<",\"step_q20\":"<<STEP
            <<",\"ticks_2200\":"<<model_ticks(2200)<<",\"ticks_102200\":"<<model_ticks(102200)<<",\"checks\":"<<needs<<"}\n";
    }
};
int main(){try{Bench b;b.run_all();return 0;}catch(const std::exception&e){std::cerr<<e.what()<<'\n';return 2;}}
