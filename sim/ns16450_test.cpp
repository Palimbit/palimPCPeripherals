// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// palim_ns16450 against the NS16450, INS8250A, NS16C450, INS82C50A data sheet
// (National Semiconductor Data Communications / LAN / UARTs Handbook, 1990,
// printed pages 4-19 to 4-35): reset states (Table I, p.4-28), every register
// of Table II (p.4-29), the baud generator (8.3, p.4-31), serial framing for
// 5 to 8 bits, every parity mode and 1, 1.5 and 2 stop bits (8.1, p.4-29,
// p.4-30), the receiver and transmitter timing (p.4-22, p.4-23, p.4-25), the
// line status errors (8.4, p.4-31), the interrupt priority and reset rules of
// Table V (p.4-31, p.4-32), the MODEM registers and loop mode (8.7, 8.8,
// p.4-32, p.4-33) and the XIN enable. Timing is counted in BAUDOUT/RCLK
// cycles ("ticks"); RCLK is tied to BAUDOUT as on a PC serial card.
#include "Vns16450_lab.h"
#include "verilated.h"
#include <cstdint>
#include <cstdio>
#include <deque>
#include <iostream>
#include <numeric>
#include <random>
#include <stdexcept>
#include <string>
#include <tuple>
#include <utility>
#include <vector>
static uint64_t needs=0;
static void need(bool b,const std::string& s){needs++;if(!b)throw std::runtime_error(s);}
static std::string hx(unsigned v){char b[16];std::snprintf(b,sizeof b,"%02x",v);return b;}
enum{NONE=0,ODD=1,EVEN=2,MARK=3,SPACE=4};
struct Fmt{int bits;int par;int stb;};
static std::string name(Fmt f){static const char* p="NOEMS";return std::to_string(f.bits)+p[f.par]+(f.stb?(f.bits==5?"1.5":"2"):"1");}
// LCR bits of p.4-29, p.4-30: WLS1-0, STB, PEN, EPS, stick parity.
static unsigned lcr_of(Fmt f){return unsigned(f.bits-5)|(f.stb?4u:0u)|(f.par?8u:0u)|((f.par==EVEN||f.par==SPACE)?0x10u:0u)|(f.par>=MARK?0x20u:0u);}
static unsigned mask(Fmt f){return (1u<<f.bits)-1;}
static int parity_bit(Fmt f,unsigned ch){
    int odd_ones=__builtin_popcount(ch&mask(f))&1;
    switch(f.par){case ODD:return !odd_ones;case EVEN:return odd_ones;case MARK:return 1;case SPACE:return 0;default:return -1;}
}
static int stop_ticks(Fmt f){return f.stb?(f.bits==5?24:32):16;}
// One level per RCLK/BAUDOUT tick: start, data LSB first, parity, stop.
static std::vector<int> encode(Fmt f,unsigned ch,bool bad_parity=false,int stop_level=1){
    std::vector<int> v(16,0);
    for(int i=0;i<f.bits;i++)v.insert(v.end(),16,(ch>>i)&1);
    if(f.par)v.insert(v.end(),16,parity_bit(f,ch)^int(bad_parity));
    v.insert(v.end(),stop_ticks(f),stop_level);
    return v;
}
static std::vector<Fmt> all_formats(){
    std::vector<Fmt> v;
    for(int b=5;b<=8;b++)for(int p=0;p<5;p++)for(int s=0;s<2;s++)v.push_back({b,p,s});
    return v;
}
struct Bench{
    VerilatedContext c;Vns16450_lab d{&c};
    uint64_t clocks=0,ticks=0,checks=0,chars_tx=0,chars_rx=0;unsigned cases=0;
    int xin_period=1,xin_phase=0;
    std::deque<int> line;int idle=1;bool wire_loop=false;
    std::deque<std::pair<uint64_t,int>> timed;   // (clock, level) for an asynchronous sender
    bool logging=false;
    struct Log{uint64_t tick;int sout,thre,temt;};std::vector<Log> log;
    std::vector<uint64_t> bauds;bool record_bauds=false;
    uint64_t accept_clock=0,accept_tick=0;
    std::mt19937 rng{20261124};
    unsigned clock_hz=0;
    void step(){
        if(d.xin_external){if(++xin_phase>=xin_period){xin_phase=0;d.xin_ext_tick=1;}else d.xin_ext_tick=0;}
        else d.xin_ext_tick=0;
        if(wire_loop)d.sin=d.sout;
        else if(!timed.empty()||!line.empty()){
            while(!timed.empty() && timed.front().first<=clocks){d.sin=timed.front().second;timed.pop_front();}
            if(!line.empty())d.sin=line.front();
        }else d.sin=idle;
        d.clk=0;d.eval();bool tick=d.baudout;d.clk=1;d.eval();clocks++;d.clk=0;d.eval();
        if(record_bauds && d.baudout)bauds.push_back(clocks);
        if(tick){
            ticks++;if(!line.empty())line.pop_front();
            if(logging)log.push_back({ticks,int(d.sout),(d.lsr_probe>>5)&1,(d.lsr_probe>>6)&1});
        }
    }
    void steps(uint64_t n){for(uint64_t i=0;i<n;i++)step();}
    void wait_ticks(uint64_t n){uint64_t t=ticks+n;uint64_t w=0;while(ticks<t){step();need(++w<200000000,"tick watchdog");}}
    void sync(){wait_ticks(1);}
    void reset(bool external=true){
        d.reset=1;d.valid=0;d.rsp_ready=0;d.write=0;d.address=0;d.wdata=0;
        d.xin_external=external;xin_period=1;xin_phase=0;
        line.clear();timed.clear();idle=1;wire_loop=false;logging=false;log.clear();
        steps(3);d.reset=0;step();
    }
    unsigned io(unsigned a,bool w,unsigned v){
        d.address=a;d.write=w;d.wdata=v;d.valid=1;unsigned n=0;
        while(!d.ready){step();need(++n<100,"bus watchdog");}
        step();accept_clock=clocks;accept_tick=ticks;d.valid=0;need(d.rsp_valid,"missing response");unsigned r=d.rdata;
        d.rsp_ready=1;step();d.rsp_ready=0;checks++;return r;
    }
    void out(unsigned a,unsigned v){io(a,true,v);}
    unsigned in(unsigned a){return io(a,false,0);}
    void divisor(unsigned n){unsigned l=in(3);out(3,l|0x80);out(0,n&255);out(1,(n>>8)&255);out(3,l&0x7f);}
    unsigned lsr(){return d.lsr_probe;}
    unsigned iir(){return d.iir_probe;}
    void wait_dr(const std::string& what,uint64_t limit=50000000){uint64_t w=0;while(!(lsr()&1)){step();need(++w<limit,what+": no character");}}
    void wait_temt(){uint64_t w=0;while(!(lsr()&0x40)){step();need(++w<50000000,"TEMT watchdog");}}
    void send(const std::vector<int>& v,int gap=0){line.insert(line.end(),v.begin(),v.end());line.insert(line.end(),gap,1);}

    // ---- Table I (p.4-28) and MR (p.4-27) ------------------------------------
    void reset_values(){
        d.cts_n=0;d.dsr_n=1;d.dcd_n=1;d.ri_n=1;reset();
        need(in(1)==0x00,"reset: IER");need(in(2)==0x01,"reset: IIR");need(in(3)==0x00,"reset: LCR");
        need(in(4)==0x00,"reset: MCR");need(in(5)==0x60,"reset: LSR");need(in(6)==0x10,"reset: MSR XXXX0000 with CTS active");
        need(in(7)==0x00,"reset: SCR");
        need(d.sout==1 && d.rts_n==1 && d.dtr_n==1 && d.out1_n==1 && d.out2_n==1 && d.intr==0,"reset: SOUT, RTS, DTR, OUT1, OUT2 high, INTR low");
        d.cts_n=1;step();in(6);
        // MR leaves RBR and the divisor latches (p.4-27).
        divisor(1);out(3,0x03);sync();send(encode({8,NONE,0},0xa5));wait_dr("MR: receive");
        divisor(0x1234);out(7,0x5a);out(1,0x0f);out(4,0x1f);out(3,0x1b);
        reset();
        need(in(3)==0x00,"MR: LCR");need(in(1)==0x00,"MR: IER");need(in(4)==0x00,"MR: MCR");need(in(7)==0x00,"MR: SCR");
        need(in(5)==0x60,"MR: LSR");
        out(3,0x80);need(in(0)==0x34 && in(1)==0x12,"MR keeps the divisor latches");out(3,0x00);
        need(in(0)==0xa5,"MR keeps the receiver buffer");
        cases++;
    }
    // ---- Table II (p.4-29), register addresses (p.4-26) --------------------------
    void registers(){
        reset();
        out(1,0xff);need(in(1)==0x0f,"IER bits 7-4 are 0");out(1,0x05);
        for(unsigned v=0;v<256;v++){out(3,v);need(in(3)==v,"LCR reads back "+hx(v));}
        out(3,0x00);
        for(unsigned v=0;v<256;v++){out(4,v);need(in(4)==(v&0x1f),"MCR bits 7-5 are 0 "+hx(v));}
        out(4,0);in(6);
        for(unsigned v=0;v<256;v++){out(7,v);need(in(7)==v,"SCR "+hx(v));}
        out(3,0x80);
        for(unsigned v=0;v<256;v++){out(0,v);out(1,v^0xff);need(in(0)==v && in(1)==(v^0xff),"DLL/DLM "+hx(v));}
        out(3,0x00);
        need(in(1)==0x05,"DLM writes do not reach IER");need(lsr()==0x60,"DLL writes do not reach THR");
        out(2,0xff);need(in(2)==0x01,"IIR is read only");
        out(5,0x1f);need(in(5)==0x60,"LSR writes are ignored");
        out(6,0xff);need(in(6)==0x00,"MSR writes are ignored");
        cases++;
    }
    // ---- 8.3 baud generator (p.4-31) ------------------------------------------
    void baud(){
        reset();
        for(unsigned n:{1u,2u,3u,12u,96u,384u,1000u,65535u,0u}){
            divisor(n);bauds.clear();record_bauds=true;uint64_t w=0;
            while(bauds.size()<4){step();need(++w<400000,"BAUDOUT watchdog");}
            record_bauds=false;
            for(size_t i=1;i<bauds.size();i++)need(bauds[i]-bauds[i-1]==(n?n:65536u),"BAUDOUT period for divisor "+std::to_string(n));
        }
        xin_period=3;divisor(5);bauds.clear();record_bauds=true;
        while(bauds.size()<4)step();record_bauds=false;
        for(size_t i=1;i<bauds.size();i++)need(bauds[i]-bauds[i-1]==15,"BAUDOUT = XIN / divisor");
        xin_period=1;
        // Loading a latch loads the counter at once.
        divisor(1000);out(3,0x80);
        for(auto [a,v,n]:{std::tuple<unsigned,unsigned,unsigned>{1,0,0xe8},{0,10,10},{1,2,0x20a}}){
            steps(300);bauds.clear();record_bauds=true;out(a,v);
            uint64_t w=0;while(bauds.empty()||bauds.back()<=accept_clock){step();need(++w<5000,"BAUDOUT after load");}
            uint64_t first=0;for(auto t:bauds)if(t>accept_clock){first=t;break;}
            record_bauds=false;
            need(first-accept_clock==n,"divisor latch load: counter loaded at once with "+std::to_string(n));
        }
        out(3,0);cases++;
    }
    // ---- XIN enable ------------------------------------------------------------
    void xin(){
        reset(false);
        uint64_t g=std::gcd<uint64_t>(clock_hz,1843200),step_n=1843200/g,mod=clock_hz/g;
        uint64_t lo=clock_hz/1843200,hi=(clock_hz+1843199)/1843200,count=0,last=0,first=0;
        for(uint64_t i=0;i<mod*4;i++){
            step();
            if(d.xin_tick){
                if(last){need(clocks-last==lo||clocks-last==hi,"XIN period");}else first=clocks;
                last=clocks;count++;
            }
        }
        need(count==step_n*4,"XIN average rate exact: "+std::to_string(count)+" pulses in "+std::to_string(mod*4)+" clocks");(void)first;
        cases++;
    }
    // ---- Transmitter Timing (p.4-25), tSI, tIRS, tSTI (p.4-23) -------------------
    std::vector<Log> capture_from(uint64_t t0,uint64_t n){
        std::vector<Log> r;for(auto& e:log)if(e.tick>t0 && e.tick<=t0+n)r.push_back(e);return r;
    }
    void tx_timing(){
        reset();divisor(2);
        for(Fmt f:{Fmt{8,NONE,0},Fmt{8,NONE,1},Fmt{5,NONE,1},Fmt{7,EVEN,0}}){
            out(3,lcr_of(f));log.clear();logging=true;out(0,0x55);uint64_t t0=accept_tick;
            std::vector<int> e=encode(f,0x55);uint64_t len=24+e.size();
            wait_ticks(len+40-(ticks-t0));
            auto r=capture_from(t0,len+40);need(r.size()==len+40,"TX log");
            for(uint64_t i=0;i<r.size();i++){
                uint64_t rel=i+1;
                int so=rel<24?1:(rel<len?e[rel-24]:1);
                need(r[i].sout==so,"TX "+name(f)+": SOUT at tick "+std::to_string(rel));
                need(r[i].thre==(rel>=16),"TX "+name(f)+": THRE 16 ticks after the write (tSI), tick "+std::to_string(rel));
                need(r[i].temt==(rel>=len),"TX "+name(f)+": TEMT at the end of the stop bits, tick "+std::to_string(rel));
            }
            chars_tx++;
            // Back to back: the next start bit follows the stop bits at once and THRE
            // returns 8 ticks into it (tSTI).
            log.clear();out(0,0x0f);t0=accept_tick;wait_ticks(17-(ticks-t0));out(0,0xf0);
            std::vector<int> e1=encode(f,0x0f),e2=encode(f,0xf0);uint64_t s2=24+e1.size(),end=s2+e2.size();
            wait_ticks(end+20-(ticks-t0));
            r=capture_from(t0,end+20);
            for(uint64_t i=0;i<r.size();i++){
                uint64_t rel=i+1;if(rel<accept_tick-t0+1)continue;
                int so=rel<24?1:rel<s2?e1[rel-24]:rel<end?e2[rel-s2]:1;
                need(r[i].sout==so,"TX back to back "+name(f)+": SOUT at tick "+std::to_string(rel));
                if(rel>accept_tick-t0)need(r[i].thre==(rel>=s2+8),"TX back to back "+name(f)+": THRE 8 ticks into the next start bit (tSTI), tick "+std::to_string(rel));
                need(r[i].temt==(rel>=end),"TX back to back "+name(f)+": TEMT, tick "+std::to_string(rel));
            }
            logging=false;chars_tx+=2;
        }
        cases++;
    }
    void tx_formats(){
        reset();divisor(1);
        for(Fmt f:all_formats()){
            out(3,lcr_of(f));
            for(unsigned ch:{0x00u,0xffu,0x55u,0xaau,unsigned(rng()&255),unsigned(rng()&255)}){
                log.clear();logging=true;out(0,ch);uint64_t t0=accept_tick;
                std::vector<int> e=encode(f,ch);uint64_t len=24+e.size();
                wait_ticks(len+2-(ticks-t0));auto r=capture_from(t0,len+2);logging=false;
                for(uint64_t i=23;i<r.size();i++){
                    uint64_t rel=i+1;int so=rel<len?e[rel-24]:1;
                    need(r[i].sout==so,"TX format "+name(f)+" char "+hx(ch)+": SOUT at tick "+std::to_string(rel));
                    need(r[i].temt==(rel>=len),"TX format "+name(f)+": TEMT tick "+std::to_string(rel));
                }
                chars_tx++;
            }
        }
        cases++;
    }
    // ---- Receiver Timing (p.4-25), 8.4 (p.4-31) ---------------------------------
    // The character is queued right after a tick t0: the start bit is seen at
    // t0+1, sampled 8 RCLKs later at t0+9, and every bit 16 RCLKs after that.
    void receive_exact(Fmt f,unsigned ch,const std::string& what){
        while(!line.empty())step();
        sync();uint64_t t0=ticks;send(encode(f,ch),3);
        uint64_t stop_tick=t0+9+16*uint64_t(1+f.bits+(f.par?1:0));
        while(ticks<stop_tick){step();need(!(lsr()&1),what+": DR before the stop sample");}
        need(!(lsr()&1),what+": DR at the stop sample clock");step();
        need(lsr()&1,what+": DR one clock after the stop sample");
        unsigned l=in(5);need((l&0x1e)==0,what+": no error, LSR "+hx(l));
        unsigned r=in(0);need(r==(ch&mask(f)),what+": RBR "+hx(r)+" expected "+hx(ch&mask(f)));
        need(!(lsr()&1),what+": reading RBR resets DR");chars_rx++;
    }
    void rx_formats(){
        reset();divisor(1);
        for(Fmt f:all_formats()){
            out(3,lcr_of(f));
            for(unsigned ch:{0x00u,0xffu,0x55u,0xaau,unsigned(rng()&255),unsigned(rng()&255)})receive_exact(f,ch,"RX "+name(f)+" char "+hx(ch));
        }
        cases++;
    }
    void rx_errors(){
        reset();divisor(1);
        // PE in every parity mode (p.4-31).
        for(Fmt f:{Fmt{7,ODD,0},Fmt{8,EVEN,0},Fmt{7,MARK,0},Fmt{8,SPACE,1},Fmt{5,ODD,1}}){
            out(3,lcr_of(f));
            for(unsigned ch:{0x00u,0x5au,0x7fu}){
                sync();send(encode(f,ch,true),2);wait_dr("PE "+name(f));steps(2);
                unsigned l=in(5);need(l==0x65,"PE "+name(f)+": LSR "+hx(l));
                need(in(0)==(ch&mask(f)),"PE: character kept");need(in(5)==0x60,"reading LSR resets PE");
                sync();send(encode(f,ch,false),2);wait_dr("parity good "+name(f));
                need(in(5)==0x61,"good parity "+name(f));in(0);chars_rx+=2;
            }
        }
        // FE and the resynchronization of p.4-31: the 0 stop bit is taken as the
        // next start bit and the data bits follow.
        Fmt f{8,NONE,0};out(3,lcr_of(f));
        {
            sync();std::vector<int> a=encode(f,0x5a,false,0);   // stop slot is 0
            for(int i=0;i<8;i++)a.insert(a.end(),16,(0x3c>>i)&1);
            a.insert(a.end(),16,1);send(a,4);
            wait_dr("FE");unsigned l=in(5);need(l==0x69,"FE: LSR "+hx(l));
            need(in(0)==0x5a,"FE: character");
            wait_dr("resynchronized character");l=in(5);need(l==0x61,"after FE the receiver resynchronizes: LSR "+hx(l));
            need(in(0)==0x3c,"after FE the receiver resynchronizes: character");chars_rx+=2;
        }
        // BI: spacing for a whole character (p.4-31): one 0 character with FE and BI,
        // and PE when the parity of the 0 bits is wrong.
        for(Fmt g:{Fmt{8,NONE,0},Fmt{7,EVEN,0},Fmt{8,ODD,0}}){
            out(3,lcr_of(g));sync();
            std::vector<int> b(400,0);send(b);
            wait_dr("break "+name(g));unsigned l=in(5);
            unsigned want=0x60|0x19|(g.par==ODD?0x04:0);
            need(l==want,"BI "+name(g)+": LSR "+hx(l)+" expected "+hx(want));need(in(0)==0,"BI: 0 character");
            while(!line.empty()){step();need(!(lsr()&1),"break: one character only");}
            // Half a bit time of marking is needed to restart (p.4-31).
            std::vector<int> c(7,1);c.insert(c.end(),60,0);c.insert(c.end(),8,1);send(c);
            while(!line.empty()){step();need(!(lsr()&1),"break: restart needs 8 RCLKs of marking");}
            receive_exact(g,0x42,"after break "+name(g));chars_rx++;
        }
        // OE (p.4-31): the second character replaces the first.
        out(3,lcr_of(f));sync();send(encode(f,0x11),2);send(encode(f,0x22),2);
        while(!line.empty())step();steps(4);
        unsigned l=in(5);need(l==0x63,"OE: LSR "+hx(l));need(in(5)==0x61,"reading LSR resets OE, not DR");
        need(in(0)==0x22,"OE: the next character destroys the previous one");chars_rx+=2;
        // False start (p.4-19): a start bit must still be 0 at its sample.
        sync();{std::vector<int> s(8,0);s.insert(s.end(),300,1);send(s);}
        while(!line.empty()){step();need(!(lsr()&1),"false start: 8 RCLKs of spacing is no start bit");}
        sync();{std::vector<int> s(9,0);s.insert(s.end(),300,1);send(s);}
        wait_dr("start bit of 9 RCLKs");l=in(5);need(l==0x61,"start of 9 RCLKs: LSR "+hx(l));need(in(0)==0xff,"start of 9 RCLKs: character");
        line.clear();cases++;
    }
    // ---- Table V (p.4-31), 8.5, 8.6 (p.4-32) ------------------------------------
    void interrupts(){
        reset();divisor(1);Fmt f{8,ODD,0};out(3,lcr_of(f));
        sync();send(encode(f,0x33,true),2);wait_dr("IIR: character");
        d.cts_n=0;step();
        need(in(2)==0x01 && d.intr==0,"IIR: disabled interrupts are not indicated");
        out(1,0x0f);
        need(d.intr==1,"INTR with enabled interrupts");
        need(in(2)==0x06,"IIR: receiver line status first");need(in(2)==0x06,"IIR: reading IIR does not reset line status");
        in(5);need(in(2)==0x04,"IIR: received data second");
        in(0);need(in(2)==0x02,"IIR: THRE third, not reset by IIR reads of other sources");
        need(in(2)==0x00,"IIR: reading IIR resets THRE when it is indicated; MODEM status fourth");
        in(6);need(in(2)==0x01 && d.intr==0,"IIR: reading MSR resets MODEM status");
        // THRE: reset by writing THR, raised again when the character moves to TSR.
        out(1,0x00);need(in(2)==0x01,"IIR: THRE disabled");out(1,0x02);need(in(2)==0x02,"IIR: THRE raised when its enable is set");
        out(0,0x99);need(in(2)==0x01 && d.intr==0,"IIR: writing THR resets THRE");
        uint64_t w=0;while(!(lsr()&0x20)){step();need(++w<1000,"THRE watchdog");}
        step();need(iir()==0x02 && d.intr==1,"IIR: THRE when THR empties");
        wait_temt();
        // Each enable alone.
        out(1,0x00);sync();send(encode(f,0x01,true),2);wait_dr("IIR enables");d.dcd_n=0;step();
        out(1,0x04);need(in(2)==0x06,"IER bit 2 alone");out(1,0x01);need(in(2)==0x04,"IER bit 0 alone");
        out(1,0x08);need(in(2)==0x00,"IER bit 3 alone");out(1,0x00);need(in(2)==0x01 && d.intr==0,"IER 0");
        in(5);in(0);in(6);d.cts_n=1;d.dcd_n=1;step();in(6);
        cases++;
    }
    // ---- 8.7, 8.8 (p.4-32, p.4-33), pins (p.4-27) ------------------------------
    void modem(){
        d.cts_n=1;d.dsr_n=1;d.dcd_n=1;d.ri_n=1;reset();
        need(in(6)==0x00,"MSR idle");
        d.cts_n=0;step();need(in(6)==0x11,"DCTS");need(in(6)==0x10,"reading MSR resets DCTS");
        d.dsr_n=0;step();need(in(6)==0x32,"DDSR");need(in(6)==0x30,"reading MSR resets DDSR");
        d.ri_n=0;step();need(in(6)==0x70,"RI becoming active is no TERI");
        d.ri_n=1;step();need(in(6)==0x34,"TERI when RI goes from low to high");need(in(6)==0x30,"reading MSR resets TERI");
        d.dcd_n=0;step();need(in(6)==0xb8,"DDCD");need(in(6)==0xb0,"reading MSR resets DDCD");
        d.dcd_n=1;step();need(in(6)==0x38,"DDCD on DCD going inactive");
        d.cts_n=1;d.dsr_n=1;step();in(6);
        out(1,0x08);d.dsr_n=0;step();need(d.intr==1 && in(2)==0x00,"MODEM status interrupt");in(6);need(d.intr==0,"MSR read resets it");
        d.dsr_n=1;step();in(6);out(1,0);
        for(unsigned m=0;m<16;m++){
            out(4,m);
            need(d.dtr_n==!(m&1) && d.rts_n==!(m&2) && d.out1_n==!(m&4) && d.out2_n==!(m&8),"MCR bits 0-3 drive DTR, RTS, OUT1, OUT2 low, "+hx(m));
        }
        out(4,0);in(6);
        // Loop mode: outputs inactive, MSR from MCR (CTS=RTS, DSR=DTR, RI=OUT1, DCD=OUT2).
        out(4,0x10);in(6);
        for(unsigned m=0;m<16;m++){
            d.cts_n=rng()&1;d.dsr_n=rng()&1;d.dcd_n=rng()&1;d.ri_n=rng()&1;
            out(4,0x10|m);
            need(d.dtr_n==1 && d.rts_n==1 && d.out1_n==1 && d.out2_n==1 && d.sout==1,"loop: MODEM outputs and SOUT inactive");
            unsigned want=((m&8)?0x80u:0u)|((m&4)?0x40u:0u)|((m&1)?0x20u:0u)|((m&2)?0x10u:0u);
            need((in(6)&0xf0)==want,"loop: MSR from MCR, "+hx(m));
        }
        out(4,0x10);in(6);out(4,0x12);need(in(6)==0x11,"loop: DCTS from RTS");
        out(4,0x16);need(in(6)==0x50,"loop: OUT1 active is no TERI");out(4,0x12);need(in(6)==0x14,"loop: TERI from OUT1");
        out(4,0x1a);need(in(6)==0x98,"loop: DDCD from OUT2");out(4,0x1b);need(in(6)==0xb2,"loop: DDSR from DTR");
        out(4,0);d.cts_n=1;d.dsr_n=1;d.dcd_n=1;d.ri_n=1;step();in(6);
        cases++;
    }
    void loopback(){
        reset();divisor(1);out(4,0x10);idle=0;   // SIN held spacing: disconnected in loop mode
        for(Fmt f:{Fmt{8,NONE,0},Fmt{7,EVEN,0},Fmt{5,MARK,1},Fmt{6,ODD,1},Fmt{8,SPACE,0}}){
            out(3,lcr_of(f));
            for(unsigned ch:{0x00u,0xa5u,0x5au,unsigned(rng()&255)}){
                out(0,ch);uint64_t w=0;
                while(!(lsr()&1)){step();need(d.sout==1,"loop: SOUT marking");need(++w<10000,"loop: no character");}
                need((in(5)&0x1e)==0,"loop: no error");
                need(in(0)==(ch&mask(f)),"loop: transmitted data is received, "+name(f));chars_rx++;chars_tx++;
            }
        }
        // Break acts only on SOUT (p.4-30); SOUT is marking in loop mode.
        out(3,0x43);out(0,0x6b);wait_dr("loop with break");need(d.sout==1,"loop: SOUT marking with break");
        need((in(5)&0x1e)==0 && in(0)==0x6b,"loop: break does not reach the looped data");
        out(1,0x01);out(0,0x12);wait_dr("loop interrupt");step();step();need(d.intr==1 && in(2)==0x04,"loop: receiver interrupt operational");
        in(0);out(4,0);idle=1;cases++;
    }
    void break_tx(){
        reset();divisor(1);out(3,0x03);
        log.clear();logging=true;out(0,0x81);uint64_t t0=accept_tick;wait_ticks(220-(ticks-t0));
        auto ref=capture_from(t0,220);logging=false;
        out(3,0x43);need(d.sout==0,"break: SOUT spacing at once");
        log.clear();logging=true;out(0,0x81);t0=accept_tick;wait_ticks(220-(ticks-t0));
        auto r=capture_from(t0,220);logging=false;
        need(r.size()==ref.size(),"break log");
        for(size_t i=0;i<r.size();i++){
            need(r[i].sout==0,"break: SOUT stays spacing");
            need(r[i].thre==ref[i].thre && r[i].temt==ref[i].temt,"break: no effect on the transmitter logic");
        }
        out(3,0x03);need(d.sout==1,"break cleared: SOUT marking");chars_tx+=2;cases++;
    }
    // SOUT wired to SIN with the XIN enable from the service clock.
    void external_loop(){
        struct Run{unsigned div;Fmt f;};
        for(Run run:{Run{96,{7,NONE,0}},Run{12,{8,NONE,0}},Run{1,{8,NONE,0}},Run{1,{7,EVEN,0}},Run{2,{8,ODD,1}},Run{6,{5,NONE,1}},Run{3,{6,MARK,0}}}){
            reset(false);divisor(run.div);out(3,lcr_of(run.f));wire_loop=true;
            // Bit time on SOUT: the start bit of 01h.
            out(0,0x01);uint64_t w=0;while(d.sout){step();need(++w<1000000,"no start bit");}
            uint64_t s=clocks;while(!d.sout)step();uint64_t len=clocks-s;
            double exact=16.0*run.div*double(clock_hz)/1843200.0;
            need(len+2>=uint64_t(exact) && len<=uint64_t(exact)+2,"bit time at divisor "+std::to_string(run.div)+": "+std::to_string(len)+" clocks");
            wait_dr("external loop");in(5);in(0);
            std::vector<unsigned> tx,rx;for(int i=0;i<6;i++)tx.push_back(rng()&mask(run.f));
            size_t k=0;w=0;
            while(rx.size()<tx.size()){
                if(k<tx.size() && (lsr()&0x20))out(0,tx[k++]);
                if(lsr()&1){unsigned l=in(5);need((l&0x1e)==0,"external loop: LSR "+hx(l));rx.push_back(in(0));}
                step();need(++w<100000000,"external loop watchdog");
            }
            need(rx==tx,"external loop "+name(run.f)+" divisor "+std::to_string(run.div));
            chars_tx+=7;chars_rx+=7;wire_loop=false;
        }
        cases++;
    }
    // A Microsoft-protocol serial mouse at 1200 bit/s, 7 data bits, 1 stop bit,
    // sending on its own clock, including a 2% fast and a 2% slow sender.
    void mouse(){
        for(double skew:{1.0,1.02,0.98}){
            reset(false);divisor(96);out(3,0x02);out(4,0x0b);
            std::vector<unsigned> bytes={0x4d,0x60,0x05,0x3a,0x4c,0x01,0x3f,0x70,0x00,0x00};
            double bit=double(clock_hz)/(1200.0*skew),t=double(clocks+1000);
            for(unsigned b:bytes){
                std::vector<int> lv{0};for(int i=0;i<7;i++)lv.push_back((b>>i)&1);lv.push_back(1);
                for(int v:lv){timed.push_back({uint64_t(t),v});t+=bit;}
                t+=bit*double(rng()%3);
            }
            std::vector<unsigned> rx;uint64_t w=0;
            while(rx.size()<bytes.size()){
                if(lsr()&1){unsigned l=in(5);need((l&0x1e)==0,"mouse: LSR "+hx(l));rx.push_back(in(0));}
                step();need(++w<200000000,"mouse watchdog");
            }
            need(rx==bytes,"mouse bytes at 1200 bit/s, sender rate x"+std::to_string(skew));chars_rx+=bytes.size();
        }
        cases++;
    }
    // One accepted request, held response.
    void bus(){
        reset();divisor(1);out(3,0x03);sync();send(encode({8,NONE,0},0x6e),2);wait_dr("bus");out(7,0x11);
        d.address=0;d.write=0;d.valid=1;step();d.valid=0;need(d.rsp_valid,"bus: response");
        unsigned r=d.rdata;
        d.address=7;d.write=1;d.wdata=0x77;d.valid=1;
        for(int i=0;i<10;i++){step();need(!d.ready && d.rsp_valid && d.rdata==r,"bus: response held, no new request accepted");}
        d.valid=0;step();d.rsp_ready=1;step();d.rsp_ready=0;
        need(r==0x6e,"bus: RBR data");need(!(lsr()&1),"bus: DR reset once");need(in(7)==0x11,"bus: request withdrawn while not ready is not accepted");
        cases++;
    }
    void run_all(){
        d.eval();clock_hz=d.clock_hz;need(clock_hz>=2*1843200,"CLOCK_HZ");
        reset_values();registers();baud();xin();tx_timing();tx_formats();rx_formats();rx_errors();
        interrupts();modem();loopback();break_tx();external_loop();mouse();bus();
        std::cout<<"{\"passed\":true,\"clock_hz\":"<<clock_hz<<",\"cases\":"<<cases<<",\"cycles\":"<<clocks<<",\"ticks\":"<<ticks
                 <<",\"characters_sent\":"<<chars_tx<<",\"characters_received\":"<<chars_rx<<",\"checks\":"<<checks+needs<<"}\n";
    }
};
int main(){try{Bench b;b.run_all();return 0;}catch(const std::exception& e){std::cerr<<e.what()<<'\n';return 2;}}
