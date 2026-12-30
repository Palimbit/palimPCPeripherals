// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
#include "Vpalim_dma8237.h"
#include "verilated.h"
#include <vector>
#include <array>
#include <iostream>
#include <stdexcept>
static void need(bool b,const char* s){if(!b)throw std::runtime_error(s);}
struct Bench{
    VerilatedContext c;Vpalim_dma8237 d{&c};unsigned clocks=0,cases=0,checks=0;
    void step(){d.clk=0;d.tick4=clocks%12==11;d.eval();c.timeInc(1);d.clk=1;d.eval();clocks++;c.timeInc(1);d.clk=0;d.eval();checks++;}
    void reset(){d.reset=1;d.__SYM__abort=0;d.io_valid=0;d.io_rsp_ready=0;d.io_write=0;d.io_address=0;d.io_wdata=0;
        d.dreq=0;d.eop_n=1;d.grant=0;d.transfer_ready=0;d.transfer_rsp_valid=0;d.transfer_error=0;step();d.reset=0;step();}
    unsigned io(unsigned a,bool w,unsigned v=0,unsigned hold=0,bool error=false){
        d.io_address=a;d.io_write=w;d.io_wdata=v;d.io_valid=1;d.eval();unsigned until=clocks+5000;
        while(!d.io_ready && clocks<until)step();need(d.io_ready,"slave request watchdog");step();d.io_valid=0;d.eval();
        need(d.io_rsp_valid,"missing slave reply");unsigned r=d.io_rdata;need(bool(d.io_error)==error,"slave error ownership");
        for(unsigned i=0;i<hold;i++){need(d.io_rsp_valid && d.io_rdata==r,"slave reply changed while held");step();}
        d.io_rsp_ready=1;step();d.io_rsp_ready=0;d.eval();return r;
    }
    void out(unsigned a,unsigned v){io(a,true,v);}
    void word(unsigned a,unsigned v){out(12,0);out(a,v&255);out(a,v>>8);}
    unsigned readword(unsigned a){out(12,0);unsigned l=io(a,false);return l|(io(a,false)<<8);}
    void program(unsigned ch,unsigned a,unsigned n,unsigned mode,unsigned page){
        out(8,4);word(ch*2,a);word(ch*2+1,n);out(11,mode|ch);out(ch==2?0x81:ch==3?0x82:0x83,page);out(8,0);
    }
    struct Event{unsigned channel,address,kind,clock;};
    std::vector<Event> execute(unsigned n,unsigned wait,unsigned drop_after=0,bool eop=false,bool abort=false,bool error=false){
        std::vector<Event> events;bool pending=false;unsigned remain=0,grant_wait=0;bool answered=false;
        unsigned until=clocks+unsigned(n*200+20000);
        while(clocks<until){
            if(d.hrq){if(grant_wait++>=3)d.grant=1;}else{d.grant=0;grant_wait=0;}
            d.transfer_ready=!pending && clocks%5!=0;
            d.transfer_rsp_valid=pending && remain==0;d.transfer_error=error;d.eval();
            bool accept=d.transfer_valid && d.transfer_ready,reply=d.transfer_rsp_valid && d.transfer_rsp_ready;
            Event event{unsigned(d.transfer_channel),unsigned(d.transfer_address),unsigned(d.transfer_type),clocks};
            unsigned old_count=(d.count_probe>>(16*event.channel))&65535;
            bool count_check=reply && old_count!=0 && d.eop_n && !d.__SYM__abort && !error;
            if(accept){need(d.grant,"master before grant");
                unsigned ack=1U<<event.channel;
                need(d.dack_n==((d.command_probe&128)?ack:(15^ack)),"DACK polarity/channel");}
            step();
            if(count_check)need(((d.count_probe>>(16*event.channel))&65535)==old_count-1,"count advances once per acknowledged byte");
            if(reply){pending=false;answered=true;}
            if(remain)remain--;
            if(accept){need(!pending,"overlapping master requests");events.push_back(event);pending=true;remain=wait;
                if(drop_after && events.size()==drop_after)d.dreq=0;
                if(eop && events.size()==1)d.eop_n=0;
                if(abort && events.size()==1)d.__SYM__abort=1;
            }
            if(events.size()>=n && !pending && !d.busy)break;
            if(answered && !pending && !d.busy && !d.hrq && drop_after && events.size()>=drop_after)break;
        }
        need(clocks<until,"master completion watchdog");d.transfer_ready=0;d.transfer_rsp_valid=0;d.grant=0;d.eval();return events;
    }
    void run(){
        reset();need(d.mask_probe==15 && d.command_probe==0,"reset command/mask");cases++;
        for(unsigned ch=0;ch<4;ch++)for(unsigned bit=0;bit<16;bit++){
            unsigned v=1U<<bit;word(ch*2,v);word(ch*2+1,v^65535);
            need(readword(ch*2)==v && readword(ch*2+1)==(v^65535),"register sliding bit/byte pointer");cases++;
        }
        reset();word(0,0x1234);word(1,0xabcd);out(12,0);need(io(0,false)==0x34 && io(1,false)==0xab,"global read flip-flop");cases++;
        out(12,0);out(0,0x56);need(io(1,false)==0xab,"shared write/read flip-flop");cases++;
        io(9,false,0,0,true);io(0x81,false,0,0,true);cases+=2;
        for(unsigned ch=0;ch<4;ch++)for(unsigned type=0;type<3;type++)for(unsigned wait:{0U,7U,47U}){
            reset();program(ch,0xfffe,3,0x80|(type<<2),0xa);out(10,ch);d.dreq=1<<ch;
            auto e=execute(4,wait,1);need(e.size()==4,"block mode ended on DREQ drop");
            for(unsigned i=0;i<4;i++)need(e[i].channel==ch && e[i].address==(0xa0000|((0xfffe + i)&65535)) && e[i].kind==type,"master address/page/channel/type");
            need(readword(ch*2)==2 && readword(ch*2+1)==65535,"terminal address/count");
            need(io(8,false,0,41)==(1U<<ch),"terminal-count status");need(io(8,false)==0,"status clear on accepted read");
            need((d.mask_probe&(1<<ch))!=0,"mask after terminal count");cases++;
        }
        for(unsigned service:{0U,0x40U}){
            reset();program(2,0x100,2,service|8,3);out(10,2);d.dreq=4;
            auto e=execute(1,7,1);need(e.size()==1,"demand/single stop");need(readword(4)==0x101 && readword(5)==1,"count only at acknowledged byte");cases++;
        }
        reset();program(1,0,2,0xb8,7);out(10,1);d.dreq=2;auto a=execute(3,47,1);
        need(a.size()==3 && a[1].address==0x7ffff && a[2].address==0x7fffe,"decrement page wrap");
        need(readword(2)==0 && readword(3)==2 && !(d.mask_probe&2),"auto-init base restoration");cases++;
        reset();program(3,0x1234,9,0x88,5);out(10,3);d.dreq=8;auto e=execute(1,47,1,true);
        need(e.size()==1 && io(8,false)==8,"external EOP terminal status");cases++;
        reset();program(2,0x4321,1,0x88,1);out(9,6);auto soft=execute(2,7);
        need(soft.size()==2 && d.mask_probe==15,"software block request bypasses mask");cases++;
        reset();program(0,0x80,0xffff,0x80,0);out(10,0);d.dreq=1;auto full=execute(65536,0,1);
        need(full.size()==65536 && readword(1)==65535,"65536-byte count semantics");cases++;
        for(bool failure:{false,true}){
            reset();program(2,0x1234,4,0x88,1);out(10,2);d.dreq=4;auto x=execute(1,47,1,false,!failure,failure);
            d.__SYM__abort=0;d.eval();
            need(x.size()==1 && readword(4)==0x1234 && readword(5)==4,"abort/error committed counter");
            need(bool(d.fault)==failure,"master error propagation");cases++;
        }
        reset();program(0,0,0,0x80,0);program(3,0,0,0x80,0);out(15,0);d.dreq=9;auto p=execute(2,0);
        need(p.size()==2 && p[0].channel==0 && p[1].channel==3,"fixed priority");cases++;
        reset();for(unsigned ch=0;ch<4;ch++)program(ch,ch,0,0x90,0);
        out(8,0x10);out(15,0);d.dreq=15;auto rotate=execute(8,0,8);
        need(rotate.size()==8,"rotating priority length");for(unsigned i=0;i<8;i++)need(rotate[i].channel==i%4,"rotating priority order");cases++;
        // Returning to fixed priority must ignore the previous rotation pointer.
        out(8,0);d.dreq=15;auto fixed=execute(1,0,1);need(fixed[0].channel==0,"fixed priority after rotation");cases++;
        // Cascade mode; its transfer type bits are "XX" (8237A data sheet p.8).
        for(unsigned type=0;type<4;type++){
        reset();program(1,0,5,0xc0|type<<2,0);out(10,1);d.dreq=2;
        for(unsigned i=0;i<100;i++){if(d.hrq)d.grant=1;step();}
        need(d.hrq && d.dack_n==13 && !d.transfer_valid && !d.fault,"cascade grant without own byte");
        d.dreq=0;for(unsigned i=0;i<100;i++){if(!d.hrq)d.grant=0;step();}need(!d.busy,"cascade release");cases++;}
        reset();program(1,0,0,0x80,0);out(8,0xc0);out(10,1);d.dreq=13;
        auto polarity=execute(1,0);need(polarity.size()==1 && polarity[0].channel==1,"DREQ polarity");cases++;
        reset();program(2,0,0,0x80,0);d.dreq=4;for(unsigned i=0;i<200;i++)step();need(!d.hrq,"masked DREQ");
        out(14,0);out(8,4);for(unsigned i=0;i<200;i++)step();need(!d.hrq,"disabled controller");cases+=2;
        reset();program(1,0,0,0x8c,0);out(10,1);d.dreq=2;for(unsigned i=0;i<100;i++)step();need(d.fault && !d.transfer_valid,"illegal transfer type rejected");cases++;
        reset();program(1,0,0,0x88,0);out(8,1);out(10,1);d.dreq=2;for(unsigned i=0;i<100;i++)step();need(d.fault && !d.transfer_valid,"PC1512 memory-to-memory prohibited");cases++;
        std::cout<<"{\"passed\":true,\"cases\":"<<cases<<",\"service_cycles\":"<<clocks<<",\"property_checks\":"<<checks<<",\"full_count_bytes\":65536}\n";
    }
};
int main(){try{Bench b;b.run();return 0;}catch(const std::exception&e){std::cerr<<e.what()<<'\n';return 2;}}
