// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// palim_at_dma: the IBM PC AT DMA pair and page registers, programmed as the
// AT BIOS does it (IBM 5170 Technical Reference 6280070, POST p.5-39 to 5-41
// and p.5-70, diskette DMA set-up p.5-106) and used on 8-bit and 16-bit
// channels, with wrong programming that must show.
#include "Vpalim_at_dma.h"
#include "verilated.h"
#include <cstdint>
#include <iostream>
#include <stdexcept>
#include <string>
#include <vector>
static void need(bool b,const char* s){if(!b)throw std::runtime_error(s);}
struct Event{unsigned channel,address,word,kind,dack,grant;};
struct Bench{
    VerilatedContext c;Vpalim_at_dma d{&c};unsigned clocks=0,cases=0,checks=0;uint64_t transfers=0;
    unsigned dreq=0,latency=2,grant_delay=3,release_delay=24;bool hold_grant=true;
    void step(){d.clk=0;d.tick=clocks%16==15;d.dreq=dreq;d.eval();c.timeInc(1);d.clk=1;d.eval();clocks++;c.timeInc(1);d.clk=0;d.eval();checks++;}
    void reset(){d.reset=1;d.__SYM__abort=0;d.io_valid=0;d.io_rsp_ready=0;d.io_write=0;d.io_address=0;d.io_wdata=0;
        dreq=0;d.eop_n=1;d.grant=0;d.transfer_ready=0;d.transfer_rsp_valid=0;d.transfer_error=0;step();d.reset=0;step();}
    unsigned io(unsigned a,bool w,unsigned v=0,bool error=false){
        d.io_address=a;d.io_write=w;d.io_wdata=v;d.io_valid=1;d.eval();unsigned until=clocks+5000;
        while(!d.io_ready && clocks<until)step();need(d.io_ready,"I/O request watchdog");step();d.io_valid=0;d.eval();
        need(d.io_rsp_valid,"missing I/O reply");unsigned r=d.io_rdata;
        if(bool(d.io_error)!=error)throw std::runtime_error("I/O error flag at port "+std::to_string(a));
        d.io_rsp_ready=1;step();d.io_rsp_ready=0;d.eval();return r;
    }
    void out(unsigned a,unsigned v){io(a,true,v);}
    unsigned in(unsigned a){return io(a,false);}
    // A bus that grants HOLD grant_delay clocks after HRQ, takes it back
    // release_delay clocks after HRQ falls, and answers each transfer after
    // `latency` clocks. Runs until `n` transfers and the pair is idle.
    std::vector<Event> run(unsigned n,unsigned limit=200000,unsigned drop_after=0,unsigned drop_mask=0){
        std::vector<Event> e;bool pending=false;unsigned wait=0,gw=0,rel=0;unsigned until=clocks+limit;
        while(clocks<until){
            if(d.hrq && hold_grant){rel=0;if(gw++>=grant_delay)d.grant=1;}else{gw=0;if(rel++>=release_delay)d.grant=0;}
            d.transfer_ready=!pending;d.transfer_rsp_valid=pending && wait==0;d.eval();
            bool accept=d.transfer_valid && d.transfer_ready;
            if(accept){
                Event x{unsigned(d.transfer_channel),unsigned(d.transfer_address),unsigned(d.transfer_word),
                    unsigned(d.transfer_type),unsigned(d.dack_n),unsigned(d.grant)};
                e.push_back(x);
            }
            bool reply=d.transfer_rsp_valid && d.transfer_rsp_ready;
            step();
            if(reply){pending=false;}
            if(wait)wait--;
            if(accept){pending=true;wait=latency;transfers++;
                if(drop_after && e.size()==drop_after)dreq&=~drop_mask;}
            if(e.size()>=n && !pending && !d.busy && !d.hrq)break;
        }
        d.transfer_ready=0;d.transfer_rsp_valid=0;d.grant=0;d.eval();
        for(int i=0;i<64;i++)step(); // let both chips settle to idle
        return e;
    }
    void idle(unsigned n){for(unsigned i=0;i<n;i++)step();}
    // IBM 5170 POST, p.5-39 to 5-41, and the mask/request writes of p.5-70.
    void post(){
        out(0x08,0x04);out(0xd0,0x04);need((d.command_probe&0x0404)==0x0404,"POST: both controllers disabled");
        static const unsigned patterns[]={0xff,0x00,0x55,0xaa};
        out(0x0d,0);
        for(unsigned p:patterns)for(unsigned r=0;r<8;r++){out(r,p);out(r,p);unsigned lo=in(r),hi=in(r);
            need(lo==p && hi==p,"POST: controller 1 register wrap");}
        out(0xda,0);
        for(unsigned p:patterns)for(unsigned r=0;r<8;r++){out(0xc0+2*r,p);out(0xc0+2*r,p);unsigned lo=in(0xc0+2*r),hi=in(0xc0+2*r);
            need(lo==p && hi==p,"POST: controller 2 register wrap");}
        out(0x08,0);out(0xd0,0);need(d.command_probe==0,"POST: command 00h");
        out(0x0b,0x40);out(0xd6,0xc0);out(0x0b,0x41);out(0xd6,0x41);out(0x0b,0x42);out(0xd6,0x42);out(0x0b,0x43);out(0xd6,0x43);
        for(unsigned port=0x81;port<=0x8f;port++)for(unsigned v:{0xffu,0x00u,0x55u,0xaau,0xccu,0x33u}){
            out(port,v);need(in(port)==v,"POST: page register write/read");}
        out(0xd2,0);out(0xd4,0); // p.5-70: request register (D2h) and single mask (D4h) of channel 4
        need(d.mask_probe==0xef,"POST: only channel 4 unmasked");
    }
    // Program one channel as the BIOS diskette set-up does (p.5-106).
    void program(unsigned ch,unsigned mode,unsigned address,unsigned count,unsigned page,bool unmask=true){
        static const unsigned page_port[8]={0x87,0x83,0x81,0x82,0x8f,0x8b,0x89,0x8a};
        unsigned c=ch&3;
        if(ch<4){out(0x0a,4|c);out(0x0c,0);out(0x0b,mode|c);out(2*c,address&255);out(2*c,address>>8);
            out(2*c+1,count&255);out(2*c+1,count>>8);out(page_port[ch],page);if(unmask)out(0x0a,c);}
        else{out(0xd4,4|c);out(0xd8,0);out(0xd6,mode|c);out(0xc0+4*c,address&255);out(0xc0+4*c,address>>8);
            out(0xc2+4*c,count&255);out(0xc2+4*c,count>>8);out(page_port[ch],page);if(unmask)out(0xd4,c);}
    }
    unsigned current(unsigned ch,bool count_register){
        unsigned c=ch&3;
        if(ch<4){out(0x0c,0);unsigned a=2*c+count_register;unsigned l=in(a);return l|(in(a)<<8);}
        out(0xd8,0);unsigned a=0xc0+4*c+2*count_register;unsigned l=in(a);return l|(in(a)<<8);
    }
    void check_dack(const Event& x){
        unsigned want=0xff^(1u<<x.channel);if(x.channel<4)want^=0x10; // 8-bit: channel 4 acknowledges the cascade
        if(x.dack!=want)throw std::runtime_error("DACK lines for channel "+std::to_string(x.channel));
        need(x.grant,"transfer without the CPU hold acknowledge");
        need(x.word==(x.channel>=4),"transfer width follows the controller");
    }
    void run_all(){
        reset();need(d.mask_probe==0xff && d.command_probe==0 && !d.hrq,"reset: all masked, command 0");cases++;
        post();cases++;
        // Aliases from the decode of A3-A0 (controller 1, page registers) and A4-A1 (controller 2).
        out(0x93,0x5a);need(in(0x83)==0x5a && d.refresh_page==0x33,"page register alias 90h-9Fh and 8Fh refresh page");
        out(0x80,0x12);need(in(0x80)==0x12 && in(0x90)==0x12,"port 80h is a page mapper register");cases++;
        for(unsigned bad:{0x20u,0x40u,0x60u,0xa0u,0xe0u,0x100u,0x3ffu})io(bad,false,0,true);
        io(0x09,false,0,true);io(0xd2,false,0,true);io(0x19,false,0,true);cases++;
        // Diskette-style single transfers on channel 2 (p.5-106): mode 46h, page 81h.
        program(2,0x44,0xfff0,0x0004,0x07);dreq=4;
        unsigned rises=0;bool last=false;std::vector<Event> e;
        {unsigned tc=0;bool pending=false;unsigned wait=0,gw=0;unsigned until=clocks+100000;
            while(clocks<until && e.size()<5){
                if(d.hrq){if(gw++>=grant_delay)d.grant=1;}else{d.grant=0;gw=0;}
                if(d.hrq && !last)rises++;last=d.hrq;
                d.transfer_ready=!pending;d.transfer_rsp_valid=pending && wait==0;d.eval();
                bool accept=d.transfer_valid && d.transfer_ready,reply=d.transfer_rsp_valid && d.transfer_rsp_ready;
                if(accept)e.push_back({unsigned(d.transfer_channel),unsigned(d.transfer_address),unsigned(d.transfer_word),
                    unsigned(d.transfer_type),unsigned(d.dack_n),unsigned(d.grant)});
                step();if(d.tc_pulse)tc++;if(reply)pending=false;if(wait)wait--;if(accept){pending=true;wait=latency;}
            }
            while(d.busy||pending){d.grant=d.hrq;d.transfer_rsp_valid=pending;d.eval();bool reply=d.transfer_rsp_valid&&d.transfer_rsp_ready;step();if(d.tc_pulse)tc++;if(reply)pending=false;}
            d.grant=0;dreq=0;idle(64);
            need(e.size()==5 && tc==1,"channel 2: five transfers, one terminal count");
            need(rises==5,"single mode releases the hold after each transfer");}
        for(unsigned i=0;i<5;i++){check_dack(e[i]);
            need(e[i].channel==2 && e[i].kind==1 && e[i].address==(0x070000u|((0xfff0+i)&0xffff)),"channel 2 byte address and page");}
        need((in(0x08)&0x0f)==4 && (in(0x08)&0x0f)==0,"channel 2 terminal count, cleared by the status read");
        need(d.mask_probe&0x04,"channel 2 masked after terminal count");
        need(current(2,false)==0xfff5 && current(2,true)==0xffff,"channel 2 current registers after TC");cases++;
        // Byte channels wrap within their 64 KiB page (p.1-10).
        program(1,0x84,0xfffe,3,0x05);dreq=2;e=run(4);dreq=0;
        need(e.size()==4,"channel 1 block of four");
        for(unsigned i=0;i<4;i++){check_dack(e[i]);need(e[i].channel==1 && e[i].address==(0x050000u|((0xfffe + i)&0xffff)),"64 KiB page wrap on channel 1");}
        need((in(0x08)&0x0f)==2,"channel 1 terminal count");cases++;
        // Channel 0 (page 87h), demand mode, decrement, autoinitialize, read.
        program(0,0x38,0x0001,2,0x0a);dreq=1;e=run(3,200000,3,1);dreq=0;
        need(e.size()==3,"channel 0 demand of three");
        for(unsigned i=0;i<3;i++){check_dack(e[i]);need(e[i].channel==0 && e[i].kind==2 && e[i].address==(0x0a0000u|((0x0001-i)&0xffff)),"decrement within the page on channel 0");}
        need(current(0,false)==1 && current(0,true)==2 && !(d.mask_probe&1),"autoinitialize restores channel 0, mask kept");
        need((in(0x08)&0x0f)==1,"channel 0 terminal count");cases++;
        // Channel 3 (page 82h).
        program(3,0x48,0x1234,0,0xc3);dreq=8;e=run(1);dreq=0;
        need(e.size()==1 && e[0].channel==3 && e[0].address==0xc31234 && e[0].kind==2,"channel 3 page 82h");check_dack(e[0]);
        need((in(0x08)&0x0f)==8,"channel 3 terminal count");cases++;
        // Word channels: address = page[7:1] : current address : 0 (p.1-10, 1-11).
        program(5,0x84,0xfffe,3,0x13);dreq=0x20;e=run(4);dreq=0;
        need(e.size()==4,"channel 5 block of four words");
        static const unsigned w5[4]={0x13fffc,0x13fffe,0x120000,0x120002};
        for(unsigned i=0;i<4;i++){check_dack(e[i]);need(e[i].channel==5 && e[i].word && e[i].kind==1 && e[i].address==w5[i],"128 KiB word block on channel 5, page bit 0 unused");}
        need((in(0xd0)&0x0f)==2 && (in(0x08)&0x0f)==0,"channel 5 terminal count in controller 2");cases++;
        program(6,0xa0,0x0001,2,0xfe);dreq=0x40;e=run(3);dreq=0;
        static const unsigned w6[3]={0xfe0002,0xfe0000,0xffFFFE};
        need(e.size()==3,"channel 6 block of three");
        for(unsigned i=0;i<3;i++){check_dack(e[i]);need(e[i].channel==6 && e[i].kind==0 && e[i].address==w6[i],"verify, decrement, word wrap on channel 6");}cases++;
        program(7,0x48,0x8000,0,0x01);dreq=0x80;e=run(1);dreq=0;
        need(e.size()==1 && e[0].channel==7 && e[0].address==0x010000 && e[0].kind==2,"channel 7 page 8Ah, page bit 0 unused");check_dack(e[0]);cases++;
        need((in(0xd0)&0x0f)==0xc,"channels 6 and 7 terminal counts");
        // Priority: the cascade (channel 4) is the highest on controller 2, so
        // channels 0-3 come before 5-7, and 0 before 3, 5 before 7 (p.1-34).
        program(0,0x48,0x100,0,1);program(3,0x48,0x300,0,3);program(5,0x48,0x500,0,5);program(7,0x48,0x700,0,7);
        // The byte requests come first: the cascade request reaches controller 2
        // one DMA clock after controller 1 sees its DREQ, so a word request in
        // that same clock would be taken first (see docs/dma8237.md).
        dreq=0x09;idle(40);need(d.hrq,"cascade request reaches the CPU");dreq=0xa9;e=run(4);dreq=0;
        {std::string order;for(auto&x:e)order+=char('0'+x.channel);
         if(order!="0357")throw std::runtime_error("AT priority order 0,3,5,7: got "+order);}
        in(0x08);in(0xd0);cases++;
        // Masking channel 4 holds back every byte channel; controller 2 still
        // reports the cascade request in its status (8237A p.9).
        program(1,0x48,0x10,0,0x20);out(0xd4,4);dreq=2;idle(400);
        need(!d.hrq && !d.transfer_valid,"masked channel 4 blocks channel 1");
        need((in(0xd0)&0x10)!=0,"controller 2 status shows the cascade request");
        out(0xd4,0);e=run(1);dreq=0;need(e.size()==1 && e[0].channel==1 && e[0].address==0x200010,"unmasked cascade lets channel 1 through");cases++;
        // Write-all-mask and clear-mask on both controllers.
        program(6,0x48,0x10,0,0x40,false);program(2,0x48,0x10,0,0x40,false);
        out(0xde,0x0f);out(0x0f,0x00);dreq=0x44;idle(400);need(!d.hrq && d.mask_probe==0xf0,"write all mask bits on controller 2");
        out(0xdc,0);e=run(2);dreq=0;
        need(e.size()==2 && e[0].channel==2 && e[1].channel==6,"clear mask register enables channel 4 and 6");cases++;
        // A disabled controller 2 stops the byte channels too; a disabled controller 1 does not stop word channels.
        program(2,0x48,0x10,0,0x40);program(5,0x48,0x10,0,0x40);out(0xd0,4);dreq=0x24;idle(400);
        need(!d.hrq,"controller 2 disabled blocks all channels");
        out(0xd0,0);out(0x08,4);e=run(1);dreq=0;idle(400);need(e.size()==1 && e[0].channel==5 && !d.hrq,"controller 1 disabled: only channel 5");
        out(0x08,0);dreq=4;e=run(1);dreq=0;need(e.size()==1 && e[0].channel==2,"controller 1 enabled again");cases++;
        // External EOP ends a block on channel 2 with its TC bit.
        program(2,0x84,0x0,100,0x40);in(0x08);dreq=4;
        {unsigned seen=0,gw=0;bool pending=false;unsigned until=clocks+100000;
            while(clocks<until){if(d.hrq){if(gw++>=3)d.grant=1;}else{d.grant=0;gw=0;}
                d.transfer_ready=!pending;d.transfer_rsp_valid=pending;d.eval();
                bool accept=d.transfer_valid&&d.transfer_ready,reply=d.transfer_rsp_valid&&d.transfer_rsp_ready;
                d.eop_n=!(seen==3 && reply);step();if(reply)pending=false;if(accept){pending=true;seen++;}
                if(seen>=3 && !pending && !d.busy && !d.hrq)break;}
            d.eop_n=1;d.grant=0;d.transfer_ready=0;d.transfer_rsp_valid=0;dreq=0;idle(64);
            need(seen==3 && (in(0x08)&4) && (d.mask_probe&4),"external EOP ends channel 2");}cases++;
        // 65536 words: a whole 128 KiB block on channel 7.
        latency=0;program(7,0x84,0,0xffff,0x42);dreq=0x80;e=run(65536,20000000);dreq=0;latency=2;
        need(e.size()==65536 && e.front().address==0x420000 && e.back().address==0x43fffe,"65536 words fill one 128 KiB block");
        for(unsigned i=0;i<e.size();i++)need(e[i].address==0x420000u+2*i,"word address sequence");cases++;
        // Wrong programming that must show.
        // (1) Channel 4 not in cascade mode: a channel 1 request becomes a channel 4 transfer.
        reset();post();out(0xd6,0x40);program(1,0x48,0x10,0,0x20);dreq=2;e=run(1,20000);dreq=0;
        need(!e.empty() && e[0].channel==4 && e[0].word,"channel 4 not in cascade mode transfers itself");cases++;
        // (2) DACK sense active high on controller 2: channel 4's DACK is then
        // the hold acknowledge of controller 1 all the time, and controller 1
        // moves data without the CPU's hold acknowledge, as on the board.
        reset();post();out(0xd0,0x80);program(1,0x48,0x10,0,0x20);hold_grant=false;dreq=2;e=run(1,20000);dreq=0;hold_grant=true;
        need(!e.empty() && e[0].channel==1 && !e[0].grant,"inverted DACK sense on controller 2 lets controller 1 run without HLDA");cases++;
        // (3) Controller 1 left masked after POST (no p.5-70 write): nothing moves.
        reset();post();out(0xd4,4);program(2,0x48,0x10,0,0x20);dreq=4;idle(2000);dreq=0;
        need(!d.hrq && !d.transfer_valid,"masked cascade: no hold request");cases++;
        std::cout<<"{\"passed\":true,\"cases\":"<<cases<<",\"cycles\":"<<clocks<<",\"property_checks\":"<<checks
            <<",\"transfers\":"<<transfers<<",\"word_block_transfers\":65536}\n";
    }
};
int main(){try{Bench b;b.run_all();return 0;}catch(const std::exception&e){std::cerr<<e.what()<<'\n';return 2;}}
