// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// palim_dma8237_core with PLAIN=1: what differs from palim_dma8237. No page
// registers (only A3-A0 are the chip's), cascade mode ignores the transfer type
// bits (8237A data sheet 231466-005 p.8, Mode Register), and a request
// withdrawn before DACK is not served and does not rotate the priority (p.2
// DREQ, p.5 Single Transfer Mode). Everything else is covered by the
// dma-equivalence-plain suite against the old chip.
#include "Vpalim_dma8237_core.h"
#include "verilated.h"
#include <iostream>
#include <stdexcept>
#include <vector>
static void need(bool b,const char* s){if(!b)throw std::runtime_error(s);}
struct Bench{
    VerilatedContext c;Vpalim_dma8237_core d{&c};unsigned clocks=0,cases=0,checks=0;
    void step(){d.clk=0;d.tick4=clocks%12==11;d.eval();c.timeInc(1);d.clk=1;d.eval();clocks++;c.timeInc(1);d.clk=0;d.eval();checks++;}
    void reset(){d.reset=1;d.__SYM__abort=0;d.io_valid=0;d.io_rsp_ready=0;d.io_write=0;d.io_address=0;d.io_wdata=0;
        d.dreq=0;d.eop_n=1;d.grant=0;d.transfer_ready=0;d.transfer_rsp_valid=0;d.transfer_error=0;step();d.reset=0;step();}
    unsigned io(unsigned a,bool w,unsigned v=0,bool error=false){
        d.io_address=a;d.io_write=w;d.io_wdata=v;d.io_valid=1;d.eval();unsigned until=clocks+5000;
        while(!d.io_ready && clocks<until)step();need(d.io_ready,"slave request watchdog");step();d.io_valid=0;d.eval();
        need(d.io_rsp_valid,"missing slave reply");unsigned r=d.io_rdata;need(bool(d.io_error)==error,"slave error ownership");
        d.io_rsp_ready=1;step();d.io_rsp_ready=0;d.eval();return r;
    }
    void out(unsigned a,unsigned v){io(a,true,v);}
    void word(unsigned a,unsigned v){out(12,0);out(a,v&255);out(a,v>>8);}
    void program(unsigned ch,unsigned a,unsigned n,unsigned mode){out(8,4);word(ch*2,a);word(ch*2+1,n);out(11,mode|ch);out(8,0);}
    // Grants HOLD after three clocks and answers every transfer at once.
    std::vector<unsigned> serve(unsigned limit){
        std::vector<unsigned> channels;bool pending=false;unsigned gw=0,until=clocks+limit;
        while(clocks<until){
            if(d.hrq){if(gw++>=3)d.grant=1;}else{d.grant=0;gw=0;}
            d.transfer_ready=!pending;d.transfer_rsp_valid=pending;d.eval();
            bool accept=d.transfer_valid && d.transfer_ready,reply=d.transfer_rsp_valid && d.transfer_rsp_ready;
            if(accept){need((d.transfer_address>>16)==0,"no page bits in a plain chip");channels.push_back(d.transfer_channel);}
            step();if(reply)pending=false;if(accept)pending=true;
            if(!channels.empty() && !pending && !d.busy && !d.hrq)break;
        }
        d.grant=0;d.transfer_ready=0;d.transfer_rsp_valid=0;d.eval();return channels;
    }
    void run(){
        reset();
        for(unsigned a:{0x81u,0x82u,0x83u,0x87u,0x10u,0x3ffu}){io(a,true,0x5a,true);io(a,false,0,true);}
        out(8,0);out(14,0);cases++;
        program(2,0x1234,0,0x48);out(10,2);d.dreq=4;auto e=serve(5000);d.dreq=0;
        need(e.size()==1 && e[0]==2,"plain chip transfers without page registers");cases++;
        // Cascade mode with the type bits 11: no fault, DACK on grant, no own transfer.
        reset();program(1,0,0,0xcc);out(10,1);d.dreq=2;
        for(unsigned i=0;i<100;i++){if(d.hrq)d.grant=1;need(!d.transfer_valid,"cascade owns no transfer");step();}
        need(!d.fault && d.hrq && d.dack_n==13,"cascade mode ignores the transfer type bits");
        d.dreq=0;for(unsigned i=0;i<100;i++){if(!d.hrq)d.grant=0;step();}need(!d.busy,"cascade release");cases++;
        // A DREQ that falls before DACK is not served.
        reset();program(0,0x100,0,0x48);program(1,0x200,0,0x48);program(2,0x300,0,0x48);out(15,0);out(8,0x10);
        d.dreq=2;for(unsigned i=0;i<40 && !d.hrq;i++)step();need(d.hrq,"HRQ for channel 1");
        d.dreq=0;for(unsigned i=0;i<40;i++)step();
        need(!d.hrq && !d.busy && !d.transfer_valid,"withdrawn DREQ drops HRQ without a transfer");
        need(((d.count_probe>>16)&0xffff)==0 && !(d.mask_probe&2),"withdrawn request leaves channel 1 untouched");cases++;
        // The withdrawn service does not rotate the priority: 0 still comes before 2.
        d.dreq=5;e=serve(5000);d.dreq=0;need(e.size()>=1 && e[0]==0,"withdrawn request does not rotate priority");cases++;
        // A software request cleared before DACK is not served either.
        reset();program(3,0x40,4,0x88);out(9,7);for(unsigned i=0;i<40 && !d.hrq;i++)step();need(d.hrq,"HRQ for a software request");
        out(9,3);for(unsigned i=0;i<40;i++)step();need(!d.hrq && !d.busy,"software request cleared before DACK");cases++;
        // A DREQ held until DACK is served as usual.
        reset();program(1,0x10,0,0x48);out(10,1);d.dreq=2;e=serve(5000);d.dreq=0;need(e.size()==1 && e[0]==1,"held DREQ served");cases++;
        std::cout<<"{\"passed\":true,\"cases\":"<<cases<<",\"service_cycles\":"<<clocks<<",\"property_checks\":"<<checks<<"}\n";
    }
};
int main(){try{Bench b;b.run();return 0;}catch(const std::exception&e){std::cerr<<e.what()<<'\n';return 2;}}
