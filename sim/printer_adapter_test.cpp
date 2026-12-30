// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// palim_printer_adapter as software and a printer see it, against the IBM
// Printer Adapter manual (6361507, "PA", printed pages 1-10) and the IBM 5150
// Technical Reference (6025005, August 1981, p.2-65 to 2-69, D-34): the two
// latches and their read-back, the real-time status, the open-collector
// control pins, the reset states and IRQ 7. Addresses 0-3 are A1 A0 of the
// card's range (378h-37Bh for the first printer port).
#include "Vpalim_printer_adapter.h"
#include "verilated.h"
#include <cstdint>
#include <iostream>
#include <stdexcept>
#include <string>
#include <vector>
static uint64_t needs=0;
static void need(bool b,const std::string& s){needs++;if(!b)throw std::runtime_error(s);}
static std::string hex(unsigned v){static const char* h="0123456789ABCDEF";return std::string()+h[(v>>4)&15]+h[v&15]+"h";}
struct Bench{
    VerilatedContext c;Vpalim_printer_adapter d{&c};uint64_t clocks=0;unsigned cases=0,accesses=0;
    // The printer of print(): takes the data at the falling edge of -STROBE,
    // raises BUSY, then pulses -ACK and drops BUSY.
    bool sink=false,strobe_q=true;unsigned sink_timer=0;std::vector<unsigned> printed;unsigned irq_rises=0;bool irq_q=false;
    void printer(){
        if(!sink)return;
        if(strobe_q && !d.strobe_n && !d.busy){printed.push_back(d.data);d.busy=1;sink_timer=40;}
        strobe_q=d.strobe_n;
        if(sink_timer){sink_timer--;
            if(sink_timer==12)d.ack_n=0;
            if(sink_timer==2)d.ack_n=1;
            if(sink_timer==0)d.busy=0;}
    }
    void step(){
        d.clk=0;d.eval();c.timeInc(1);d.clk=1;d.eval();clocks++;c.timeInc(1);d.clk=0;printer();d.eval();
        if(d.irq && !irq_q)irq_rises++;
        irq_q=d.irq;
    }
    // A printer that is on line and idle: -ACK and -ERROR high, SLCT high, BUSY and PE low.
    void pins(bool ack_n,bool busy,bool pe,bool slct,bool error_n){d.ack_n=ack_n;d.busy=busy;d.pe=pe;d.slct=slct;d.error_n=error_n;d.eval();}
    void reset(){d.reset=1;d.valid=0;d.write=0;d.address=0;d.wdata=0;d.rsp_ready=0;step();step();d.reset=0;step();}
    unsigned io(bool w,unsigned a,unsigned v){
        d.write=w;d.address=a;d.wdata=v;d.valid=1;d.eval();unsigned n=0;
        while(!d.ready){step();need(++n<100,"bus watchdog");}
        step();d.valid=0;d.eval();need(d.rsp_valid,"response to an access");unsigned r=d.rdata;
        d.rsp_ready=1;step();d.rsp_ready=0;d.eval();accesses++;return r;
    }
    void out(unsigned a,unsigned v){io(true,a,v);}
    unsigned in(unsigned a){return io(false,a,0);}
    void reset_state(){
        // "These pins assume the states shown after a reset": IRQ enable 0,
        // pin 17 = 1, pin 16 = 0, pin 14 = 1, pin 1 = 1 (PA p.5; TR p.2-68).
        // The control latch holds 1Bh, the complement of that state, before the reset.
        out(2,0x1b);reset();
        need(d.strobe_n,"reset: pin 1 (-STROBE) high");
        need(d.autofd_n,"reset: pin 14 (-AUTO FD XT) high");
        need(!d.init_n,"reset: pin 16 (-INIT) low");
        need(d.slctin_n,"reset: pin 17 (-SLCT IN) high");
        need(!d.irq_enable && !d.irq,"reset: IRQ 7 not driven");
        need(in(2)==0xe0,"reset: control reads E0h");
        cases++;
    }
    void data_latch(){
        // Output to 378h: bits 7-0 on pins 9-2; input from 378h reads the pins (PA p.3-4).
        for(unsigned v=0;v<256;v++){out(0,v);need(d.data==v,"data pins after a write of "+hex(v));need(in(0)==v,"data read back "+hex(v));}
        // Only a write of address 0 clocks the data latch (WPA, PA p.10).
        out(0,0x5a);out(1,0xa5);need(d.data==0x5a && in(0)==0x5a,"write of address 1 does not load the data latch");
        out(2,0x04);need(d.data==0x5a && in(0)==0x5a,"write of address 2 does not load the data latch");
        // "this data will be ORed with the latch contents" (PA p.4).
        out(0,0x0f);d.data_ext=0x3c;d.eval();need(in(0)==0x3f,"external data ORed into the read of address 0");
        need(d.data==0x0f,"the latch keeps its value under external data");d.data_ext=0;d.eval();need(in(0)==0x0f,"external data removed");
        // The 74LS374 has no clear: RESET leaves the data latch alone (PA p.10).
        out(0,0xa5);reset();need(d.data==0xa5 && in(0)==0xa5,"RESET does not clear the data latch");
        cases++;
    }
    void control_latch(){
        // Output to 37Ah: bit 4 IRQ enable, bits 3-0 to pins 17, 16, 14, 1;
        // pins 17, 14 and 1 inverted, pin 16 true (PA p.3, p.5, p.10).
        for(unsigned v=0;v<256;v++){
            out(2,v);std::string s=" after a write of "+hex(v);
            need(d.strobe_n==!(v&1),"-STROBE pin"+s);
            need(d.autofd_n==!(v&2),"-AUTO FD XT pin"+s);
            need(d.init_n==!!(v&4),"-INIT pin"+s);
            need(d.slctin_n==!(v&8),"-SLCT IN pin"+s);
            need(d.irq_enable==!!(v&16),"IRQ enable bit"+s);
            // "data read by the system unit's microprocessor will match data
            // last written ... in the same bit positions" (PA p.5).
            need(in(2)==(0xe0|(v&0x1f)),"control read back"+s);
        }
        out(2,0x04);cases++;
    }
    void open_collector(){
        // "If external drivers are dotted to these pins, that data will be
        // ORed with data applied to the pins" (PA p.5): the read comes from
        // the pins, and a pin is low when either side pulls it low.
        for(unsigned v=0;v<16;v++)for(unsigned e=0;e<16;e++){
            out(2,v);d.ctrl_ext_low=e;d.eval();
            bool p1=!(v&1) && !(e&1),p14=!(v&2) && !(e&2),p16=(v&4) && !(e&4),p17=!(v&8) && !(e&8);
            need(d.strobe_n==p1 && d.autofd_n==p14 && d.init_n==p16 && d.slctin_n==p17,"open collector: pin levels");
            unsigned expect=0xe0|(!p17<<3)|(p16<<2)|(!p14<<1)|unsigned(!p1);
            need(in(2)==expect,"open collector: read of address 2 gives the pins, control "+hex(v)+" external "+hex(e));
            d.ctrl_ext_low=0;d.eval();need(in(2)==(0xe0|v),"open collector: released");
        }
        out(2,0x04);cases++;
    }
    void status(){
        // Input from 379h: bit 7 pin 11 (inverted), bit 6 pin 10, bit 5 pin 12,
        // bit 4 pin 13, bit 3 pin 15, real time (PA p.4, p.7, p.10; TR p.2-68).
        for(unsigned m=0;m<32;m++){
            bool ack_n=m&1,busy=m&2,pe=m&4,slct=m&8,error_n=m&16;pins(ack_n,busy,pe,slct,error_n);unsigned r=in(1);
            need(bool(r&0x80)==!busy,"status bit 7 is pin 11 (+BUSY) inverted");
            need(bool(r&0x40)==ack_n,"status bit 6 is pin 10 (-ACK)");
            need(bool(r&0x20)==pe,"status bit 5 is pin 12 (+PE)");
            need(bool(r&0x10)==slct,"status bit 4 is pin 13 (+SLCT)");
            need(bool(r&0x08)==error_n,"status bit 3 is pin 15 (-ERROR)");
            need((r&7)==7,"status bits 2-0 read 1");
        }
        // Not latched: each read shows the pins as they are.
        pins(1,0,0,1,1);unsigned a=in(1);pins(1,1,0,1,1);unsigned b=in(1);pins(1,0,0,1,1);unsigned e=in(1);
        need(a==0xdf && b==0x5f && e==0xdf,"status is real time: DFh, 5Fh, DFh");
        // There is no status latch: a write of address 1 selects nothing.
        out(0,0x33);out(2,0x04);out(1,0x00);need(in(1)==0xdf && in(0)==0x33 && in(2)==0xe4,"write of address 1 changes nothing");
        // The latches do not reach the status port.
        out(0,0xff);out(2,0x1f);need(in(1)==0xdf,"status independent of the latches");out(0,0x00);out(2,0x04);
        cases++;
    }
    void interrupt(){
        // Bit 4 enables the driver of IRQ 7; its input is pin 10 (PA p.10).
        pins(1,0,0,1,1);out(2,0x04);need(!d.irq_enable && !d.irq,"IRQ 7 not driven while disabled");
        pins(0,0,0,1,1);need(!d.irq,"-ACK low, disabled");pins(1,0,0,1,1);need(!d.irq,"-ACK high, disabled");
        out(2,0x14);need(d.irq_enable,"IRQ enabled");
        need(d.irq,"IRQ 7 follows pin 10: high while -ACK is high");
        pins(0,0,0,1,1);need(!d.irq,"IRQ 7 follows pin 10: low while -ACK is low");
        for(int i=0;i<20;i++){step();need(!d.irq,"IRQ 7 stays low while -ACK is held low");}
        // Nothing latches the request: reads do not change the line.
        in(1);in(2);in(0);need(!d.irq,"reads do not change IRQ 7");
        unsigned rises=irq_rises;pins(1,0,0,1,1);step();need(d.irq && irq_rises==rises+1,"IRQ 7 rises when -ACK returns high");
        in(1);in(2);need(d.irq,"IRQ 7 is a level, not cleared by a read");
        out(2,0x04);need(!d.irq_enable && !d.irq,"IRQ 7 released when bit 4 is cleared");
        out(2,0x1f);reset();need(!d.irq_enable && !d.irq && in(2)==0xe0,"RESET clears the IRQ enable");
        out(2,0x04);cases++;
    }
    void address3(){
        // The command decoder has no output for address 3 (PA p.10).
        out(0,0x3c);out(2,0x0a);
        need(in(3)==0xff,"read of address 3: no buffer, FFh");
        out(3,0x55);need(in(0)==0x3c && d.data==0x3c,"write of address 3 does not load the data latch");
        need(in(2)==0xea,"write of address 3 does not load the control latch");
        out(3,0x00);need(in(2)==0xea && in(0)==0x3c,"write of address 3 selects nothing");
        out(2,0x04);cases++;
    }
    void print(){
        // Data into the latch, then a pulse on -STROBE; the printer answers
        // with BUSY and a pulse on -ACK (PA p.1). Control 1Ch: IRQ enabled,
        // -SLCT IN low, -INIT high; 1Dh adds -STROBE low.
        const std::string text="PALIMBIT\r\n";
        pins(1,0,0,1,1);sink=true;strobe_q=true;printed.clear();out(2,0x1c);unsigned rises=irq_rises;
        need(d.irq && d.init_n && !d.slctin_n && d.strobe_n,"printer selected, IRQ 7 idle high");
        for(char ch:text){
            unsigned n=0;while(!(in(1)&0x80))need(++n<1000,"printer stays busy");
            out(0,(unsigned char)ch);out(2,0x1d);
            need(!d.strobe_n && d.data==(unsigned char)ch,"data stable on the pins while -STROBE is low");
            out(2,0x1c);need(d.strobe_n,"-STROBE high again");
            need(!(in(1)&0x80),"status bit 7 is 0 while the printer is busy");
        }
        unsigned n=0;while(!(in(1)&0x80))need(++n<1000,"printer stays busy at the end");
        need(printed.size()==text.size(),"the printer took one byte per -STROBE pulse");
        for(size_t i=0;i<text.size();i++)need(printed[i]==(unsigned char)text[i],"printed byte "+std::to_string(i));
        need(irq_rises==rises+text.size(),"one rising edge of IRQ 7 per -ACK pulse");
        sink=false;out(2,0x04);cases++;
    }
    void held_response(){
        // An accepted response is held until consumed; no second access meanwhile.
        pins(1,0,0,1,1);d.write=0;d.address=1;d.valid=1;d.eval();step();d.valid=0;d.eval();
        need(d.rsp_valid && !d.ready,"response pending");unsigned r=d.rdata;pins(1,1,1,0,0);
        for(int i=0;i<10;i++){step();need(d.rsp_valid && d.rdata==r && !d.ready,"held response");}
        need(r==0xdf,"held value taken at the access");
        // A request presented while the response is pending is not accepted.
        d.write=1;d.address=0;d.wdata=0x77;d.valid=1;d.eval();for(int i=0;i<5;i++)step();
        need(d.data!=0x77,"no access while a response is pending");
        d.valid=0;d.rsp_ready=1;step();d.rsp_ready=0;d.eval();
        need(!d.rsp_valid && d.ready,"consumed");pins(1,0,0,1,1);cases++;
    }
    void run_all(){
        d.data_ext=0;d.ctrl_ext_low=0;pins(1,0,0,1,1);reset();
        reset_state();data_latch();control_latch();open_collector();status();interrupt();address3();print();held_response();
        std::cout<<"{\"passed\":true,\"cases\":"<<cases<<",\"cycles\":"<<clocks<<",\"accesses\":"<<accesses
            <<",\"printed\":"<<printed.size()<<",\"irq_rises\":"<<irq_rises<<",\"checks\":"<<needs<<"}\n";
    }
};
int main(){try{Bench b;b.run_all();return 0;}catch(const std::exception&e){std::cerr<<e.what()<<'\n';return 2;}}
