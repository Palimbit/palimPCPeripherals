// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// palim_ds1287 against the Maxim DS12887 data sheet ("DS p."), which declares
// the DS12887 identical in form, fit and function to the DS1287 apart from 64
// extra RAM bytes, the DS1287 data sheet page 1, and the Motorola MC146818A
// data sheet ADI1026R3 ("MC p."): shipped state and oscillator control
// (DS p.9, p.11, p.13), the update transfer and UIP (DS p.9-11, figure 3),
// the periodic rates and their phase (DS p.4 table 1, MC p.13 table 5,
// figure 3), the time and calendar formats and carries (MC p.11-12 table 3,
// DS p.7 table 2), alarms (DS p.7, p.12), register C and IRQ (DS p.8, p.13),
// SET (DS p.11-12), daylight saving (DS p.12), read-only bits (DS p.6),
// RESET (DS p.5-6) and the 64-byte address latch (DS1287 page 1).
// Time is counted in cycles of the 32.768 kHz crystal ("ticks").
#include "Vpalim_ds1287.h"
#include "verilated.h"
#include <cstdint>
#include <cstdio>
#include <iostream>
#include <stdexcept>
#include <string>
static uint64_t needs=0;
static void need(bool b,const std::string& s){needs++;if(!b)throw std::runtime_error(s);}
static std::string hx(unsigned v){char b[16];std::snprintf(b,sizeof b,"%02x",v);return b;}
struct Bench{
    VerilatedContext c;Vpalim_ds1287 d{&c};
    uint64_t clocks=0,ticks=0;
    // One clock. Bus cycles take clocks without a crystal tick; a crystal
    // tick takes one clock with no bus cycle.
    void clk(){
        d.clk=0;d.eval();d.clk=1;d.eval();clocks++;
        d.tick32768=0;d.as_strobe=0;d.rd_strobe=0;d.wr_strobe=0;d.eval();
    }
    Bench(){d.reset=0;d.tick32768=0;d.as_strobe=0;d.rd_strobe=0;d.wr_strobe=0;d.ad_in=0;d.image_address=0;d.eval();}
    // One crystal tick, with no bus cycle in between.
    void tick(){d.tick32768=1;ticks++;clk();clk();}
    void run(uint64_t n){for(uint64_t i=0;i<n;i++)tick();}
    void addr(unsigned a){d.ad_in=a;d.as_strobe=1;clk();}
    void wr(unsigned a,unsigned v){addr(a);d.ad_in=v;d.wr_strobe=1;clk();}
    unsigned rd(unsigned a){addr(a);d.rd_strobe=1;d.eval();unsigned v=d.ad_out;clk();return v;}
    unsigned peek(unsigned a){d.image_address=a;d.eval();return d.image_data;}
    // Ticks until register A shows UIP, at most n.
    uint64_t until_uip(uint64_t n){for(uint64_t i=1;i<=n;i++){tick();if(peek(10)&0x80)return i;}return 0;}
    uint64_t until_change(unsigned a,uint64_t n){unsigned v=peek(a);for(uint64_t i=1;i<=n;i++){tick();if(peek(a)!=v)return i;}return 0;}
    void set_time(unsigned b,const unsigned t[10]){
        wr(11,0x80|b);for(unsigned i=0;i<10;i++)wr(i,t[i]);wr(11,b);
    }
};
// Start the clock: oscillator on and the chain released.
static void start(Bench& b){b.wr(10,0x26);}
// Clear C, run to the next update transfer; returns the ticks it took.
static uint64_t next_update(Bench& b){
    b.rd(12);uint64_t n=0;for(;;){b.tick();n++;if(b.peek(12)&0x10)break;if(n>40000)throw std::runtime_error("no update");}
    return n;
}
static void calendar(bool bin,bool h24){
    Bench b;start(b);b.run(20000);next_update(b);
    unsigned B=(bin?4:0)|(h24?2:0);
    auto e=[&](unsigned v){return bin?v:((v/10)<<4)|(v%10);};
    auto hour=[&](unsigned h){if(h24)return e(h);unsigned pm=h>=12,h12=h%12?h%12:12;return e(h12)|(pm?0x80:0);};
    struct Case{unsigned s,mi,h,w,d,mo,y;unsigned s2,mi2,h2,w2,d2,mo2,y2;const char* why;};
    const Case cases[]={
        {59,59,23,7,31,12,99, 0,0,0,1,1,1,0,"year 99 wraps to 00, Saturday to Sunday (MC p.12 table 3)"},
        {59,59,23,3,28,2,96, 0,0,0,4,29,2,96,"leap year 96: 29 February"},
        {59,59,23,3,29,2,96, 0,0,0,4,1,3,96,"leap year 96: 1 March after 29 February"},
        {59,59,23,3,28,2,97, 0,0,0,4,1,3,97,"97: 1 March after 28 February"},
        {59,59,23,3,28,2,0, 0,0,0,4,29,2,0,"year 00 is a leap year in the two-digit calendar"},
        {59,59,23,3,30,4,90, 0,0,0,4,1,5,90,"April has 30 days"},
        {59,59,23,3,30,9,90, 0,0,0,4,1,10,90,"September has 30 days"},
        {59,59,23,3,30,11,90, 0,0,0,4,1,12,90,"November has 30 days"},
        {59,59,23,3,30,1,90, 0,0,0,4,31,1,90,"January has 31 days"},
        {59,59,23,3,31,10,90, 0,0,0,4,1,11,90,"October has 31 days"},
        {59,59,11,2,5,5,91, 0,0,12,2,5,5,91,"11:59:59 to 12:00:00"},
        {59,59,12,2,5,5,91, 0,0,13,2,5,5,91,"12:59:59 to 13:00:00"},
        {59,59,0,2,5,5,91, 0,0,1,2,5,5,91,"00:59:59 to 01:00:00"},
        {9,19,9,2,5,5,91, 10,19,9,2,5,5,91,"seconds 09 to 10"},
        {59,9,9,2,5,5,91, 0,10,9,2,5,5,91,"minutes 09 to 10"},
        {59,59,9,2,9,5,91, 0,0,10,2,9,5,91,"hours 09 to 10"},
        {59,59,23,2,9,9,91, 0,0,0,3,10,9,91,"day 09 to 10"},
        {59,59,23,2,30,9,91, 0,0,0,3,1,10,91,"month 09 to 10"},
        {59,59,23,2,31,12,89, 0,0,0,3,1,1,90,"year 89 to 90"},
    };
    for(const Case& k:cases){
        unsigned t[10]={e(k.s),0,e(k.mi),0,hour(k.h),0,e(k.w),e(k.d),e(k.mo),e(k.y)};
        b.set_time(B,t);next_update(b);
        unsigned want[10]={e(k.s2),0,e(k.mi2),0,hour(k.h2),0,e(k.w2),e(k.d2),e(k.mo2),e(k.y2)};
        for(unsigned i:{0u,2u,4u,6u,7u,8u,9u})
            need(b.rd(i)==want[i],std::string(bin?"binary ":"BCD ")+(h24?"24h ":"12h ")+k.why+": byte "+std::to_string(i)+" = "+hx(b.peek(i))+", expected "+hx(want[i]));
    }
}
int main(int argc,char** argv){
    try{
        {   // Shipped state: oscillator off, VRT set, flags clear (DS p.9, p.13).
            Bench b;
            need((b.rd(10)&0x70)!=0x20,"shipped with the oscillator off");
            need(b.rd(13)==0x80,"VRT reads 1: internal cell good, bits 6-0 zero");
            need(b.rd(12)==0x00,"register C clear");
            unsigned s=b.rd(0);b.run(70000);
            need(b.rd(0)==s && (b.rd(12)&0x10)==0,"oscillator off: no update");
            // Every other DV pattern keeps the oscillator off (DS p.9).
            for(unsigned dv:{0u,1u,3u,4u,5u}){b.wr(10,(dv<<4)|6);b.run(70000);need(b.rd(0)==s && b.rd(12)==0,"DV "+std::to_string(dv)+" keeps the oscillator off");}
        }
        {   // 010 starts the chain; the next update 500 ms later (DS p.11).
            Bench b;b.wr(10,0x26);
            uint64_t u=b.until_uip(40000);
            need(u==16376,"UIP rises 244 us before the transfer, 500 ms after 010: "+std::to_string(u));
            uint64_t n=b.until_change(0,100);
            need(n==8,"transfer 8 ticks (244 us, tBUC) after UIP: "+std::to_string(n));
            need((b.peek(10)&0x80)==0,"UIP falls at the transfer (DS p.10 figure 3)");
            need((b.peek(12)&0x10)!=0,"UF set after the update (DS p.13)");
            need(b.rd(0)==1,"seconds advanced by one");
            // Then once per second: UIP 32760 ticks later, transfer 8 after.
            u=b.until_uip(40000);need(u==32760,"next UIP one second later: "+std::to_string(u));
            n=b.until_change(0,100);need(n==8,"next transfer 8 ticks after UIP");
            // Writing 010 again while running does not restart the chain.
            b.run(1000);b.wr(10,0x26);u=b.until_uip(40000);need(u==31760,"010 rewritten while running keeps the phase: "+std::to_string(u));
            n=b.until_change(0,100);need(n==8,"transfer");
            // 11x holds the chain in reset; 010 then restarts it (DS p.11).
            b.run(1000);b.wr(10,0x76);b.run(70000);
            need(b.rd(0)==3 && (b.peek(10)&0x80)==0,"11x: no update while the chain is held");
            b.wr(10,0x26);u=b.until_uip(40000);need(u==16376,"release from 11x: update 500 ms later: "+std::to_string(u));
            // Oscillator off freezes the chain; 010 restarts it.
            b.run(100);b.wr(10,0x06);b.run(70000);unsigned s=b.rd(0);b.run(70000);need(b.rd(0)==s,"oscillator off stops the clock");
            b.wr(10,0x26);u=b.until_uip(40000);need(u==16376,"010 after oscillator off: update 500 ms later");
        }
        {   // Read-only bits (DS p.6, p.11, p.13).
            Bench b;b.wr(10,0xa6);need(b.rd(10)==0x26,"bit 7 of A is read only");
            b.wr(0,0xd9);need(b.rd(0)==0x59,"bit 7 of the seconds is read only");
            b.wr(12,0xff);need(b.rd(12)==0,"C is read only");
            b.wr(13,0x00);need(b.rd(13)==0x80,"D is read only");
            for(unsigned a=14;a<64;a++)b.wr(a,a^0xa5);
            for(unsigned a=14;a<64;a++)need(b.rd(a)==(a^0xa5),"user RAM byte "+std::to_string(a));
            for(unsigned a:{1u,3u,5u})b.wr(a,0x3c+a),need(b.rd(a)==0x3c+a,"alarm byte "+std::to_string(a));
            // The 64-byte part latches AD0-AD5 (DS1287 page 1: 64 locations).
            b.wr(0x4e,0x11);need(b.rd(0x0e)==0x11,"index 4Eh reaches byte 0Eh");
            b.wr(0x8f,0x22);need(b.rd(0x0f)==0x22 && b.rd(0xcf)==0x22,"AD6 and AD7 are not decoded");
            need(b.d.address==0x0f,"latched address");
        }
        calendar(false,true);calendar(true,true);calendar(false,false);calendar(true,false);
        {   // 12-hour mode (MC p.11-12, DS p.7): PM in bit 7.
            Bench b;start(b);b.run(20000);next_update(b);
            struct H{unsigned bin,h,h2,day;const char* why;};
            const H hs[]={{0,0x11,0x92,0,"11:59:59 AM to 12:00:00 PM"},{0,0x92,0x81,0,"12:59:59 PM to 1:00:00 PM"},
                {0,0x91,0x12,1,"11:59:59 PM to 12:00:00 AM, next day"},{0,0x12,0x01,0,"12:59:59 AM to 1:00:00 AM"},
                {0,0x09,0x10,0,"9 AM to 10 AM"},{0,0x89,0x90,0,"9 PM to 10 PM"},
                {1,0x0b,0x8c,0,"binary 11 AM to 12 PM"},{1,0x8b,0x0c,1,"binary 11 PM to 12 AM"},{1,0x8c,0x81,0,"binary 12 PM to 1 PM"}};
            for(const H& h:hs){
                unsigned B=h.bin?4:0;unsigned t[10]={h.bin?59u:0x59u,0,h.bin?59u:0x59u,0,h.h,0,3,h.bin?10u:0x10u,5,h.bin?90u:0x90u};
                b.set_time(B,t);next_update(b);
                need(b.rd(4)==h.h2,std::string(h.why)+": "+hx(b.peek(4)));
                need(b.rd(7)==(h.day?(h.bin?11u:0x11u):(h.bin?10u:0x10u)) && b.rd(6)==(h.day?4u:3u),std::string(h.why)+": date");
            }
        }
        {   // Alarm (DS p.7, p.12; MC p.11): match on the new time; C0-FF don't care.
            Bench b;start(b);b.run(20000);next_update(b);
            unsigned t[10]={0x29,0x30,0x15,0x15,0x10,0x10,2,1,1,0x90};
            b.set_time(2,t);next_update(b);need((b.peek(12)&0x20)!=0,"alarm 10:15:30 matches the update to 10:15:30");
            need((b.rd(12)&0xbf)==0x30,"C: AF and UF, IRQF clear with AIE and UIE off");
            next_update(b);need((b.peek(12)&0x20)==0,"no alarm at 10:15:31");
            b.wr(1,0xc0);b.wr(3,0xff);b.wr(5,0xd5);
            for(int i=0;i<3;i++){next_update(b);}
            b.wr(11,0x22);next_update(b);need((b.peek(12)&0xa0)==0xa0 && b.d.irq,"every second with three don't care codes; AIE drives IRQ");
            b.rd(12);need(!b.d.irq,"reading C releases IRQ");
            b.wr(1,0x40);b.wr(3,0x16);b.wr(5,0x10);next_update(b);need((b.peek(12)&0x20)==0,"40h is not a don't care code");
            b.wr(1,0xc0);next_update(b);need((b.peek(12)&0x20)==0,"minutes must match");
            b.wr(3,0xc0);b.wr(5,0x11);next_update(b);need((b.peek(12)&0x20)==0,"hours must match");
        }
        {   // Periodic interrupt rates and phase (DS p.4 table 1, MC p.13 table 5, figure 3).
            const unsigned period[16]={0,128,256,4,8,16,32,64,128,256,512,1024,2048,4096,8192,16384};
            for(unsigned rs=1;rs<16;rs++){
                Bench b;b.wr(10,0x20|rs);
                uint64_t u=b.until_uip(40000);need(u==16376,"UIP");
                // Distance from the rise of UIP back to the last PF and on to the next one.
                Bench c;c.wr(10,0x20|rs);uint64_t last=0,first_after=0;
                for(uint64_t i=1;i<=16376+period[rs]+8;i++){c.tick();if(c.peek(12)&0x40){c.rd(12);if(i<=16376)last=i;else if(!first_after)first_after=i;}}
                need(16376-last==period[rs]/2 || (period[rs]==4 && 16376-last==2),"RS "+std::to_string(rs)+": PF tPI/2 before UIP: "+std::to_string(16376-last));
                need(first_after-16376==period[rs]/2,"RS "+std::to_string(rs)+": PF tPI/2 after UIP: "+std::to_string(first_after-16376));
                uint64_t n=0;c.rd(12);for(uint64_t i=1;i<=3*period[rs]+1;i++){c.tick();if(c.peek(12)&0x40){c.rd(12);n++;}}
                need(n==3,"RS "+std::to_string(rs)+": one PF per "+std::to_string(period[rs])+" ticks");
            }
            Bench b;b.wr(10,0x20);b.run(40000);need((b.rd(12)&0x40)==0,"RS 0000: no periodic flag");
            b.wr(10,0x2f);b.run(16384);need((b.peek(12)&0xc0)==0x40 && !b.d.irq,"PF sets without PIE");
            b.wr(11,0x42);need((b.peek(12)&0xc0)==0xc0 && b.d.irq,"enabling PIE with PF pending asserts IRQ at once (DS p.8)");
            b.wr(10,0x7f);b.rd(12);b.run(40000);need((b.rd(12)&0x40)==0,"no periodic flag while the chain is held");
        }
        {   // Register C double latching (DS p.8): an event in the read clock stays pending.
            Bench b;b.wr(10,0x23);b.addr(12);int kept=0;
            for(int i=0;i<200;i++){b.d.rd_strobe=1;b.d.tick32768=1;b.d.eval();unsigned v=b.d.ad_out;
                b.clk();b.ticks++;
                if(!(v&0x40) && (b.peek(12)&0x40))kept++;}
            need(kept>0,"a PF set during the read of C is kept");
            // The image port has no side effect.
            b.run(10);need((b.peek(12)&0x40) && (b.peek(12)&0x40),"image read keeps the flags");
        }
        {   // SET (DS p.11-12): inhibits the transfer, clears UIP; UIE cleared when SET goes high.
            Bench b;start(b);b.run(20000);next_update(b);
            b.wr(11,0x12);unsigned u=b.until_uip(40000);need(u>0,"UIP");b.wr(11,0x92);
            need((b.peek(10)&0x80)==0,"SET clears UIP");need(b.rd(11)==0x82,"SET going high clears UIE");
            b.wr(11,0x92);need(b.rd(11)==0x92,"UIE written with SET already high is kept");
            unsigned s=b.rd(0);b.rd(12);b.run(70000);need(b.rd(0)==s && (b.rd(12)&0x10)==0,"no update while SET");
            b.wr(10,0x2f);b.run(16384);need((b.rd(12)&0x40)!=0,"periodic flag continues while SET");
            b.wr(11,0x02);next_update(b);need(b.rd(0)==((s&0xf)==9?s+7:s+1),"updates resume after SET");
        }
        {   // UIP 0 means no transfer for 244 us, 8 ticks (DS p.11), also when SET ends close to one.
            for(unsigned k=0;k<12;k++){
                Bench b;start(b);b.run(20000);next_update(b);b.wr(11,0x02);unsigned u=b.until_uip(40000);need(u==32760,"UIP before SET");
                b.wr(11,0x82);b.run(k);need((b.peek(10)&0x80)==0,"UIP stays 0 while SET");
                unsigned s=b.rd(0);b.wr(11,0x02);bool uip=b.peek(10)&0x80;
                need(uip==(k<8),"SET cleared "+std::to_string(k)+" ticks after the rise of UIP: UIP "+(uip?"1":"0"));
                if(k<8){need(b.until_change(0,100)==8-k,"the update keeps its time");need((b.peek(10)&0x80)==0,"UIP falls at the transfer");}
                else{need(b.rd(0)==s,"the inhibited transfer is not made up");need(b.until_uip(40000)==32768-k,"next UIP");}
            }
        }
        {   // SET cleared in the clock of the tick of the inhibited transfer: no transfer, no UIP left over.
            Bench b;start(b);b.run(20000);next_update(b);b.wr(11,0x02);b.until_uip(40000);b.wr(11,0x82);b.run(7);
            b.addr(11);b.d.ad_in=0x02;b.d.wr_strobe=1;b.d.tick32768=1;b.clk();b.clk();
            need((b.peek(10)&0x80)==0 && b.rd(11)==0x02,"SET cleared at the tick of the transfer: UIP 0");
        }
        {   // RESET (DS p.5-6, MC p.10).
            Bench b;start(b);b.run(20000);next_update(b);
            unsigned t[10]={0x10,0xc0,0x20,0xc0,0x08,0xc0,2,3,4,0x90};b.set_time(0x7f&~0x80,t);
            b.wr(11,0x7f);b.wr(20,0x5a);b.run(33000);need(b.peek(12)&0x70,"flags set");
            b.d.reset=1;b.clk();b.clk();
            b.d.ad_in=13;b.d.as_strobe=1;b.clk();b.d.ad_in=0x99;b.d.wr_strobe=1;b.clk();
            b.d.reset=0;b.clk();
            need(b.d.address==20,"strobes are ignored during RESET");
            need(b.rd(11)==0x07,"RESET clears PIE, AIE, UIE and SQWE; keeps DM, 24/12, DSE");
            need(b.rd(12)==0 && !b.d.irq,"RESET clears the flags and IRQ");
            need(b.rd(20)==0x5a && (b.rd(10)&0x7f)==0x26,"RESET keeps RAM and register A");
            uint64_t u=b.until_uip(40000);need(u>0 && u<32768,"the clock keeps running across RESET");
            b.wr(11,0x80);b.d.reset=1;b.clk();b.d.reset=0;b.clk();need(b.rd(11)==0x80,"RESET keeps SET");
        }
        {   // Daylight saving (DS p.12): first Sunday in April, last Sunday in October.
            Bench b;start(b);b.run(20000);next_update(b);
            unsigned apr[10]={0x59,0,0x59,0,0x01,0,1,0x05,0x04,0x92};b.set_time(0x03,apr);next_update(b);
            need(b.rd(4)==0x03 && b.rd(2)==0,"first Sunday in April: 1:59:59 to 3:00:00");
            apr[7]=0x08;b.set_time(0x03,apr);next_update(b);need(b.rd(4)==0x02,"8 April is not the first Sunday");
            apr[7]=0x05;apr[6]=2;b.set_time(0x03,apr);next_update(b);need(b.rd(4)==0x02,"not a Sunday");
            apr[6]=1;b.set_time(0x02,apr);next_update(b);need(b.rd(4)==0x02,"DSE clear: no change");
            b.set_time(0x01,apr);next_update(b);need(b.rd(4)==0x03,"12-hour mode: 1:59:59 AM to 3:00:00 AM");
            unsigned oct[10]={0x59,0,0x59,0,0x01,0,1,0x25,0x10,0x92};b.set_time(0x03,oct);next_update(b);
            need(b.rd(4)==0x01 && b.rd(2)==0,"last Sunday in October: 1:59:59 to 1:00:00");
            b.wr(11,0x83);b.wr(0,0x59);b.wr(2,0x59);b.wr(11,0x03);next_update(b);
            need(b.rd(4)==0x02,"the second 1:59:59 goes on to 2:00:00");
            oct[7]=0x24;b.set_time(0x03,oct);next_update(b);need(b.rd(4)==0x02,"24 October is not the last Sunday");
            unsigned pm[10]={0x59,0,0x59,0,0x81,0,1,0x26,0x10,0x92};b.set_time(0x01,pm);next_update(b);need(b.rd(4)==0x82,"1:59:59 PM is not changed");
        }
        {   // Square wave (DS p.4, p.9): SQWE gates the selected tap.
            Bench b;b.wr(10,0x2f);b.run(20000);need(!b.d.sqw,"SQWE clear: SQW low");
            b.wr(11,0x0a);int edges=0;bool last=b.d.sqw;for(int i=0;i<32768;i++){b.tick();if(b.d.sqw!=last){edges++;last=b.d.sqw;}}
            need(edges==4,"2 Hz square wave: four edges per second");
        }
        std::printf("{\"passed\":true,\"checks\":%llu}\n",(unsigned long long)needs);
        return 0;
    }catch(const std::exception& e){
        std::cerr<<"FAIL: "<<e.what()<<"\n";
        std::printf("{\"passed\":false,\"checks\":%llu}\n",(unsigned long long)needs);
        return 1;
    }
}
