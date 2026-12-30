// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// The settings of a clock chip in a file: load, save, and what must not
// happen to the machine or to the card.
#include "battery_file_board.hpp"
int main(){try{
 std::mt19937 at(5);
 File saved;
 {// Files that must not be used leave the factory values; nothing is written.
  Lab l;l.factory();std::array<uint8_t,64> before;auto snap=[&]{for(unsigned a=14;a<64;a++)before[a]=l.peek(a);};
  auto same=[&](const char*w){for(unsigned a=14;a<64;a++)need(l.peek(a)==before[a],w);need(l.peek(8)==1&&l.peek(9)==0,w);need(l.card.writes==0,"a rejected file is not written by the load");};
  snap();need(!l.d.busy,"nothing to load without a file");l.seconds(4);same("no file: factory values");need(l.file_requests==0,"no file: no request");
  l.mount(zero());l.settle();same("blank file: factory values");
  File f=sample(3);f[511]^=1;l.mount(f);l.settle();same("bad check byte: factory values");
  f=sample(3);f[PLACE*64+30]^=0x40;l.mount(f);l.settle();same("bad data byte: factory values");
  l.mount(sample(3,1));l.settle();same("file of another machine: factory values");
  f.fill(0xff);l.mount(f);l.settle();same("file of ones: factory values");
  for(unsigned n:{0U,1U,30U,63U,64U}){l.mount(sample(3));for(unsigned k=l.file_requests+n;l.file_requests<k;)l.cycle();l.fail_next=true;l.settle();same("read error before the check: factory values");}
 }
 {// Load: busy from the mount to the last byte, and every byte.
  Lab l;l.factory();File f=sample(4);l.d.load=1;l.d.eval();need(l.d.busy,"busy in the clock of the mount");l.d.load=0;l.d.eval();
  l.mount(f);unsigned n=l.busy_seen;uint64_t t=l.now;l.settle();need(l.busy_seen-n==l.now-t,"busy without a gap until the end");
  for(unsigned a=14;a<64;a++)need(l.peek(a)==f[PLACE*64+a],"restored byte "+std::to_string(a));
  need(l.peek(0)==0x15||l.peek(0)==0x16,"restored seconds");for(unsigned a:{1U,2U,3U,4U,5U,6U,7U,8U,9U,10U,11U})need(l.peek(a)==f[PLACE*64+a],"restored clock register "+std::to_string(a));
  l.seconds(5);need(l.card.writes==0,"a load does not cause a save");need(l.peek(2)==0x42&&l.peek(0)!=0x15,"the clock goes on from the saved time");
  need(!l.d.irq,"no interrupt from a load");
 }
 {// Save: one write to the card, after a whole quiet second.
  Lab l;l.factory();l.mount(zero());l.settle();l.second();l.wr(35,0x5a);l.wr(20,0x33);uint64_t t=l.now;
  l.seconds(1);need(l.file_requests==65,"no save before a whole second");l.run(2000);need(l.file_requests==65,"still quiet");l.wr(36,7);
  l.second();l.run(2000);need(l.file_requests==65,"another change starts the wait again");l.second();l.run(20000);
  need(l.card.file_writes==1,"one write to the card for the change");need(l.now-t>32768U*4,"later than one second");l.match("save");
  need(l.file()[PLACE*64+7]==1&&l.file()[PLACE*64+10]==0x26&&l.file()[PLACE*64+11]==2,"clock registers in the file");
  for(unsigned i=0;i<511;i++)if(i<PLACE*64||i>=PLACE*64+64)need(l.file()[i]==0,"the rest of the file is kept");
  l.seconds(30);need(l.card.file_writes==1&&l.file_requests==65+129,"nothing more is written without a change");
  l.d.system_reset=1;l.cycle();l.d.system_reset=0;l.seconds(3);need(l.card.file_writes==1&&l.peek(35)==0x5a,"a reset of the machine changes nothing");
  saved=l.file();
 }
 {// Reload: a core that starts again finds the saved settings.
  Lab l;l.factory();need(l.peek(35)!=0x5a,"factory value first");l.mount(saved);l.settle();
  for(unsigned a=14;a<64;a++)need(l.peek(a)==saved[PLACE*64+a],"settings after a reload");
  need(l.rd(35)==0x5a&&l.rd(20)==0x33&&l.rd(36)==7,"the machine reads them");
 }
 {// The date and the time are settings too.
  Lab l;l.factory();l.mount(zero());l.settle();l.wr(9,0x87);l.seconds(2);l.run(20000);need(l.card.file_writes==1&&l.file()[PLACE*64+9]==0x87,"a new date is saved");
 }
 {// What the machine writes by itself does not reach the card.
  Lab l;l.factory();l.mount(zero());l.settle();
  for(unsigned n=0;n<12;n++){for(unsigned a=14;a<20;a++)l.wr(a,(n*5+a)&255);l.io(true,0,10);l.io(true,1,0x26);l.io(true,0,11);l.io(true,1,n&1?0x42:2);l.rd(12);l.seconds(3);}
  l.run(20000);need(l.card.writes==0,"stamps and control registers alone are not saved");
  l.wr(40,1);l.seconds(2);l.run(20000);l.match("stamps go with the next save");
 }
 {// A stamp written during a save: the last file is whole.
  unsigned again=0;
  for(unsigned n=0;n<60;n++){
   Lab l;l.factory();l.mount(zero());l.settle();l.miss=n%2?300:20;l.wr(50,n);l.seconds(2);unsigned base=l.file_requests;
   while(l.file_requests<base+1+n*2)l.cycle();
   if(l.card.file_writes==0){for(unsigned a=14;a<20;a++){l.wr(a,0x40+n+a);l.run(n);}again++;}
   l.seconds(3);l.run(20000);l.match("stamp during a save");need(l.card.file_writes<=2,"one more save at most");
  }
  need(again>50,"stamps were written during the saves");
 }
 {// The machine works during the saves: its index, its data and its flags.
  Lab l;l.factory();l.mount(zero());l.settle();l.miss=40;unsigned idx=0,ops=0;l.io(true,0,0);l.worst_wait=0;
  for(unsigned n=0;n<400000;n++){
   unsigned r=l.rng()%16;
   if(r<5){idx=14+l.rng()%50;l.io(true,0,idx|(l.rng()&0xc0));}
   else if(r<9){if(idx>=14)need(l.io(false,1,0,l.rng()%3)==unsigned(l.nv[idx]),"the machine reads its own index");}
   else if(r==9&&l.rng()%8==0){if(idx>=14&&(idx<20||n%40000<5000)){unsigned v=l.rng()&255;l.io(true,1,v);l.nv[idx]=v;}}
   else l.run(l.rng()%60);
   ops++;
  }
  need(l.card.file_writes>5,"saves took place among the accesses: "+std::to_string(l.card.file_writes));need(l.worst_wait<16,"a short wait: "+std::to_string(l.worst_wait));
  l.wr(40,1);l.seconds(3);l.run(20000);l.match("after random accesses");
 }
 {// A save does not read register C: the flags stay for the machine.
  Lab l;l.factory();l.mount(zero());l.settle();l.wr(33,9);l.seconds(2);l.run(20000);need(l.card.file_writes==1,"saved");
  l.io(true,0,12);unsigned c=l.io(false,1);need((c&0x10)!=0,"the update flag waits for the machine");
 }
 {// Another file during a save: nothing of the old session reaches it.
  for(unsigned n=0;n<130;n++){
   Lab l;l.factory();l.mount(zero());l.settle();l.miss=30;l.wr(50,0x99);l.seconds(2);unsigned base=l.file_requests;while(l.file_requests<base+n&&l.card.file_writes==0)l.cycle();
   l.run(at()%12);File f=sample(20+n);l.mount(f);l.settle();
   for(unsigned a=14;a<64;a++)need(l.peek(a)==f[PLACE*64+a],"the new file is loaded");
   l.seconds(3);need(l.file()==f,"the new file is not touched");
  }
 }
 {// Another file during a load.
  for(unsigned n=0;n<130;n++){
   Lab l;l.factory();l.miss=30;l.mount(sample(7));while(l.file_requests<n&&l.d.busy)l.cycle();l.run(at()%12);
   File f=sample(200+n);l.mount(f);l.settle();for(unsigned a=14;a<64;a++)need(l.peek(a)==f[PLACE*64+a],"the last file mounted wins");
  }
 }
 {// Errors of the card and an eject end the save; the next change is saved.
  Lab l;l.factory();l.mount(zero());l.settle();l.wr(33,1);l.seconds(2);l.fail_next=true;l.run(20000);need(l.card.file_writes==0,"failed save");
  l.seconds(4);need(l.card.file_writes==0,"no retry without a change");l.wr(33,2);l.seconds(2);l.run(20000);need(l.card.file_writes==1,"next save");l.match("after an error");
  l.eject();l.wr(33,3);l.seconds(4);unsigned r=l.file_requests;need(l.card.file_writes==1,"no file, no save");l.mount(zero());l.settle();need(l.peek(33)==3,"a blank file keeps the session");
  l.seconds(2);l.run(20000);need(l.file_requests>r&&l.card.file_writes==2,"the waiting change goes to the new file");l.match("late file");
 }
 {// Clock stopped: nothing until it runs again.
  Lab l;l.factory();l.mount(zero());l.settle();l.io(true,0,11);l.io(true,1,0x82);l.wr(33,1);l.run(600000);need(l.card.writes==0,"no save with the clock stopped");
  l.io(true,0,11);l.io(true,1,2);l.seconds(2);l.run(20000);need(l.card.file_writes==1,"saved when the clock runs");
 }
 {// Disk traffic with saves in between: every byte goes to its own side.
  Lab l;l.factory();for(unsigned u=0;u<3;u++)l.card.in[u]=true;l.mount(zero());l.settle();l.miss=25;std::map<unsigned,uint8_t> model;unsigned ops=0;uint64_t end=l.now+32768ULL*4*14;unsigned n=0;
  while(l.now<end){
   if(++n%12000==0)l.wr(22+l.rng()%40,l.rng()&255);
   unsigned u=l.rng()%3,s=l.rng()%3,o=l.rng()%512,v=l.rng()&255,k=u<<20|s<<10|o;bool w=l.rng()%3==0;
   l.d.disk_valid=1;l.d.disk_write=w;l.d.disk_unit=u;l.d.disk_lba=s;l.d.disk_offset=o;l.d.disk_wdata=v;l.d.disk_rsp_ready=0;l.d.eval();
   unsigned g=0;while(!l.d.disk_ready&&++g<100000)l.cycle();need(g<100000,"the disk is served");l.cycle();l.d.disk_valid=0;l.d.eval();
   g=0;while(!l.d.disk_rsp_valid&&++g<100000)l.cycle();need(g<100000,"the disk gets its response");for(unsigned q=l.rng()%4;q--;){l.cycle();need(l.d.disk_rsp_valid,"held disk response");}
   need(!l.d.media_error,"no disk error");if(w)model[k]=v;else need(l.d.media_rdata==(model.count(k)?model[k]:0),"disk data");
   l.d.disk_rsp_ready=1;l.d.eval();l.cycle();ops++;l.run(l.rng()%8);
  }
  need(l.card.file_writes>=1&&ops>10000,"saves among the disk traffic");l.seconds(3);l.run(20000);l.match("after disk traffic");
 }
 std::cout<<"{\"passed\":true,\"property_checks\":"<<checks<<"}\n";return 0;
}catch(const std::exception&e){std::cerr<<e.what()<<'\n';return 2;}}
