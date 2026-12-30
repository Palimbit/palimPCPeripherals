// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// palim_ata_disk with its default timing parameters at CLOCK_HZ = 8 MHz:
// BSY after power on for 4 s and after a software reset for 5 ms, the
// shortest times of the Conner CP30104 manual (00501-045, p.55), and the
// index once per revolution at 3400 RPM (p.5), 441 us wide. Model timing,
// checked against the parameters it is derived from.
#include "Vpalim_ata_disk.h"
#include "verilated.h"
#include <cstdint>
#include <iostream>
#include <stdexcept>
#include <string>
static void need(bool b,const std::string& s){if(!b)throw std::runtime_error(s);}
int main(){
    try{
        VerilatedContext c;Vpalim_ata_disk d{&c};uint64_t clocks=0;
        auto step=[&]{d.clk=0;d.eval();c.timeInc(1);d.clk=1;d.eval();c.timeInc(1);d.clk=0;d.eval();clocks++;};
        d.media_ready=1;d.reset=1;d.host_reset=0;d.valid=0;d.rsp_ready=1;d.sec_req_ready=0;d.sec_rd_valid=0;d.sec_wr_ready=0;d.sec_done_valid=0;
        step();step();d.reset=0;uint64_t t0=clocks;
        while(d.status_probe&0x80){step();need(clocks-t0<40000000,"power on: BSY never cleared");}
        uint64_t on=clocks-t0;need(on>=32000000 && on<=32000003,"power on: BSY for 4 s, "+std::to_string(on)+" clocks");
        need((d.status_probe&0x50)==0x50,"power on: ready and seek complete");
        auto ctl=[&](unsigned v){d.cs0=0;d.cs1=1;d.address=6;d.write=1;d.wdata=v;d.valid=1;d.eval();while(!d.ready)step();step();d.valid=0;step();step();};
        ctl(0x0c);step();need(d.status_probe&0x80,"SRST: BSY");ctl(0x08);t0=clocks;
        while(d.status_probe&0x80){step();need(clocks-t0<100000,"SRST: BSY never cleared");}
        uint64_t rs=clocks-t0;need(rs>=40000-3 && rs<=40000+3,"SRST: BSY for 5 ms, "+std::to_string(rs)+" clocks");
        uint64_t rise=0,fall=0,rise2=0;bool was=d.status_probe&2;t0=clocks;
        while(!rise2){step();need(clocks-t0<400000,"index never repeats");bool i=d.status_probe&2;
            if(i && !was){if(!rise)rise=clocks;else rise2=clocks;}if(!i && was && rise && !fall)fall=clocks;was=i;}
        need(rise2-rise==(8000000ull/170)*3,"index period "+std::to_string(rise2-rise));
        need(fall-rise==441ull*8,"index width "+std::to_string(fall-rise));
        std::cout<<"{\"passed\":true,\"power_on_clocks\":"<<on<<",\"reset_clocks\":"<<rs<<",\"index_period_clocks\":"<<(rise2-rise)
                 <<",\"index_width_clocks\":"<<(fall-rise)<<",\"cycles\":"<<clocks<<"}\n";
        return 0;
    }catch(const std::exception& e){std::cerr<<e.what()<<'\n';return 2;}
}
