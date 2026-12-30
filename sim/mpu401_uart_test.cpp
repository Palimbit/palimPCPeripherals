// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// palim_mpu401_uart against the Roland MPU-401 Technical Reference Manual,
// version 1.5 ("TRM p.", printed page): DATAPORT, STATPORT and COMPORT with
// DSR* and DRR* (p.7, p.57-59), the ACK $FE (p.13), UART mode $3F and the
// RESET that leaves it without an ACK (p.13, p.22), RESET $FF (p.37); and
// against the MIDI 1.0 Electrical Specification Update CA-033 (p.2): 31.25
// kbaud, start bit 0, eight data bits LSB first, stop bit 1. The module runs
// at its default 80 MHz: one MIDI bit is 2560 clocks.
#include "Vpalim_mpu401_uart.h"
#include "verilated.h"
#include <cstdint>
#include <cstdio>
#include <iostream>
#include <stdexcept>
#include <string>
#include <vector>
static uint64_t needs=0;
static void need(bool b,const std::string& s){needs++;if(!b)throw std::runtime_error(s);}
static const unsigned BIT=2560;
struct Bench{
    VerilatedContext c;Vpalim_mpu401_uart d{&c};
    std::vector<uint8_t> line;   // midi_out after each clock
    void clk(){
        d.clk=0;d.eval();d.clk=1;d.eval();
        d.rd=0;d.wr=0;d.eval();line.push_back(d.midi_out);
    }
    Bench(){d.reset=1;d.rd=0;d.wr=0;d.a0=0;d.wdata=0;d.midi_in=1;d.eval();clk();clk();d.reset=0;d.eval();line.clear();}
    void run(unsigned n){for(unsigned i=0;i<n;i++)clk();}
    unsigned rd(unsigned a0){d.a0=a0;d.rd=1;d.eval();unsigned v=d.rdata;clk();return v;}
    void wr(unsigned a0,unsigned v){d.a0=a0;d.wdata=v;d.wr=1;clk();}
    unsigned status(){d.a0=1;d.eval();return d.rdata;}
    // TRM p.57: wait for DRR* low, then write.
    void send(unsigned a0,unsigned v){unsigned n=0;while(status()&0x40){clk();if(++n>100000)throw std::runtime_error("DRR* never low");}wr(a0,v);}
    // One MIDI frame on midi_in, bit by bit; stop is the stop bit level.
    void frame_in(unsigned v,unsigned stop=1){
        unsigned bits[10]={0};for(int i=0;i<8;i++)bits[i+1]=(v>>i)&1;bits[9]=stop;
        for(unsigned b:bits){d.midi_in=b;run(BIT);}
        d.midi_in=1;run(BIT);
    }
};
// The bytes on MIDI OUT, from the recorded line: every bit must hold its
// level for exactly BIT clocks from the falling edge of its start bit.
static std::vector<unsigned> frames(const std::vector<uint8_t>& l){
    std::vector<unsigned> out;size_t i=0;
    while(i<l.size()){
        if(l[i]){i++;continue;}
        if(i+10*BIT>l.size())throw std::runtime_error("frame cut short");
        unsigned v=0;
        for(unsigned b=0;b<10;b++){
            uint8_t level=l[i+b*BIT];
            for(unsigned k=0;k<BIT;k++)if(l[i+b*BIT+k]!=level)throw std::runtime_error("bit "+std::to_string(b)+" does not last 2560 clocks");
            if(b==0 && level)throw std::runtime_error("start bit not 0");
            if(b>=1 && b<=8)v|=unsigned(level)<<(b-1);
            if(b==9 && !level)throw std::runtime_error("stop bit not 1");
        }
        out.push_back(v);i+=10*BIT;
    }
    return out;
}
int main(int argc,char** argv){
    Verilated::commandArgs(argc,argv);
    try{
        {   // Power-up: no byte for the host, ready for a command (TRM p.7).
            Bench b;need(b.status()==0xbf,"power-up STATPORT: DSR* 1, DRR* 0, bits 5-0 1");
            need(!b.d.irq,"power-up: no interrupt");need(b.d.midi_out==1,"power-up: MIDI OUT idle");
            // Outside UART mode a DATAPORT write does not reach MIDI OUT.
            b.wr(0,0x90);b.run(12*BIT);need(frames(b.line).empty(),"intelligent mode: data write sends nothing");
        }
        {   // RESET $FF: ACK $FE in DATAPORT, DSR* low and the interrupt (TRM p.37, p.7).
            Bench b;b.send(1,0xff);
            need((b.status()&0x80)==0 && b.d.irq,"RESET: DSR* low and IRQ with the ACK");
            need(b.rd(0)==0xfe,"RESET: ACK $FE in DATAPORT");
            need(b.status()==0xbf && !b.d.irq,"reading DATAPORT clears DSR* and the interrupt");
            // A command outside UART mode is acknowledged.
            b.send(1,0xac);need(b.rd(0)==0xfe,"other command outside UART mode: ACK");
            // RESET with a byte waiting: the buffer is cleared, the ACK takes its place.
            b.send(1,0xac);b.send(1,0xff);need(b.rd(0)==0xfe && b.status()==0xbf,"RESET over a waiting byte: one ACK");
        }
        {   // UART mode $3F: ACK, then bytes to MIDI OUT at 31.25 kbaud, LSB first.
            Bench b;b.send(1,0x3f);need(b.rd(0)==0xfe,"UART mode $3F: ACK $FE");
            b.line.clear();
            b.send(0,0x90);b.send(0,0x3c);
            need((b.status()&0x40)!=0,"DRR* high while the holding byte is full");
            b.send(0,0x7f);b.run(32*BIT);
            auto f=frames(b.line);
            need(f.size()==3 && f[0]==0x90,"UART mode: 90h on MIDI OUT");
            need(f[1]==0x3c && f[2]==0x7f,"UART mode: 3Ch 7Fh follow in order");
            // Back to back: the next start bit follows the stop bit.
            size_t first=0;while(b.line[first])first++;
            need(b.line[first+10*BIT]==0 && b.line[first+20*BIT]==0,"bytes sent back to back, 320 us each");
            need(b.status()==0xbf,"idle in UART mode: DSR* 1, DRR* 0");
            // Commands other than RESET are ignored in UART mode (TRM p.22).
            b.send(1,0x3f);b.send(1,0xac);b.run(10);need(b.status()==0xbf && !b.d.irq,"UART mode: other commands ignored");
            // RESET leaves UART mode without an ACK (TRM p.13, p.22).
            b.send(1,0xff);b.run(10);need(b.status()==0xbf && !b.d.irq,"RESET leaving UART mode: no ACK");
            b.line.clear();b.wr(0,0x90);b.run(12*BIT);need(frames(b.line).empty(),"after RESET: data writes no longer sent");
            b.send(1,0xff);need(b.rd(0)==0xfe,"after leaving UART mode RESET is acknowledged again");
        }
        {   // RESET in UART mode drops a byte held for MIDI OUT; the byte on the line ends.
            Bench b;b.send(1,0x3f);b.rd(0);b.line.clear();
            b.wr(0,0x55);b.run(2);b.wr(0,0xaa);b.wr(1,0xff);b.run(24*BIT);
            auto f=frames(b.line);need(f.size()==1 && f[0]==0x55,"RESET clears the holding byte, the shifting byte ends");
        }
        {   // MIDI IN in UART mode: the byte in DATAPORT with DSR* and the interrupt.
            Bench b;b.send(1,0x3f);b.rd(0);
            b.frame_in(0xa5);need((b.status()&0x80)==0 && b.d.irq,"MIDI IN byte: DSR* low and IRQ");
            need(b.rd(0)==0xa5 && !b.d.irq,"MIDI IN byte A5h in DATAPORT");
            b.frame_in(0x3c,0);need(b.status()==0xbf && !b.d.irq,"a frame with a low stop bit is dropped");
            b.frame_in(0x01);b.frame_in(0x02);need(b.rd(0)==0x01 && b.status()==0xbf,"DATAPORT full: the next byte is lost");
            // Outside UART mode MIDI IN does not reach the host.
            b.send(1,0xff);b.frame_in(0x77);need(b.status()==0xbf,"intelligent mode: MIDI IN not passed");
        }
        std::printf("{\"passed\":true,\"checks\":%llu}\n",(unsigned long long)needs);
        return 0;
    }catch(const std::exception& e){
        std::cerr<<"FAIL: "<<e.what()<<"\n";
        std::printf("{\"passed\":false,\"checks\":%llu}\n",(unsigned long long)needs);
        return 1;
    }
}
