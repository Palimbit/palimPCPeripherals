// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// palim_ata_disk at register level against the AT Attachment standard (X3T10
// 791D revision 4c; "ATA", clause) and the Conner CP30064/CP30084/CP30104
// Product Manual (00501-045, July 1991; "CP", printed page): power-on and
// reset values, status and INTRQ transitions with nIEN, every command the
// drive lists, PIO data blocks, translation geometry and its bounds, image
// errors, abort cases and the absent Drive 1. The sector image is a model in
// this bench with a programmable latency and per-sector faults.
#include "Vpalim_ata_disk.h"
#include "verilated.h"
#include <array>
#include <cstdint>
#include <cstdio>
#include <iostream>
#include <map>
#include <stdexcept>
#include <string>
#include <vector>
static uint64_t needs=0;
static void need(bool b,const std::string& s){needs++;if(!b)throw std::runtime_error(s);}
static std::string hx(unsigned v){char b[16];std::snprintf(b,sizeof b,"%Xh",v);return b;}
constexpr unsigned TOTAL=237744;
constexpr unsigned BSY=0x80,DRDY=0x40,DWF=0x20,DSC=0x10,DRQ=0x08,CORR=0x04,IDX=0x02,ERR=0x01;
constexpr unsigned READY=DRDY|DSC;   // 50h

struct Bench{
    VerilatedContext c;Vpalim_ata_disk d{&c};
    uint64_t clocks=0;unsigned cases=0,irq_edges=0,sectors_read=0,sectors_written=0;
    // Image model.
    std::map<uint32_t,std::array<uint16_t,256>> img;std::map<uint32_t,unsigned> faults;
    unsigned latency=3;std::vector<std::pair<uint32_t,bool>> reqlog;
    enum{B_IDLE,B_WAIT,B_READ,B_WRITE,B_DONE} bs=B_IDLE;uint32_t blba=0;bool bwrite=false;unsigned bidx=0,bwait=0;
    std::array<uint16_t,256> bbuf{};bool prev_intrq=false,media=true;
    static uint16_t pattern(uint32_t lba,unsigned i){return uint16_t(((lba*2654435761u)>>9)^(i*40503u)^(lba<<3)^i);}
    uint16_t word(uint32_t lba,unsigned i){auto it=img.find(lba);return it==img.end() ? pattern(lba,i):it->second[i];}
    unsigned fault(uint32_t lba){auto it=faults.find(lba);return it==faults.end() ? 0:it->second;}

    void step(){
        d.media_ready=media;
        d.sec_req_ready=bs==B_IDLE;
        d.sec_rd_valid=bs==B_READ;d.sec_rd_data=bs==B_READ ? word(blba,bidx):0;
        d.sec_wr_ready=bs==B_WRITE;
        d.sec_done_valid=bs==B_DONE;d.sec_done_error=bs==B_DONE ? fault(blba):0;
        d.clk=0;d.eval();
        bool req=d.sec_req_valid && d.sec_req_ready,rd=d.sec_rd_valid && d.sec_rd_ready;
        bool wr=d.sec_wr_valid && d.sec_wr_ready,done=d.sec_done_valid && d.sec_done_ready;
        uint32_t lba=d.sec_req_lba;bool w=d.sec_req_write;uint16_t wv=d.sec_wr_data;
        c.timeInc(1);d.clk=1;d.eval();clocks++;c.timeInc(1);d.clk=0;d.eval();
        if(req){need(lba<TOTAL,"image request LBA beyond capacity: "+std::to_string(lba));
            blba=lba;bwrite=w;bidx=0;bwait=latency;bs=B_WAIT;reqlog.push_back({lba,w});}
        else if(bs==B_WAIT){if(bwait)bwait--;else bs=bwrite ? B_WRITE:B_READ;}
        else if(bs==B_READ && rd){if(++bidx==256)bs=B_DONE;}
        else if(bs==B_WRITE && wr){bbuf[bidx]=wv;if(++bidx==256)bs=B_DONE;}
        else if(bs==B_DONE && done){
            unsigned f=fault(blba);
            if(bwrite){if(f==0 || f==2){img[blba]=bbuf;sectors_written++;}}else sectors_read++;
            bs=B_IDLE;
        }
        if(d.intrq && !prev_intrq)irq_edges++;prev_intrq=d.intrq;
    }
    void steps(unsigned n){for(unsigned i=0;i<n;i++)step();}
    struct R{unsigned v;bool fl,d7;};
    R io(bool cs0,bool cs1,unsigned a,bool w,unsigned v){
        d.cs0=cs0;d.cs1=cs1;d.address=a;d.write=w;d.wdata=v;d.valid=1;d.rsp_ready=0;d.eval();unsigned n=0;
        while(!d.ready){step();need(++n<100,"bus watchdog");}
        step();d.valid=0;n=0;
        while(!d.rsp_valid){step();need(++n<10,"missing response");}
        R r{unsigned(d.rdata),bool(d.rsp_float),bool(d.rsp_d7_float)};
        d.rsp_ready=1;step();d.rsp_ready=0;return r;
    }
    unsigned rd(unsigned a){return io(1,0,a,false,0).v;}
    void wr(unsigned a,unsigned v){io(1,0,a,true,v);}
    unsigned st(){return rd(7)&~IDX;}                       // status, IDX masked
    unsigned alt(){return io(0,1,6,false,0).v&~IDX;}
    void devctl(unsigned v){io(0,1,6,true,v);}
    unsigned data(){return io(1,0,0,false,0).v;}
    void dataw(unsigned v){io(1,0,0,true,v);}
    unsigned probe(){return d.status_probe&~IDX;}
    void wait_busy_clear(const std::string& what,unsigned limit=200000){
        unsigned n=0;while(d.status_probe&BSY){step();need(++n<limit,what+": BSY never cleared");}
    }
    void wait_irq(const std::string& what,unsigned limit=200000){
        unsigned n=0;while(!d.intrq){step();need(++n<limit,what+": no INTRQ");}
    }
    void power_on(){
        d.reset=1;d.host_reset=0;d.valid=0;d.rsp_ready=0;d.cs0=0;d.cs1=0;d.address=0;d.write=0;d.wdata=0;
        bs=B_IDLE;steps(3);d.reset=0;step();
    }
    void boot(){power_on();wait_busy_clear("power on");reqlog.clear();}
    void chs(unsigned cyl,unsigned head,unsigned sec,unsigned count,unsigned drv=0){
        wr(2,count);wr(3,sec);wr(4,cyl&255);wr(5,cyl>>8);wr(6,0xa0|(drv<<4)|head);
    }
    unsigned cyl(){return rd(4)|(rd(5)<<8);}
    static uint32_t lba_of(unsigned c,unsigned h,unsigned s,unsigned H=8,unsigned S=39){return (c*H+h)*S+s-1;}
    std::vector<uint16_t> identify(){
        wr(6,0xa0);wr(7,0xec);wait_irq("IDENTIFY");
        need(st()==(READY|DRQ),"IDENTIFY: DRQ with INTRQ, status "+hx(st()));
        std::vector<uint16_t> w(256);for(auto& x:w)x=uint16_t(data());
        need(probe()==READY && !d.intrq,"IDENTIFY: end of the block, no INTRQ");return w;
    }
    void expect_task(unsigned c,unsigned h,unsigned s,unsigned n,const std::string& what){
        unsigned gc=cyl(),gh=rd(6)&15,gs=rd(3),gn=rd(2);
        need(gc==c && gh==h && gs==s && gn==n,what+": task file C/H/S/count "+std::to_string(gc)+"/"+std::to_string(gh)+"/"+
            std::to_string(gs)+"/"+std::to_string(gn)+" expected "+std::to_string(c)+"/"+std::to_string(h)+"/"+std::to_string(s)+"/"+std::to_string(n));
    }
    // Read n sectors with READ SECTORS: one INTRQ and DRQ per sector (ATA 10.1).
    void read_check(unsigned cmd,unsigned c,unsigned h,unsigned s,unsigned n,unsigned H,unsigned S,const std::string& what){
        chs(c,h,s,n&255);wr(7,cmd);uint32_t lba=lba_of(c,h,s,H,S);
        for(unsigned k=0;k<n;k++){
            wait_irq(what);unsigned x=st();need(x==(READY|DRQ),what+": sector "+std::to_string(k)+" status "+hx(x));
            need(!d.intrq,"status read clears INTRQ");
            for(unsigned i=0;i<256;i++){unsigned v=data();if(v!=word(lba+k,i))
                throw std::runtime_error(what+": LBA of sector "+std::to_string(k)+" word "+std::to_string(i));}
            if(k+1<n)need(probe()&BSY ? true:probe()==(READY|DRQ),what+": between sectors");
        }
        need(probe()==READY && !d.intrq,what+": end of the command, no INTRQ");
    }
    void write_sectors(unsigned cmd,unsigned c,unsigned h,unsigned s,unsigned n,unsigned H,unsigned S,uint16_t seed,const std::string& what){
        chs(c,h,s,n&255);unsigned before=irq_edges;wr(7,cmd);uint32_t lba=lba_of(c,h,s,H,S);
        for(unsigned k=0;k<n;k++){
            unsigned m=0;while(!(probe()&DRQ)){step();need(++m<100000,what+": no DRQ");}
            if(k==0)need(irq_edges==before && !d.intrq,"no INTRQ before the first write block");
            else{need(d.intrq,what+": INTRQ for sector "+std::to_string(k));st();}
            for(unsigned i=0;i<256;i++)dataw(uint16_t(seed+lba+k+i*7));
        }
        wait_irq(what+" completion");need(st()==READY,what+": completion status");
        for(unsigned k=0;k<n;k++)for(unsigned i=0;i<256;i++)
            need(word(lba+k,i)==uint16_t(seed+lba+k+i*7),what+": image LBA "+std::to_string(lba+k));
    }

    void power_and_reset(){
        power_on();
        need(probe()==BSY,"power on: BSY with DRDY clear");need(st()==BSY,"power on: status reads BSY");
        need(rd(2)==BSY,"BSY: task file reads return status");
        wait_busy_clear("power on");
        need(st()==READY,"power on: status 50h");need(rd(1)==1,"power on: diagnostic code 01h");
        need(rd(2)==1 && rd(3)==1 && rd(4)==0 && rd(5)==0 && rd(6)==0,"power on: task file 01 01 00 00 00");
        need(!d.intrq && irq_edges==0,"power on: no interrupt");need(d.intrq_enable,"nIEN=0 and Drive 0 selected drive INTRQ");
        cases++;
        // Cylinder high: two bits (CP p.27); unused read bits read 0 (CP p.24).
        wr(5,0xff);need(rd(5)==3,"cylinder high keeps two bits");wr(4,0xa5);need(rd(4)==0xa5,"cylinder low");
        wr(3,0x5a);wr(2,0x33);wr(6,0xae);need(rd(3)==0x5a && rd(2)==0x33 && rd(6)==0xae,"task file read back");cases++;
        // SRST: BSY while set, defaults after, no interrupt (ATA 8.1, CP p.54).
        wr(2,8);wr(6,0xa0);wr(7,0xc6);wait_irq("SET MULTIPLE");need(d.intrq,"pending INTRQ before SRST");
        wr(2,63);wr(6,0xaf);wr(7,0x91);wait_irq("INIT before SRST");   // translation 16 x 63, pending INTRQ
        need(d.intrq,"INIT: INTRQ");devctl(0x0c);need(!d.intrq,"SRST negates INTRQ");
        steps(100);need(probe()&BSY,"SRST: BSY held");devctl(0x08);need(probe()&BSY,"SRST: BSY after release");
        wait_busy_clear("SRST");need(st()==READY && rd(1)==1 && rd(2)==1 && rd(3)==1 && rd(6)==0,"SRST: initial task file");
        need(!d.intrq,"SRST: no interrupt at the end");
        auto w=identify();need(w[130]==762,"SRST restores the default translation");
        chs(0,0,1,2);wr(7,0xc4);wait_irq("READ MULTIPLE after SRST");need(st()==(READY|ERR) && rd(1)==4,"SRST disables multiple mode");cases++;
        // RESET-: same task file, clears nIEN.
        devctl(0x0a);need(!d.intrq_enable,"nIEN=1 floats INTRQ");d.host_reset=1;steps(5);d.host_reset=0;step();
        need(probe()&BSY,"RESET-: BSY");wait_busy_clear("RESET-");need(d.intrq_enable && rd(1)==1 && st()==READY,"RESET-: defaults and nIEN cleared");cases++;
    }
    void identify_words(){
        boot();auto w=identify();std::vector<uint16_t> x(256,0);
        x[0]=0x0c5a;x[1]=762;x[3]=8;x[6]=39;x[20]=3;x[21]=128;x[22]=4;x[47]=16;x[49]=1;x[128]=1524;x[130]=762;x[132]=0x4000;
        const char* m="CP30104";for(unsigned i=0;i<40;i++){unsigned ch=i<7 ? unsigned(m[i]):0x20u;x[27+i/2]|=uint16_t(i&1 ? ch:ch<<8);}
        for(unsigned i=0;i<256;i++)need(w[i]==x[i],"IDENTIFY word "+std::to_string(i)+" "+hx(w[i])+" expected "+hx(x[i]));
        // READ BUFFER returns the same 512 bytes (ATA 9.14).
        wr(7,0xe4);wait_irq("READ BUFFER");need(st()==(READY|DRQ),"READ BUFFER: DRQ");
        for(unsigned i=0;i<256;i++)need(data()==w[i],"READ BUFFER after IDENTIFY");need(probe()==READY,"READ BUFFER end");
        // WRITE BUFFER: DRQ without INTRQ, INTRQ at the end (ATA 10.2).
        unsigned e=irq_edges;wr(7,0xe8);steps(20);need(probe()==(READY|DRQ) && irq_edges==e,"WRITE BUFFER: DRQ without INTRQ");
        for(unsigned i=0;i<256;i++)dataw(0x1000+i*3);wait_irq("WRITE BUFFER");need(st()==READY,"WRITE BUFFER status");
        wr(7,0xe4);wait_irq("READ BUFFER 2");st();for(unsigned i=0;i<256;i++)need(data()==0x1000+i*3,"READ BUFFER after WRITE BUFFER");
        need(reqlog.empty(),"buffer commands touch no sector");cases++;
    }
    void reads_and_writes(){
        boot();
        read_check(0x20,0,0,1,1,8,39,"READ SECTORS one");need(reqlog.back().first==0,"READ: LBA 0 = C0 H0 S1");
        expect_task(0,0,1,0,"READ one: last sector read, count 0");
        read_check(0x21,5,7,38,5,8,39,"READ SECTORS head and cylinder wrap");
        expect_task(6,0,3,0,"READ: head wrap to cylinder 6, head 0, sector 3");cases++;
        reqlog.clear();read_check(0x20,700,3,1,256,8,39,"READ count 0");need(reqlog.size()==256,"count 0 requests 256 sectors");
        expect_task(700+(3*39+255)/312,((3*39+255)%312)/39,((3*39+255)%39)+1,0,"READ 256: last sector");cases++;
        write_sectors(0x30,10,2,5,1,8,39,0x1111,"WRITE SECTORS one");expect_task(10,2,5,0,"WRITE one: task file");
        write_sectors(0x31,10,7,37,6,8,39,0x2222,"WRITE SECTORS wrap");expect_task(11,0,3,0,"WRITE wrap: last sector written");
        read_check(0x20,10,7,37,6,8,39,"READ back written sectors");cases++;
        // Byte order: bytes 2n, 2n+1 in bits 7-0, 15-8 (CP p.24): the bench image is words, a check of the lane only.
        // READ VERIFY: BSY, no DRQ, one INTRQ (ATA 9.19, 10.3).
        reqlog.clear();chs(20,1,1,9);wr(7,0x40);unsigned m=0;
        while(!d.intrq){need(!(probe()&DRQ),"READ VERIFY: no DRQ");step();need(++m<100000,"READ VERIFY: no INTRQ");}
        need(st()==READY && reqlog.size()==9,"READ VERIFY: nine sectors, status 50h");expect_task(20,1,9,0,"READ VERIFY: last sector");
        need(irq_edges>0,"edges");cases++;
        // A new command abandons a transfer in progress (ATA 9).
        chs(0,0,1,4);wr(7,0x20);wait_irq("READ for abandon");st();for(int i=0;i<10;i++)data();
        wr(6,0xa0);wr(7,0x10);wait_irq("RECALIBRATE after abandon");need(st()==READY && cyl()==0,"new command abandons the transfer");cases++;
    }
    void geometry(){
        boot();
        // INITIALIZE DRIVE PARAMETERS: sectors per track in SC, heads minus 1 in DH (ATA 9.12).
        wr(2,63);wr(6,0xaf);wr(7,0x91);wait_irq("INIT");need(st()==READY,"INIT status");
        auto w=identify();need(w[130]==TOTAL/(16*63),"INIT: current cylinders "+std::to_string(w[130]));
        need(w[1]==762 && w[3]==8 && w[6]==39,"INIT leaves words 1, 3, 6 (ATA 9.9)");
        read_check(0x20,17,15,62,3,16,63,"READ in 16 x 63 translation");expect_task(18,0,1,0,"16 x 63: heads minus 1 wrap");cases++;
        // Bounds: ID not found (CP p.38-39).
        auto idnf=[&](unsigned c,unsigned h,unsigned s,const std::string& what){
            chs(c,h,s,1);wr(7,0x20);wait_irq(what);unsigned x=st();
            need(x==(READY|ERR) && rd(1)==0x10,what+": IDNF status "+hx(x));
        };
        idnf(0,0,64,"sector above the translation");idnf(0,0,0,"sector 0");
        idnf(235,0,1,"cylinder beyond the translation");read_check(0x20,234,15,63,1,16,63,"last sector of the translation");
        chs(234,15,63,2);wr(7,0x20);wait_irq("past the end");st();for(int i=0;i<256;i++)data();
        wait_irq("past the end: second sector");need(st()==(READY|ERR) && rd(1)==0x10,"cylinder beyond the translation on the second sector");
        expect_task(235,0,1,1,"IDNF: task file at the sector in error");cases++;
        // Heads minus 1: 4 heads, 17 sectors.
        wr(2,17);wr(6,0xa3);wr(7,0x91);wait_irq("INIT 4x17");st();
        w=identify();need(w[130]==TOTAL/(4*17),"heads minus 1: cylinders for 4 x 17");
        read_check(0x20,3,3,17,2,4,17,"READ 4 x 17");expect_task(4,0,1,0,"heads minus 1: head 3 is the last");
        idnf(0,4,1,"head beyond the translation");cases++;
        // Not checked by INIT, posted at access (ATA 9.12): 0 sectors per track.
        wr(2,0);wr(6,0xa0);wr(7,0x91);wait_irq("INIT 0");need(st()==READY,"INIT 0 accepted");idnf(0,0,1,"zero sectors per track");
        w=identify();need(w[130]==0,"zero sectors: no cylinders");cases++;
        // SEEK and RECALIBRATE (CP p.37, p.43).
        boot();chs(761,7,1,1);wr(7,0x70);wait_irq("SEEK");need(st()==READY,"SEEK in range");
        chs(762,0,1,1);wr(7,0x7f);wait_irq("SEEK out");need(st()==(READY|ERR) && rd(1)==0x10,"SEEK beyond the last cylinder: IDNF");
        chs(300,5,9,4);wr(7,0x1f);wait_irq("RECALIBRATE");need(st()==READY && cyl()==0 && rd(3)==9 && rd(2)==4 && (rd(6)&15)==5 && rd(1)==0,"RECALIBRATE: cylinder 0, others unchanged");
        need(reqlog.empty(),"SEEK and RECALIBRATE request no sector");cases++;
    }
    void multiple(){
        boot();
        chs(0,0,1,4);wr(7,0xc4);wait_irq("READ MULTIPLE disabled");need(st()==(READY|ERR) && rd(1)==4,"READ MULTIPLE before SET MULTIPLE aborts");
        chs(0,0,1,4);wr(7,0xc5);wait_irq("WRITE MULTIPLE disabled");need(st()==(READY|ERR) && rd(1)==4,"WRITE MULTIPLE before SET MULTIPLE aborts");
        for(unsigned b:{1u,2u,4u,8u,16u}){wr(2,b);wr(7,0xc6);wait_irq("SET MULTIPLE");need(st()==READY,"SET MULTIPLE "+std::to_string(b));}
        wr(2,3);wr(7,0xc6);wait_irq("SET MULTIPLE 3");need(st()==(READY|ERR) && rd(1)==4,"SET MULTIPLE 3 aborts");
        chs(0,0,1,4);wr(7,0xc4);wait_irq("after bad count");need(st()==(READY|ERR),"unsupported block count disables multiple mode");
        cases++;
        // Blocks of 8: 20 sectors -> 8, 8, 4, one INTRQ per block (ATA 9.17).
        wr(2,8);wr(7,0xc6);wait_irq("SET MULTIPLE 8");st();
        chs(3,6,30,20);unsigned e=irq_edges;wr(7,0xc4);uint32_t lba=lba_of(3,6,30);unsigned blocks[]={8,8,4};unsigned k=0;
        for(unsigned b:blocks){
            wait_irq("READ MULTIPLE block");need(st()==(READY|DRQ),"READ MULTIPLE: block DRQ");
            for(unsigned i=0;i<b*256;i++){
                if(i%256==0 && i)need(probe()==(READY|DRQ),"READ MULTIPLE: DRQ holds across the block");
                need(data()==word(lba+k+i/256,i%256),"READ MULTIPLE data, block of "+std::to_string(b));
            }
            k+=b;
        }
        need(irq_edges-e==3,"READ MULTIPLE: three interrupts for 8+8+4");need(probe()==READY,"READ MULTIPLE end");
        expect_task(3+(6*39+29+19)/312,((6*39+29+19)%312)/39,((6*39+29+19)%39)+1,0,"READ MULTIPLE: last sector");cases++;
        // WRITE MULTIPLE: first block without INTRQ, then per block.
        chs(50,0,1,11);e=irq_edges;wr(7,0xc5);lba=lba_of(50,0,1);unsigned wb[]={8,3};k=0;
        for(unsigned bi=0;bi<2;bi++){
            unsigned m=0;while(!(probe()&DRQ)){step();need(++m<100000,"WRITE MULTIPLE DRQ");}
            if(bi==0)need(irq_edges==e,"no INTRQ before the first write block");else{need(d.intrq,"WRITE MULTIPLE block INTRQ");st();}
            for(unsigned i=0;i<wb[bi]*256;i++){
                if(i%256==0 && i)need(probe()==(READY|DRQ),"WRITE MULTIPLE: DRQ holds across the block");
                dataw(uint16_t(0x7000+k*256+i));
            }
            k+=wb[bi];
        }
        wait_irq("WRITE MULTIPLE end");need(st()==READY && irq_edges-e==2,"WRITE MULTIPLE: interrupts after block 1 and at the end");
        for(unsigned s=0;s<11;s++)for(unsigned i=0;i<256;i++)need(word(lba+s,i)==uint16_t(0x7000+s*256+i),"WRITE MULTIPLE image");
        cases++;
        // Block of 16 with 256 sectors: 16 blocks.
        wr(2,16);wr(7,0xc6);wait_irq("SET MULTIPLE 16");st();chs(100,0,1,0);e=irq_edges;wr(7,0xc4);lba=lba_of(100,0,1);
        for(unsigned b=0;b<16;b++){wait_irq("READ MULTIPLE 16");st();for(unsigned i=0;i<4096;i++)need(data()==word(lba+b*16+i/256,i%256),"READ MULTIPLE 16 data");}
        need(irq_edges-e==16 && probe()==READY,"READ MULTIPLE 256 sectors in 16 blocks");cases++;
    }
    void errors(){
        boot();
        // Uncorrectable: DRQ with ERR, flawed data, stops at the sector (ATA 9.18, CP p.38).
        uint32_t base=lba_of(40,0,1);faults[base+2]=1;chs(40,0,1,4);wr(7,0x20);
        for(unsigned k=0;k<2;k++){wait_irq("UNC");st();for(int i=0;i<256;i++)data();}
        wait_irq("UNC sector");unsigned x=st();need(x==(READY|DRQ|ERR) && rd(1)==0x40,"UNC: flawed sector with DRQ and ERR, status "+hx(x));
        expect_task(40,0,3,2,"UNC: task file at the sector in error");
        for(unsigned i=0;i<256;i++)need(data()==word(base+2,i),"UNC: flawed sector data");
        need(probe()==(READY|ERR) && !d.intrq,"UNC: the read ends");cases++;
        // ID not found from the image: no data.
        faults[base+5]=3;chs(40,0,6,1);wr(7,0x21);wait_irq("IDNF image");need(st()==(READY|ERR) && rd(1)==0x10,"image IDNF");cases++;
        // Corrected: CORR, the transfer goes on (ATA 7.2.13).
        faults[base+7]=2;chs(40,0,7,3);wr(7,0x20);wait_irq("CORR 1");st();for(int i=0;i<256;i++)data();
        wait_irq("CORR 2");x=st();need(x==(READY|DRQ|CORR),"CORR status "+hx(x));for(int i=0;i<256;i++)data();
        wait_irq("CORR 3");st();for(int i=0;i<256;i++)data();need(probe()==(READY|CORR),"CORR: transfer completes");cases++;
        // Verify with an error: SC holds the sectors not yet verified (ATA 9.19).
        chs(40,0,1,4);wr(7,0x40);wait_irq("VERIFY UNC");need(st()==(READY|ERR) && rd(1)==0x40,"VERIFY UNC");expect_task(40,0,3,2,"VERIFY: count not yet verified");cases++;
        // Write fault: DWF and ABRT, cleared when status is read (ATA 7.2.13).
        faults[base+20]=1;chs(40,0,21,1);wr(7,0x30);unsigned m=0;while(!(probe()&DRQ)){step();need(++m<10000,"wf DRQ");}
        for(int i=0;i<256;i++)dataw(i);wait_irq("write fault");x=alt();
        need(x==(READY|DWF|ERR) && rd(1)==4,"write fault: DWF with ABRT, status "+hx(x));need(st()==(READY|DWF|ERR),"write fault status read");
        need(alt()==(READY|ERR),"DWF reports the current state after the status read");cases++;
        // Read multiple with an uncorrectable sector inside the block (ATA 9.17).
        faults.clear();wr(2,4);wr(7,0xc6);wait_irq("SM4");st();faults[base+1]=1;chs(40,0,1,8);wr(7,0xc4);wait_irq("RM UNC");
        x=st();need(x==(READY|DRQ|ERR) && rd(1)==0x40,"READ MULTIPLE: error posted at the block");
        for(unsigned i=0;i<512;i++)need(data()==word(base+i/256,i%256),"READ MULTIPLE: block up to the sector in error");
        need(probe()==(READY|ERR),"READ MULTIPLE: stops after the block with the error");cases++;
        faults.clear();
        // Aborted commands (CP p.33-35): long forms, bits 3-2, NOP, vendor, DMA and alternate power codes.
        for(unsigned c:{0x00u,0x22u,0x23u,0x24u,0x2cu,0x32u,0x33u,0x38u,0x42u,0x51u,0x8fu,0x92u,0x94u,0x95u,0x98u,0x99u,
                        0xc0u,0xc7u,0xc8u,0xcau,0xe7u,0xe9u,0xeau,0xf1u,0xf2u,0xf5u,0xf6u,0xffu}){
            reqlog.clear();unsigned e=irq_edges;wr(6,0xa0);wr(7,c);wait_irq("abort "+hx(c));
            need(st()==(READY|ERR) && rd(1)==4 && irq_edges==e+1 && reqlog.empty(),"aborted command "+hx(c));
        }
        cases++;
        // Not ready: no image (CP p.55: no ready and seek complete).
        media=false;steps(2);need((st()&~ERR)==0,"no image: DRDY and DSC clear");chs(0,0,1,1);wr(7,0x20);wait_irq("not ready");
        need(st()==ERR && rd(1)==4,"not ready: read aborted");wr(7,0x90);wait_irq("diag not ready");need(rd(1)==1,"diagnostic without ready");
        wr(2,17);wr(6,0xa3);wr(7,0x91);wait_irq("init not ready");need(st()==0,"INIT without ready");media=true;steps(2);cases++;
    }
    void interrupts_and_drive1(){
        boot();
        // nIEN: INTRQ in high impedance, the interrupt stays pending (ATA 7.2.6).
        devctl(0x0a);wr(7,0x10);wait_busy_clear("recal nIEN");steps(10);need(!d.intrq && !d.intrq_enable,"nIEN=1: INTRQ floats");
        devctl(0x08);need(d.intrq,"nIEN=0: the pending interrupt drives INTRQ");
        need(alt()==READY && d.intrq,"alternate status does not acknowledge");st();need(!d.intrq,"status read clears INTRQ");cases++;
        // Command write negates INTRQ (ATA 6.3.10).
        wr(7,0x10);wait_irq("recal");unsigned e0=irq_edges;wr(7,0x10);wait_irq("recal 2");need(irq_edges==e0+1,"command write negates INTRQ");st();cases++;
        // Drive 1 absent (ATA 7.2.13 note 6, 6.3.13): status 00h, INTRQ not driven, commands not executed.
        wr(6,0xb0);need(st()==0 && alt()==0,"Drive 1 status 00h");need(!d.intrq_enable,"Drive 1 selected: INTRQ floats");
        unsigned e=irq_edges;reqlog.clear();wr(2,1);wr(3,1);wr(7,0x20);steps(200);
        need(irq_edges==e && reqlog.empty(),"command with DRV=1 not executed");
        need(io(1,0,0,false,0).fl,"Drive 1: data register floats");
        wr(6,0xa0);need(st()==READY,"back to Drive 0");
        wr(6,0xb0);wr(7,0x90);steps(1);need(probe()&BSY,"diagnostic with DRV=1 runs");wait_busy_clear("diag");
        need(rd(6)==0 && rd(1)==1 && rd(2)==1 && rd(3)==1 && cyl()==0,"diagnostic code 01h and initial registers");
        need(d.intrq,"diagnostic interrupts");need(st()==READY,"diagnostic status");cases++;
        // Register map (ATA 7.2 table 6, CP p.23): drive address, floating ports, IOCS16.
        chs(0x123,5,1,1);auto r=io(0,1,7,false,0);
        need((r.v&0x7f)==((~5&15)<<2|1<<1|0) + 0x40 && r.d7 && !r.fl,"drive address register "+hx(r.v));
        for(unsigned a=0;a<6;a++)need(io(0,1,a,false,0).fl,"control block "+std::to_string(a)+" floats");
        need(io(1,1,0,false,0).fl && io(0,0,0,false,0).fl,"invalid chip selects float");
        d.cs0=1;d.cs1=0;d.address=0;d.eval();need(!d.iocs16,"IOCS16 without DRQ");
        chs(0,0,1,1);wr(7,0x20);wait_irq("IOCS16");d.cs0=1;d.cs1=0;d.address=0;d.eval();need(d.iocs16,"IOCS16 with DRQ at the data register");
        d.address=1;d.eval();need(!d.iocs16,"IOCS16 only for the data register");st();for(int i=0;i<256;i++)data();
        d.address=0;d.eval();need(!d.iocs16,"IOCS16 after the block");cases++;
        // Writes during BSY are ignored (CP p.56).
        wr(6,0xa0);chs(0,0,1,1);latency=2000;wr(7,0x20);steps(5);need(probe()&BSY,"busy");wr(2,0x77);wr(4,0x66);
        wait_irq("busy read");latency=3;st();need(rd(2)==0 && rd(4)==0,"task file writes ignored while BSY");for(int i=0;i<256;i++)data();cases++;
    }
    void features_power_format(){
        boot();
        auto w=identify();need(w[132]==0x4000,"look-ahead on by default");
        wr(1,0x55);wr(7,0xef);wait_irq("SET FEATURES 55");need(st()==READY,"SET FEATURES 55h");w=identify();need(w[132]==0,"55h disables look-ahead");
        wr(1,0xaa);wr(7,0xef);wait_irq("SET FEATURES AA");need(st()==READY,"SET FEATURES AAh");w=identify();need(w[132]==0x4000,"AAh enables look-ahead");
        wr(1,0x03);wr(7,0xef);wait_irq("SET FEATURES 03");need(st()==(READY|ERR) && rd(1)==4,"SET FEATURES other values abort");cases++;
        // Power commands (CP p.48-50).
        wr(7,0xe5);wait_irq("CHECK");st();need(rd(2)==0xff,"CHECK POWER MODE idle FFh");
        wr(7,0xe0);wait_irq("STANDBY IMM");need(st()==READY,"standby: ready and seek complete");
        wr(7,0xe5);wait_irq("CHECK 2");st();need(rd(2)==0,"CHECK POWER MODE standby 00h");
        unsigned n=0;for(;n<150000;n++){step();need(!(d.status_probe&IDX),"no index pulses in standby");}
        chs(0,0,1,1);wr(7,0x20);wait_irq("read wakes");st();for(int i=0;i<256;i++)data();
        wr(7,0xe5);wait_irq("CHECK 3");st();need(rd(2)==0xff,"CHECK POWER MODE: a read leaves standby");
        // Auto power-down: SC in 5-second units, at least 12 (CP p.49).
        wr(2,1);wr(7,0xe3);wait_irq("IDLE timer");st();steps(11*80+40);wr(7,0xe5);wait_irq("CHECK 4");st();
        need(rd(2)==0xff,"auto power-down not before 12 units");
        steps(11*80+40);wr(7,0xe5);wait_irq("CHECK 5");st();need(rd(2)==0xff,"commands restart the auto power-down timer");
        steps(12*80+80);wr(7,0xe5);wait_irq("CHECK 6");st();need(rd(2)==0,"auto power-down after 12 units");
        wr(2,0);wr(7,0xe3);wait_irq("IDLE SC 0");st();steps(13*80*2);wr(7,0xe5);wait_irq("CHECK 7");st();need(rd(2)==0xff,"SC 0 disables auto power-down");cases++;
        // Sleep: interface inactive until a reset, then standby (CP p.7, p.50).
        wr(7,0xe6);wait_irq("SLEEP");st();unsigned e=irq_edges;wr(7,0x10);steps(50);need(irq_edges==e,"sleep ignores commands");
        devctl(0x0c);devctl(0x08);wait_busy_clear("wake");wr(7,0xe5);wait_irq("CHECK sleep");st();need(rd(2)==0,"SRST wakes from sleep into standby");cases++;
        // Index: once per revolution of 3400 RPM (CP p.5), while spinning.
        chs(0,0,1,1);wr(7,0x10);wait_irq("spin");st();
        unsigned long long first=0,second=0;bool was=false;n=0;
        while(!second){step();n++;need(n<400000,"index pulses");bool i=d.status_probe&IDX;if(i && !was){if(!first)first=clocks;else second=clocks;}was=i;}
        need(second-first==(8000000ull/170)*3,"index period "+std::to_string(second-first));cases++;
        // FORMAT TRACK: one logical track filled with zeroes (CP p.40-42).
        boot();chs(30,2,1,39);reqlog.clear();e=irq_edges;wr(7,0x50);n=0;while(!(probe()&DRQ)){step();need(++n<1000,"format DRQ");}
        need(irq_edges==e,"FORMAT: no INTRQ before the table");for(unsigned i=0;i<256;i++)dataw(i<39 ? ((i+1)<<8):0);
        wait_irq("FORMAT");need(st()==READY && reqlog.size()==39,"FORMAT: 39 sectors");
        for(unsigned s=0;s<39;s++){need(reqlog[s].second && reqlog[s].first==lba_of(30,2,1)+s,"FORMAT: LBA of the track");
            for(unsigned i=0;i<256;i++)need(word(lba_of(30,2,1)+s,i)==0,"FORMAT: zeroes");}
        chs(762,0,1,39);wr(7,0x50);n=0;while(!(probe()&DRQ)){step();need(++n<1000,"format DRQ 2");}
        for(unsigned i=0;i<256;i++)dataw(0);wait_irq("FORMAT out");need(st()==(READY|ERR) && rd(1)==0x10,"FORMAT beyond the last cylinder: IDNF");
        cases++;
    }
    void run_all(){
        power_and_reset();identify_words();reads_and_writes();geometry();multiple();errors();interrupts_and_drive1();features_power_format();
        std::cout<<"{\"passed\":true,\"cases\":"<<cases<<",\"cycles\":"<<clocks<<",\"interrupts\":"<<irq_edges<<",\"sectors_read\":"<<sectors_read
                 <<",\"sectors_written\":"<<sectors_written<<",\"checks\":"<<needs<<"}\n";
    }
};
int main(){try{Bench b;b.run_all();return 0;}catch(const std::exception&e){std::cerr<<e.what()<<'\n';return 2;}}
