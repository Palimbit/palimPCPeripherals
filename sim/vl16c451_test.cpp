// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// palim_vl16c451 against the Silicon Logic LD1107/16C451 data sheet (printed
// pages 2-3 to 2-20, "p.") and the Texas Instruments TL16C451 data sheet
// (SLLS053C, "TI p."): reset states of registers and pins (p.2-12), every
// register of the UART (p.2-8 to p.2-10, p.2-15) and of the printer port
// (p.2-11 to p.2-14), the baud generator (p.2-12, p.2-17), serial framing for
// 5 to 8 bits, every parity mode and 1, 1 1/2 and 2 stop bits (p.2-9), the
// transmitter and receiver timing (p.2-8, p.2-16, p.2-17, p.2-20), the line
// status errors (p.2-10), the interrupt priority and reset rules (p.2-9,
// TI p.17), the modem registers and loop-back mode (p.2-10), the direction
// table of the printer port (p.2-13), its status, control and command
// registers and the ACK~ interrupt (p.2-6, p.2-11), and the bus strobes.
// Serial timing is counted in cycles of the internal 16x clock ("ticks").
#include "Vpalim_vl16c451.h"
#include "verilated.h"
#include <cstdint>
#include <cstdio>
#include <deque>
#include <iostream>
#include <random>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>
static uint64_t needs=0;
static void need(bool b,const std::string& s){needs++;if(!b)throw std::runtime_error(s);}
static std::string hx(unsigned v){char b[16];std::snprintf(b,sizeof b,"%02x",v);return b;}
enum{NONE=0,ODD=1,EVEN=2,ONE=3,ZERO=4};
struct Fmt{int bits;int par;int stb;};
static std::string name(Fmt f){static const char* p="NOE10";return std::to_string(f.bits)+p[f.par]+(f.stb?(f.bits==5?"1.5":"2"):"1");}
// LCR (p.2-9): word length, stop bits, parity enable, even parity, forced parity.
static unsigned lcr_of(Fmt f){return unsigned(f.bits-5)|(f.stb?4u:0u)|(f.par?8u:0u)|((f.par==EVEN||f.par==ZERO)?0x10u:0u)|(f.par>=ONE?0x20u:0u);}
static unsigned mask(Fmt f){return (1u<<f.bits)-1;}
static int parity_bit(Fmt f,unsigned ch){
    int odd_ones=__builtin_popcount(ch&mask(f))&1;
    switch(f.par){case ODD:return !odd_ones;case EVEN:return odd_ones;case ONE:return 1;case ZERO:return 0;default:return -1;}
}
static int stop_ticks(Fmt f){return f.stb?(f.bits==5?24:32):16;}
// One level per tick: start, data bit 0 first, parity, stop.
static std::vector<int> encode(Fmt f,unsigned ch,bool bad_parity=false,int stop_level=1){
    std::vector<int> v(16,0);
    for(int i=0;i<f.bits;i++)v.insert(v.end(),16,(ch>>i)&1);
    if(f.par)v.insert(v.end(),16,parity_bit(f,ch)^int(bad_parity));
    v.insert(v.end(),stop_ticks(f),stop_level);
    return v;
}
static int frame_bits(Fmt f){return 1+f.bits+(f.par?1:0);}   // start, data, parity
static std::vector<Fmt> all_formats(){
    std::vector<Fmt> v;
    for(int b=5;b<=8;b++)for(int p=0;p<5;p++)for(int s=0;s<2;s++)v.push_back({b,p,s});
    return v;
}
struct Bench{
    VerilatedContext c;Vpalim_vl16c451 d{&c};
    uint64_t clocks=0,ticks=0,checks=0,chars_tx=0,chars_rx=0;unsigned cases=0;
    int xp=1,xph=0;                      // one XTAL1 cycle every xp clocks
    std::deque<int> line;int idle=1;bool wire_loop=false;
    std::deque<std::pair<uint64_t,int>> timed;   // (clock, level) for a sender on its own clock
    bool logging=false;
    struct Log{uint64_t tick;int sout,thre,temt;};std::vector<Log> log;
    std::vector<uint64_t> bauds;bool record_bauds=false;
    uint64_t wr_clock=0,wr_tick=0;
    unsigned pull_low=0;                 // bit 0 STROBE~, 1 AUTOFDXT~, 2 INIT~, 3 SLCTIN~ held low from outside
    std::mt19937 rng{20261124};
    void step(){
        if(++xph>=xp){xph=0;d.xtal1_tick=1;}else d.xtal1_tick=0;
        if(wire_loop)d.sin=d.sout;else if(!line.empty())d.sin=line.front();else if(timed.empty())d.sin=idle;
        while(!timed.empty() && timed.front().first<=clocks){d.sin=timed.front().second;timed.pop_front();}
        // Open-drain control pins: low when the chip or the outside pulls.
        d.strobe_n_in=d.strobe_n_out && !(pull_low&1);d.autofdxt_n_in=d.autofdxt_n_out && !(pull_low&2);
        d.init_n_in=d.init_n_out && !(pull_low&4);d.slctin_n_in=d.slctin_n_out && !(pull_low&8);
        d.clk=0;d.eval();bool tick=d.baud_probe;d.clk=1;d.eval();clocks++;d.clk=0;d.eval();
        if(record_bauds && d.baud_probe)bauds.push_back(clocks);
        if(tick){
            ticks++;if(!line.empty())line.pop_front();
            if(logging)log.push_back({ticks,int(d.sout),(d.lsr_probe>>5)&1,(d.lsr_probe>>6)&1});
        }
    }
    void steps(uint64_t n){for(uint64_t i=0;i<n;i++)step();}
    void wait_ticks(uint64_t n){uint64_t t=ticks+n;uint64_t w=0;while(ticks<t){step();need(++w<200000000,"tick watchdog");}}
    void quiet_inputs(){
        d.cts_n=1;d.dsr_n=1;d.cd_n=1;d.ri_n=1;d.biden=0;d.enirq_n=1;d.pd_in=0;
        d.error_n=1;d.slct=1;d.busy=0;d.pe=0;d.ack_n=1;pull_low=0;
    }
    void reset(){
        d.csa_n=1;d.csp_n=1;d.ior_n=1;d.iow_n=1;d.a=0;d.d_in=0;
        xp=1;xph=0;line.clear();timed.clear();idle=1;wire_loop=false;logging=false;log.clear();
        d.reset_n=0;steps(3);d.reset_n=1;step();
    }
    // One read cycle: the data are there in the clock IOR~ goes low and stay.
    unsigned rd(bool par,unsigned a,int hold=2){
        d.csa_n=par;d.csp_n=!par;d.a=a;d.ior_n=0;d.eval();
        need(d.rdout,"RDOUT high during a read");unsigned v=d.d_out;
        for(int i=0;i<hold;i++){step();need(d.rdout && d.d_out==v,"read data held for the whole strobe");}
        d.ior_n=1;d.csa_n=1;d.csp_n=1;d.eval();need(!d.rdout,"RDOUT low after the read");step();checks++;return v;
    }
    // One write cycle: the register changes when IOW~ rises; one idle clock follows.
    void wr(bool par,unsigned a,unsigned v,int hold=2){
        d.csa_n=par;d.csp_n=!par;d.a=a;d.d_in=v;d.iow_n=0;steps(hold);
        d.iow_n=1;d.csa_n=1;d.csp_n=1;step();wr_clock=clocks;wr_tick=ticks;step();checks++;
    }
    unsigned in(unsigned a){return rd(false,a);}
    void out(unsigned a,unsigned v){wr(false,a,v);}
    unsigned pin(unsigned a){return rd(true,a);}
    void pout(unsigned a,unsigned v){wr(true,a,v);}
    void divisor(unsigned n){unsigned l=in(3);out(3,l|0x80);out(0,n&255);out(1,(n>>8)&255);out(3,l&0x7f);}
    unsigned lsr(){return d.lsr_probe;}
    unsigned isr(){return d.isr_probe;}
    void wait_dr(const std::string& what,uint64_t limit=50000000){uint64_t w=0;while(!(lsr()&1)){step();need(++w<limit,what+": no character");}}
    void wait_thre(){uint64_t w=0;while(!(lsr()&0x20)){step();need(++w<50000000,"THRE watchdog");}}
    void wait_temt(){uint64_t w=0;while(!(lsr()&0x40)){step();need(++w<50000000,"TEMT watchdog");}}
    void send(const std::vector<int>& v,int gap=0){line.insert(line.end(),v.begin(),v.end());line.insert(line.end(),gap,1);}
    void drain(){uint64_t w=0;while(!line.empty()){step();need(++w<50000000,"line watchdog");}}

    // ---- Reset table (p.2-12), RESET~ (p.2-6) ------------------------------------
    void reset_values(){
        quiet_inputs();reset();
        // Leave every register away from its reset value first.
        divisor(1);out(3,0x03);wait_ticks(4);send(encode({8,NONE,0},0xa5),2);wait_dr("reset: receive");
        divisor(0x1234);out(7,0x5a);out(1,0x0f);out(4,0x1f);out(3,0x1b);
        pout(0,0x5a);pout(2,0x3f);pout(1,0xaa);d.ack_n=0;step();d.ack_n=1;step();
        need(d.pd_oe==0 || d.pd_out==0x5a,"reset: setup");
        d.cts_n=0;d.biden=1;
        d.reset_n=0;steps(3);
        need(d.sout==1,"reset: SOUT high during reset");
        need(d.pd_oe==1 && d.pd_out==0,"reset: PD7-PD0 output mode, 0, during reset with BIDEN high");
        d.biden=0;d.reset_n=1;step();
        need(in(1)==0x00,"reset: IER");need(in(2)==0x01,"reset: ISR");need(in(3)==0x00,"reset: LCR");
        need(in(4)==0x00,"reset: MCR");need(in(5)==0x60,"reset: LSR");need(in(6)==0x10,"reset: MSR bits 3-0 are 0, bits 7-4 the inputs");
        need(d.sout==1 && d.rts_n==1 && d.dtr_n==1,"reset: SOUT, RTS~, DTR~ high");
        need(d.ints_oe==0 && d.ints==0,"reset: INTS three state");
        need(d.intp_oe==0,"reset: INTP three state");
        need(d.pd_oe==1 && d.pd_out==0,"reset: PD7-PD0 output mode, 0");
        need(d.strobe_n_out==1 && d.autofdxt_n_out==1 && d.slctin_n_out==1,"reset: STROBE~, AUTOFDXT~, SLCTIN~ high");
        need(d.init_n_out==0,"reset: INIT low");
        need(pin(2)==0xe0,"reset: command register");need(pin(1)==0xdf,"reset: status register, no interrupt pending");
        need(pin(0)==0x00,"reset: port register");
        // What the reset table does not list keeps its contents (TI p.14).
        need(in(7)==0x5a,"reset keeps the scratchpad");
        out(3,0x80);need(in(0)==0x34 && in(1)==0x12,"reset keeps the divisor latches");out(3,0x00);
        need(in(0)==0xa5,"reset keeps the receive holding register");
        d.cts_n=1;step();in(6);
        cases++;
    }
    // ---- Programming table (p.2-8), accessible registers (p.2-15) ------------------
    void registers(){
        quiet_inputs();reset();
        out(1,0xff);need(in(1)==0x0f,"IER bits 7-4 are 0");out(1,0x05);
        for(unsigned v=0;v<256;v++){out(3,v);need(in(3)==v,"LCR reads back "+hx(v));}
        out(3,0x00);
        for(unsigned v=0;v<256;v++){out(4,v);need(in(4)==(v&0x1f),"MCR bits 7-5 are 0 "+hx(v));}
        out(4,0);in(6);
        for(unsigned v=0;v<256;v++){out(7,v);need(in(7)==v,"scratchpad "+hx(v));}
        out(3,0x80);
        for(unsigned v=0;v<256;v++){out(0,v);out(1,v^0xff);need(in(0)==v && in(1)==(v^0xff),"divisor latch "+hx(v));}
        out(0,1);out(1,0);out(3,0x00);
        need(in(1)==0x05,"divisor latch writes do not reach IER");need(lsr()==0x60,"divisor latch writes do not reach THR");
        out(2,0xff);need(in(2)==0x01,"ISR is read only");
        out(5,0x1f);need(in(5)==0x60,"LSR writes are ignored");
        out(6,0xff);need(in(6)==0x00,"MSR writes are ignored");
        cases++;
    }
    // ---- Baud rate generator (p.2-12, p.2-17; TI p.22) ---------------------------------
    void baud(){
        quiet_inputs();reset();
        struct Case{unsigned n;int xp;};
        for(Case k:{Case{1,1},Case{2,1},Case{3,1},Case{12,1},Case{12,3},Case{96,2},Case{1047,1},Case{2304,1},Case{65535,1}}){
            divisor(k.n);xp=k.xp;xph=0;bauds.clear();record_bauds=true;uint64_t w=0;
            while(bauds.size()<4){step();need(++w<1000000,"baud watchdog");}
            record_bauds=false;
            for(size_t i=1;i<bauds.size();i++)need(bauds[i]-bauds[i-1]==uint64_t(k.n)*uint64_t(k.xp),"16x clock is XTAL1 / "+std::to_string(k.n));
            xp=1;
        }
        // Loading a latch loads the counter: the next cycle ends a full divisor later.
        divisor(1000);steps(700);out(3,0x80);out(0,7);bauds.clear();record_bauds=true;out(1,0);uint64_t w0=wr_clock;steps(40);record_bauds=false;
        need(bauds.size()>=3 && bauds[0]==w0+7 && bauds[1]==w0+14,"counter loaded at once by the MSB latch");
        out(1,3);steps(50);bauds.clear();record_bauds=true;out(0,5);w0=wr_clock;steps(800);record_bauds=false;out(3,0);
        need(bauds.size()==1 && bauds[0]==w0+773,"counter loaded at once by the LSB latch");
        // Divisor 0 is outside 1 to 2^16-1 (p.2-17): no 16x clock.
        divisor(0);bauds.clear();record_bauds=true;steps(200000);record_bauds=false;
        need(bauds.empty(),"divisor 0: generator stands still");
        divisor(5);bauds.clear();record_bauds=true;steps(30);record_bauds=false;need(bauds.size()>=5,"divisor 0: restarts with a new divisor");
        cases++;
    }
    // ---- Transmitter timing and format (p.2-9, p.2-16, p.2-20) ----------------------------
    // Returns the log index of tick t.
    const Log& at(uint64_t t,const std::string& what){
        for(const Log& l:log)if(l.tick==t)return l;
        throw std::runtime_error(what+": tick not logged");
    }
    void tx_check(Fmt f,unsigned c1,unsigned c2,unsigned n,int period){
        divisor(n);xp=period;out(3,lcr_of(f));wait_ticks(3);
        std::vector<int> e1=encode(f,c1),e2=encode(f,c2);uint64_t len=e1.size();
        log.clear();logging=true;out(0,c1);uint64_t w=wr_tick;
        need(!(lsr()&0x60),"TX "+name(f)+": THRE and TEMT 0 after the write");
        // T31: the holding register empties 16 cycles after the first 16x clock.
        while(ticks<w+17)step();
        for(uint64_t t=w+1;t<w+17;t++)need(!at(t,"T31").thre,"TX "+name(f)+": T31, THRE before 16 cycles");
        need(at(w+17,"T31").thre==1,"TX "+name(f)+": T31, THRE 16 cycles after the first 16x clock");
        need(!(lsr()&0x40),"TX "+name(f)+": TEMT while the shift register is full");
        out(0,c2);need(!(lsr()&0x20),"TX "+name(f)+": THRE 0 with the second character waiting");
        uint64_t s1=w+25,s2=s1+len,end=s2+len;
        while(ticks<end+4)step();
        logging=false;
        // T30: the start bit begins 24 cycles after the first 16x clock.
        for(uint64_t t=w+1;t<s1;t++)need(at(t,"T30").sout==1,"TX "+name(f)+": T30, start bit before 24 cycles");
        for(uint64_t i=0;i<len;i++)need(at(s1+i,"frame").sout==e1[i],"TX format "+name(f)+" first character, tick "+std::to_string(i));
        for(uint64_t i=0;i<len;i++)need(at(s2+i,"frame").sout==e2[i],"TX format "+name(f)+" second character follows at once, tick "+std::to_string(i));
        // T33: the holding register empties 8 cycles into the next start bit.
        for(uint64_t t=s2;t<s2+8;t++)need(!at(t,"T33").thre,"TX "+name(f)+": T33, THRE before 8 cycles of the start bit");
        need(at(s2+8,"T33").thre==1,"TX "+name(f)+": T33, THRE 8 cycles into the start bit");
        for(uint64_t t=w+1;t<end;t++)need(!at(t,"TEMT").temt,"TX "+name(f)+": TEMT before the end of the stop bits");
        need(at(end,"TEMT").temt==1 && at(end,"TEMT").sout==1,"TX "+name(f)+": TEMT at the end of the stop bits");
        chars_tx+=2;xp=1;
    }
    void tx_timing(){
        quiet_inputs();reset();
        tx_check({8,NONE,0},0x55,0xa3,1,1);tx_check({8,NONE,1},0x81,0x7e,3,2);
        tx_check({5,NONE,1},0x15,0x0a,2,1);tx_check({7,EVEN,0},0x41,0x7f,12,1);
        cases++;
    }
    void tx_formats(){
        quiet_inputs();reset();
        for(Fmt f:all_formats())tx_check(f,rng()&0xff,rng()&0xff,1,1);
        cases++;
    }
    // A write with the holding and the shift register both full is not taken
    // (p.2-8, p.2-10); with the shift register still empty it is.
    void tx_full(){
        quiet_inputs();reset();divisor(1);out(3,0x03);wire_loop=true;wait_ticks(40);
        out(0,0x11);out(0,0x22);                   // shift register empty: the second write replaces the first
        wait_thre();out(0,0x33);out(0,0x44);       // both full: 44h is not accepted
        std::vector<unsigned> got;uint64_t w=0;
        while(w++<2000){if(lsr()&1)got.push_back(in(0));step();}
        need(got==std::vector<unsigned>({0x22,0x33}),"TX: a write with both registers full is not accepted; one with the shift register empty is");
        chars_tx+=2;chars_rx+=2;cases++;
    }
    // ---- Receiver (p.2-8, p.2-17) ---------------------------------------------------------
    // Sends one frame and checks that the character arrives one clock after
    // the stop sample: 7 cycles after the edge is seen for the start bit, 16
    // per bit after that.
    unsigned receive(Fmt f,const std::vector<int>& frame,const std::string& what){
        need(line.empty(),"receive: line busy");
        uint64_t start=ticks+1+4;line.insert(line.end(),4,1);send(frame,4);
        uint64_t stop=start+7+16*uint64_t(frame_bits(f));
        while(ticks<stop){need(!(lsr()&1),what+": DR before the stop sample");step();}
        need(!(lsr()&1),what+": DR at the stop sample");
        step();need(lsr()&1,what+": DR one clock after the stop sample");
        unsigned l=lsr();drain();return l;
    }
    void rx_formats(){
        quiet_inputs();reset();divisor(1);
        for(Fmt f:all_formats()){
            out(3,lcr_of(f));wait_ticks(20);
            for(unsigned ch:{0x00u,0xffu,unsigned(rng()&0xff)}){
                unsigned l=receive(f,encode(f,ch),"RX "+name(f));
                need(l==0x61,"RX "+name(f)+": no error, LSR "+hx(l));
                need(in(0)==(ch&mask(f)),"RX "+name(f)+": data, bits above the word length 0");
                need(!(lsr()&1),"RX: reading the receive holding register resets DR");chars_rx++;
            }
        }
        // The same at a slower 16x clock.
        divisor(3);xp=2;out(3,0x1b);wait_ticks(20);
        need(receive({8,EVEN,0},encode({8,EVEN,0},0x96),"RX divisor 3")==0x61,"RX divisor 3: LSR");need(in(0)==0x96,"RX divisor 3: data");
        xp=1;chars_rx++;cases++;
    }
    void rx_errors(){
        quiet_inputs();reset();divisor(1);
        // Parity error in every parity mode (p.2-10).
        for(int p=ODD;p<=ZERO;p++){
            Fmt f{8,p,0};out(3,lcr_of(f));wait_ticks(20);
            unsigned l=receive(f,encode(f,0x3c,true),"PE");need(l==0x65,"PE "+name(f)+": LSR "+hx(l));
            need(in(5)==0x65 && in(5)==0x61,"PE: reading LSR resets it");need(in(0)==0x3c,"PE: data");
        }
        // Framing error: no valid stop bit.
        Fmt f{8,NONE,0};out(3,lcr_of(f));wait_ticks(20);
        unsigned l=receive(f,encode(f,0x5a,false,0),"FE");need(l==0x69,"FE: LSR "+hx(l)+", framing error without break");
        need(in(5)==0x69 && in(0)==0x5a,"FE: data");
        need(receive(f,encode(f,0xc3),"after FE")==0x61 && in(0)==0xc3,"FE: next character");
        // After the missing stop bit the line stays low: the next start bit
        // needs a falling edge.
        {std::vector<int> v=encode(f,0x5a,false,0);v.insert(v.end(),40,0);
         l=receive(f,v,"FE low");need(l==0x69 && in(0)==0x5a,"FE with the line left low");in(5);
         wait_ticks(400);need(!(lsr()&1),"FE: no start bit without a falling edge");
         need(receive(f,encode(f,0x0f),"after FE low")==0x61 && in(0)==0x0f,"FE: character after the line returned to mark");}
        // Break: SIN low for a character time (p.2-10). One character, however
        // long the break.
        for(int p:{NONE,ODD,EVEN}){
            Fmt g{8,p,0};out(3,lcr_of(g));wait_ticks(20);
            std::vector<int> v(size_t(16*(frame_bits(g)+1)*4),0);
            l=receive(g,v,"BI");unsigned want=p==ODD?0x7d:0x79;
            need(l==want,"BI "+name(g)+": LSR "+hx(l));need(in(5)==want && in(0)==0x00,"BI: character 0");
            wait_ticks(64);need(!(lsr()&1),"BI: one character per break");
            need(receive(g,encode(g,0xe7),"after break")==0x61 && in(0)==0xe7,"BI: character after the break");
        }
        // Overrun (p.2-10).
        out(3,0x03);wait_ticks(20);
        receive(f,encode(f,0x11),"OE first");send(encode(f,0x22),4);drain();l=lsr();
        need(l==0x63,"OE: LSR "+hx(l));need(in(5)==0x63,"OE: LSR read");
        need(lsr()==0x61,"OE: reading LSR resets OE, not DR");need(in(0)==0x22,"OE: the next character replaces the unread one");
        // Start bit check at the mid-bit sample (p.2-8).
        idle=1;wait_ticks(20);
        line.insert(line.end(),7,0);line.insert(line.end(),400,1);drain();
        need(!(lsr()&1),"start bit: 7 cycles low is not a start bit");
        line.insert(line.end(),8,0);line.insert(line.end(),400,1);drain();
        need(lsr()==0x61 && in(0)==0xff,"start bit: 8 cycles low is one");
        chars_rx+=14;cases++;
    }
    // ---- Interrupts (p.2-8, p.2-9; TI p.17) ---------------------------------------------------
    void interrupts(){
        quiet_inputs();reset();divisor(1);out(3,0x03);wait_ticks(20);Fmt f{8,NONE,0};
        receive(f,encode(f,0x77,false,0),"int");d.cts_n=0;step();
        need(isr()==0x01 && !d.ints,"interrupts: nothing with IER 0");
        need(in(6)==0x11,"interrupts: MSR");d.cts_n=1;step();
        out(1,0x0f);
        need(d.ints==1,"INTS high with a source pending");
        need(d.ints_oe==0,"INTS three state while MCR bit 3 is 0");out(4,0x08);need(d.ints_oe==1,"INTS driven with MCR bit 3 set");
        need(in(2)==0x06,"ISR: line status first");need(in(2)==0x06,"ISR: reading it does not reset the line status interrupt");
        in(5);need(in(2)==0x04,"ISR: received data second");
        need(in(2)==0x04,"ISR: received data, not reset by ISR reads of other sources");
        in(0);need(isr()==0x02,"ISR: transmitter holding register empty third");
        need(in(2)==0x02,"ISR: THRE read");need(isr()==0x00,"ISR: THRE reset by reading the ISR; modem status fourth");
        need(d.ints==1,"INTS high for modem status");in(6);
        need(isr()==0x01 && d.ints==0,"ISR: nothing pending after reading MSR");
        // THRE: reset by a write of the holding register, back when it empties.
        out(1,0x00);out(1,0x02);need(isr()==0x02,"THRE interrupt when its enable is set with the register empty");
        out(0,0x12);need(isr()==0x01 && !d.ints,"THRE interrupt reset by a write of the holding register");
        wait_thre();step();need(isr()==0x02 && d.ints,"THRE interrupt when the holding register empties");
        out(1,0x00);need(isr()==0x01,"THRE interrupt gone with its enable");wait_temt();
        // Each enable alone.
        receive(f,encode(f,0x31,false,0),"int alone");d.dsr_n=0;step();
        out(1,0x01);need(isr()==0x04,"IER bit 0 alone");
        out(1,0x04);need(isr()==0x06,"IER bit 2 alone");
        out(1,0x08);need(isr()==0x00 && d.ints,"IER bit 3 alone");
        out(1,0x02);need(isr()==0x02,"IER bit 1 alone");
        out(4,0x00);need(d.ints_oe==0 && d.ints==1,"INTS three state again with MCR bit 3 cleared");
        d.dsr_n=1;cases++;
    }
    // ---- Modem lines and loop-back mode (p.2-5, p.2-9, p.2-10; TI p.20) --------------------------
    void modem(){
        quiet_inputs();reset();
        need(in(6)==0x00,"MSR idle");
        d.cts_n=0;step();need(in(6)==0x11,"MSR: CTS~ low");need(in(6)==0x10,"MSR: read resets the change bits");
        d.cts_n=1;step();need(in(6)==0x01,"MSR: CTS~ high");
        d.dsr_n=0;step();need(in(6)==0x22,"MSR: DSR~ low");d.dsr_n=1;step();need(in(6)==0x02,"MSR: DSR~ high");
        d.cd_n=0;step();need(in(6)==0x88,"MSR: CD~ low");d.cd_n=1;step();need(in(6)==0x08,"MSR: CD~ high");
        d.ri_n=0;step();need(in(6)==0x40,"MSR: RI~ going low does not set bit 2");
        d.ri_n=1;step();need(in(6)==0x04,"MSR: RI~ from low to high sets bit 2");
        out(4,0x01);need(d.dtr_n==0 && d.rts_n==1,"MCR bit 0: DTR~ low");
        out(4,0x02);need(d.dtr_n==1 && d.rts_n==0,"MCR bit 1: RTS~ low");
        out(4,0x00);in(6);
        // Loop-back: the MCR bits are the modem inputs.
        d.cts_n=0;d.dsr_n=0;d.cd_n=0;d.ri_n=0;step();in(6);
        out(4,0x10);need((in(6)&0xf0)==0x00,"loop-back: modem inputs disabled");in(6);
        out(4,0x12);need(in(6)==0x11,"loop-back: MSR from MCR, RTS on bit 4");
        need(d.rts_n==1 && d.dtr_n==1,"loop-back: RTS~ and DTR~ high");
        out(4,0x11);need(in(6)==0x23,"loop-back: MSR from MCR, DTR on bit 5");
        out(4,0x14);need(in(6)==0x42,"loop-back: MSR from MCR, MCR bit 2 on bit 6");
        out(4,0x18);need(in(6)==0x8c,"loop-back: MSR from MCR, MCR bit 3 on bit 7; MCR bit 2 falling sets MSR bit 2");
        out(4,0x10);need(in(6)==0x08,"loop-back: MCR bit 3 falling sets MSR bit 3");
        out(1,0x08);out(4,0x12);need(isr()==0x00 && d.ints,"loop-back: modem status interrupt from the MCR");
        out(4,0x00);out(1,0x00);in(6);
        d.cts_n=1;d.dsr_n=1;d.cd_n=1;d.ri_n=1;cases++;
    }
    void loopback(){
        quiet_inputs();reset();divisor(1);out(3,0x1b);out(4,0x10);idle=0;wait_ticks(40);
        for(unsigned ch:{0x00u,0xffu,0xa5u,0x5au}){
            out(0,ch);uint64_t w=0;
            while(!(lsr()&1)){need(d.sout==1,"loop-back: SOUT high");step();need(++w<100000,"loop-back: no character");}
            need(lsr()==0x21 || lsr()==0x61,"loop-back: LSR");need(in(0)==ch,"loop-back: SIN disabled, transmitter looped");wait_temt();
            chars_tx++;chars_rx++;
        }
        // Break acts on the serial output only: the looped data are untouched.
        out(3,0x5b);out(0,0x3c);wait_dr("loop-back break");need(lsr()==0x21 || lsr()==0x61,"loop-back: break does not reach the looped data");
        need(in(0)==0x3c && d.sout==1,"loop-back: data with break set");
        out(4,0x00);step();need(d.sout==0,"break: SOUT low once out of loop-back");
        idle=1;cases++;
    }
    void break_tx(){
        quiet_inputs();reset();divisor(1);out(3,0x03);wait_ticks(20);
        need(d.sout==1,"break: idle");out(3,0x43);need(d.sout==0,"break: SOUT low");
        Fmt f{8,NONE,0};uint64_t len=encode(f,0).size();
        log.clear();logging=true;out(0,0xff);uint64_t w=wr_tick;while(ticks<w+25+len+2)step();logging=false;
        for(const Log& l:log)if(l.tick>w)need(l.sout==0,"break: SOUT low for the whole character");
        need(at(w+17,"brk").thre==1 && !at(w+16,"brk").thre,"break: no effect on THRE");
        need(at(w+25+len,"brk").temt==1 && !at(w+25+len-1,"brk").temt,"break: no effect on TEMT");
        out(3,0x03);need(d.sout==1,"break: released");
        chars_tx++;cases++;
    }
    // SOUT wired to SIN.
    void external_loop(){
        quiet_inputs();
        struct Case{unsigned n;int xp;Fmt f;};
        for(Case k:{Case{1,1,{8,NONE,0}},Case{2,1,{7,EVEN,1}},Case{3,3,{8,ODD,0}},Case{12,1,{5,NONE,1}},Case{96,1,{8,NONE,0}},Case{12,2,{6,ONE,1}},Case{1,1,{8,ZERO,1}}}){
            reset();divisor(k.n);xp=k.xp;out(3,lcr_of(k.f));wire_loop=true;wait_ticks(40);
            std::vector<unsigned> sent,got;uint64_t w=0;
            while(got.size()<6){
                if(sent.size()<6 && (lsr()&0x20)){unsigned ch=rng()&0xff;sent.push_back(ch&mask(k.f));out(0,ch);}
                if(lsr()&1){unsigned l=in(5);need((l&0x1e)==0,"wired loop "+name(k.f)+": LSR "+hx(l));got.push_back(in(0));}
                step();need(++w<20000000,"wired loop watchdog");
            }
            need(got==sent,"wired loop "+name(k.f)+" divisor "+std::to_string(k.n));chars_tx+=6;chars_rx+=6;
        }
        cases++;
    }
    // A sender on its own clock at 1200 bit/s, exact, 2% fast and 2% slow,
    // against divisor 96 (p.2-12) with five clocks per XTAL1 cycle.
    void rx_async(){
        quiet_inputs();
        for(double skew:{1.0,1.02,0.98}){
            reset();divisor(96);xp=5;out(3,0x03);wait_ticks(20);
            std::vector<unsigned> bytes={0x4d,0x00,0xff,0x55,0xaa,0x81,0x7e,0x13},rx;
            double bit=96.0*16.0*5.0/skew,t=double(clocks+500);d.sin=1;
            for(unsigned b:bytes){
                timed.push_back({uint64_t(t),0});t+=bit;
                for(int i=0;i<8;i++){timed.push_back({uint64_t(t),int((b>>i)&1)});t+=bit;}
                timed.push_back({uint64_t(t),1});t+=bit*double(1+rng()%3);
            }
            uint64_t w=0;
            while(rx.size()<bytes.size()){
                if(lsr()&1){unsigned l=in(5);need((l&0x1e)==0,"own-clock sender: LSR "+hx(l));rx.push_back(in(0));}
                step();need(++w<20000000,"own-clock sender watchdog");
            }
            need(rx==bytes,"own-clock sender at rate x"+std::to_string(skew));chars_rx+=bytes.size();
        }
        cases++;
    }
    // ---- Printer port (p.2-11 to p.2-14) ----------------------------------------------------------
    void printer_data(){
        quiet_inputs();reset();
        for(unsigned v:{0x00u,0xffu,0x55u,0xaau,0x01u,0x80u,0x3cu}){
            d.pd_in=~v&0xff;pout(0,v);
            need(d.pd_oe==1 && d.pd_out==v,"port register drives PD7-PD0 "+hx(v));
            need(pin(0)==v,"output mode reads the latch "+hx(v));
        }
        // Direction table (p.2-13).
        for(unsigned con5=0;con5<2;con5++)for(unsigned biden=0;biden<2;biden++)for(unsigned sel:{0xaau,0x55u,0x00u,0xabu,0x2au}){
            pout(2,con5<<5);pout(1,sel);d.biden=biden;step();
            bool input=!con5 && (biden || sel==0xaa);
            std::string what="control bit 5 "+std::to_string(con5)+", BIDEN "+std::to_string(biden)+", I/O select "+hx(sel);
            need(d.pd_oe==!input,"direction table: "+what);
            pout(0,0xc3);d.pd_in=0x96;step();
            need(pin(0)==(input?0x96u:0xc3u),"port register read: "+what);
            need(d.pd_out==0xc3,"port register is written in either mode: "+what);
            need(pin(2)==0xe0,"command register bits 7-5 are 1, bit 5 is not read back: "+what);
        }
        d.biden=0;pout(1,0);pout(2,0);
        need(pin(3)==0xff,"printer address 3 reads FFh");pout(3,0x12);need(d.pd_out==0xc3 && pin(2)==0xe0,"printer address 3 is not written");
        need(pin(5)==pin(1) && pin(6)==0xe0,"A2 is not part of the printer port address");
        cases++;
    }
    void printer_status(){
        quiet_inputs();reset();
        need(pin(1)==0xdf,"status idle");
        d.busy=1;step();need(pin(1)==0x5f,"status bit 7 is 0 with BUSY high");d.busy=0;
        d.pe=1;step();need(pin(1)==0xff,"status bit 5 PE");d.pe=0;
        d.slct=0;step();need(pin(1)==0xcf,"status bit 4 SLCT");d.slct=1;
        d.error_n=0;step();need(pin(1)==0xd7,"status bit 3 ERROR~");d.error_n=1;step();
        // Control register (p.2-11, p.2-12) and command register (p.2-11).
        pout(2,0x01);need(d.strobe_n_out==0 && d.autofdxt_n_out==1 && d.init_n_out==0 && d.slctin_n_out==1,"control bit 0: STROBE~ low");
        need(pin(2)==0xe1,"command bit 0: STROBE~ low");
        pout(2,0x02);need(d.strobe_n_out==1 && d.autofdxt_n_out==0,"control bit 1: AUTOFDXT~ low");need(pin(2)==0xe2,"command bit 1");
        pout(2,0x04);need(d.autofdxt_n_out==1 && d.init_n_out==1,"control bit 2: INIT high");need(pin(2)==0xe4,"command bit 2: INIT high");
        pout(2,0x08);need(d.init_n_out==0 && d.slctin_n_out==0,"control bit 3: SLCTIN~ low");need(pin(2)==0xe8,"command bit 3");
        pout(2,0x10);need(d.slctin_n_out==1 && d.intp_oe==1,"control bit 4: INTP enabled");need(pin(2)==0xf0,"command bit 4: interrupt mask");
        pout(2,0xc0);need(pin(2)==0xe0 && d.intp_oe==0,"control bits 7-6 are not used");
        // The command register reads the pins: another open-drain driver shows.
        pout(2,0x04);pull_low=0x0f;step();
        need(d.strobe_n_out==1 && d.init_n_out==1,"pins released by the chip");
        need(pin(2)==0xeb,"command register reads the pin levels");pull_low=0;step();need(pin(2)==0xe4,"command register, pins released");
        pout(2,0x00);cases++;
    }
    void printer_interrupt(){
        quiet_inputs();reset();
        // ENIRQ~ high: latched at the falling edge of ACK~ until the status register is read (p.2-6, p.2-11).
        d.enirq_n=1;step();need(d.intp_n==1 && d.intp_oe==0,"INTP idle, three state with control bit 4 = 0");
        d.ack_n=0;step();step();need(d.intp_n==0,"INTP~ low at the falling edge of ACK~");
        d.ack_n=1;steps(5);need(d.intp_n==0,"INTP~ latched after ACK~ returns high");
        need(d.intp_oe==0,"INTP three state until control bit 4 is set");pout(2,0x10);need(d.intp_oe==1 && d.intp_n==0,"INTP driven with control bit 4");
        need(pin(0)==0 && pin(2)==0xf0 && d.intp_n==0,"only the status register resets the interrupt");
        need(pin(1)==0xdb,"status bit 2 is 0 with an interrupt pending");
        need(d.intp_n==1,"reading the status register resets INTP");need(pin(1)==0xdf,"status bit 2 back to 1");
        d.ack_n=0;step();step();need(pin(1)==0x9b,"status bit 6 is ACK~, bit 2 the interrupt");
        steps(5);need(d.intp_n==1 && pin(1)==0x9f,"no new interrupt while ACK~ stays low");
        d.ack_n=1;steps(3);need(d.intp_n==1 && pin(1)==0xdf,"no interrupt at the rising edge of ACK~");
        // ENIRQ~ low: ACK~ itself is the interrupt source (p.2-6).
        d.enirq_n=0;step();need(d.intp_n==1,"ENIRQ~ low: INTP~ is ACK~, high");
        d.ack_n=0;step();need(d.intp_n==0,"ENIRQ~ low: INTP~ follows ACK~ low");
        d.ack_n=1;step();need(d.intp_n==1,"ENIRQ~ low: INTP~ follows ACK~ high");
        need(pin(1)==0xdb && pin(1)==0xdf,"ENIRQ~ low: status bit 2 still records the falling edge");
        pout(2,0x00);need(d.intp_oe==0,"INTP three state again");
        // Reset drops a pending interrupt.
        d.enirq_n=1;d.ack_n=0;steps(2);d.ack_n=1;step();need(d.intp_n==0,"pending before reset");
        d.reset_n=0;steps(2);d.reset_n=1;step();need(d.intp_n==1 && pin(1)==0xdf,"reset: no printer interrupt pending");
        cases++;
    }
    // ---- Chip selects and strobes (p.2-6, p.2-16, p.2-19) ------------------------------------------
    void bus(){
        quiet_inputs();reset();divisor(1);out(3,0x03);out(7,0x11);pout(0,0x22);wait_ticks(20);Fmt f{8,NONE,0};
        receive(f,encode(f,0x6e),"bus");
        // Both chip selects low select nothing.
        d.csa_n=0;d.csp_n=0;d.a=0;d.ior_n=0;steps(3);need(!d.rdout,"both chip selects low: no read");d.ior_n=1;step();
        need(lsr()&1,"both chip selects low: no side effect");
        d.a=7;d.d_in=0x99;d.iow_n=0;steps(3);d.iow_n=1;step();d.csa_n=1;d.csp_n=1;step();
        need(in(7)==0x11 && d.pd_out==0x22,"both chip selects low: no write");
        // No chip select; both strobes.
        d.a=0;d.ior_n=0;steps(3);need(!d.rdout && (lsr()&1),"no chip select: no read");d.ior_n=1;step();
        d.a=7;d.d_in=0x99;d.iow_n=0;steps(3);d.iow_n=1;step();need(in(7)==0x11,"no chip select: no write");
        d.csa_n=0;d.a=0;d.ior_n=0;d.iow_n=0;d.d_in=0x99;steps(3);need(!d.rdout && (lsr()&1),"IOR~ and IOW~ together: no read");
        d.ior_n=1;d.iow_n=1;d.csa_n=1;step();step();need(lsr()==0x61,"IOR~ and IOW~ together: no write");
        // A long read strobe acts once and holds its data while a new character arrives.
        send(encode(f,0x4b));
        d.csa_n=0;d.a=0;d.ior_n=0;d.eval();unsigned v=d.d_out;
        for(int i=0;i<400;i++){step();need(d.d_out==v && d.rdout,"long read: data held");}
        d.ior_n=1;d.csa_n=1;step();
        need(v==0x6e,"long read: data");need(lsr()==0x61,"long read: acts once, the next character is kept");need(in(0)==0x4b,"long read: next character");
        // A write takes the data and address present when IOW~ rises.
        d.csa_n=0;d.a=3;d.d_in=0x00;d.iow_n=0;steps(3);d.a=7;d.d_in=0xc4;steps(2);d.iow_n=1;d.d_in=0x00;d.a=0;step();d.csa_n=1;step();
        need(in(7)==0xc4 && in(3)==0x03,"write: data and address at the rising edge of IOW~");
        d.csa_n=0;d.a=7;d.d_in=0x5d;d.iow_n=0;steps(2);need(d.rdout==0,"RDOUT low during a write");d.csa_n=1;d.iow_n=1;step();step();
        need(in(7)==0x5d,"write: chip select released with IOW~");
        // A one-clock strobe is enough.
        wr(false,7,0x3a,1);need(rd(false,7,1)==0x3a,"one-clock strobes");
        wr(true,0,0x81,1);need(rd(true,0,1)==0x81 && d.pd_out==0x81,"one-clock strobes, printer port");
        chars_rx+=2;cases++;
    }
    void run_all(){
        d.clk=0;quiet_inputs();d.reset_n=0;d.csa_n=1;d.csp_n=1;d.ior_n=1;d.iow_n=1;d.eval();
        reset_values();registers();baud();tx_timing();tx_formats();tx_full();rx_formats();rx_errors();
        interrupts();modem();loopback();break_tx();external_loop();rx_async();
        printer_data();printer_status();printer_interrupt();bus();
        std::cout<<"{\"passed\":true,\"cases\":"<<cases<<",\"cycles\":"<<clocks<<",\"ticks\":"<<ticks
                 <<",\"characters_sent\":"<<chars_tx<<",\"characters_received\":"<<chars_rx<<",\"checks\":"<<checks+needs<<"}\n";
    }
};
int main(){try{Bench b;b.run_all();return 0;}catch(const std::exception& e){std::cerr<<e.what()<<'\n';return 2;}}
