// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// The time of the board in the clock chip: the first whole packet sets it,
// with and without a settings file, and no other one does. The packets are
// those of the MiSTer and MiST firmwares.
#define BATTERY_PLACE 3
#include "battery_file_board.hpp"
using Packet=std::array<uint8_t,8>;
constexpr Packet NOON{0x30,0x15,0x12,0x25,0x12,0x26,5,0x40}; // Friday 25 December 2026, 12:15:30
constexpr Packet LATER{0x31,0x47,0x18,0x09,0x03,0x31,0,0x40};
unsigned bcd(unsigned v){return (v>>4)*10+(v&15);}
struct TimeLab:Lab{
 unsigned worst_byte=0;
 // Both boards send a byte only when the one before was taken.
 void byte(unsigned i,unsigned v){d.mister=0;d.packet_valid=1;d.packet_index=i;d.packet_data=v;d.eval();unsigned g=0;while(!d.packet_ready&&++g<5000)cycle();
  need(g<5000,"the board is never left waiting");worst_byte=std::max(worst_byte,g);cycle();d.packet_valid=0;d.eval();}
 void packet(const Packet&p,unsigned gap=20){for(unsigned i=0;i<8;i++){byte(i,p[i]);run(gap);}}
 void mister(const Packet&p){d.mister=1;for(unsigned w=0;w<2;w++){uint32_t v=0;for(unsigned i=0;i<4;i++)v|=uint32_t(p[w*4+i])<<(8*i);d.mister_rtc[w]=v;}d.mister_rtc[2]^=1;d.eval();}
 // The clock shows the packet, or up to "late" seconds more.
 void shows(const Packet&p,const std::string&what,unsigned late=1){
  const unsigned now=(bcd(peek(4))*60+bcd(peek(2)))*60+bcd(peek(0)),sent=(bcd(p[2])*60+bcd(p[1]))*60+bcd(p[0]);
  need(now>=sent&&now<=sent+late,what+": time, "+std::to_string(now)+" for "+std::to_string(sent));
  need(peek(7)==p[3]&&peek(8)==p[4]&&peek(9)==p[5],what+": date");need(peek(6)==p[6]+1,what+": day of the week");}
 unsigned sum(){unsigned s=0;for(unsigned a=14;a<=20;a++)s+=peek(a);return s&255;}
 void century(const std::string&what,unsigned before,unsigned added){
  if(!d.century){need(peek(20)==before&&peek(21)==added,what+": bytes 20 and 21 belong to the machine");return;}
  need(peek(20)==0x20,what+": century");need(peek(21)==uint8_t(added+0x20-before),what+": sum with the new century");}
 void wait_done(const std::string&what){unsigned g=0;while(!d.time_done&&++g<400000)cycle();need(d.time_done,what+": the time is taken");run(200);}
};
int main(){try{
 File f=sample(9);f[PLACE*64+20]=0x19;f[511]=check_byte(f);
 const auto from_file=[&](TimeLab&l,const File&g,const char*what){for(unsigned a=1;a<64;a++)if(!(a==2||a==4||(a>=6&&a<=9)||a==12||a==13||(l.d.century&&(a==20||a==21))))
  need(l.peek(a)==g[PLACE*64+a],std::string(what)+": byte "+std::to_string(a)+" of the file");};
 {// Without the time of the board nothing changes.
  TimeLab l;l.factory();l.mount(f);l.settle();l.seconds(2);need(l.peek(4)==0x21&&l.peek(9)==0x87&&l.peek(20)==0x19,"no packet: the time of the file");need(!l.d.time_done,"no packet");}
 {// MiSTer: the file is mounted, the time is sent and then the card answers.
  TimeLab l;l.factory();l.miss=3000;l.mount(f);l.run(50);l.mister(NOON);l.settle();l.wait_done("MiSTer");l.shows(NOON,"MiSTer");from_file(l,f,"MiSTer");l.century("MiSTer",0x19,f[PLACE*64+21]);
  l.mister(LATER);l.seconds(3);l.shows(NOON,"MiSTer, a second time",5);need(l.card.writes==0,"the time of the board alone is not written to the card");}
 {// MiSTer without a file.
  TimeLab l;l.factory();const unsigned c=l.peek(20),s=l.peek(21);l.mister(NOON);l.wait_done("no file");l.shows(NOON,"no file");l.century("no file",c,s);
  for(unsigned a=14;a<64;a++)if(!(l.d.century&&(a==20||a==21)))need(l.peek(a)==l.nv[a],"no file: the factory values stay");
  need(l.peek(10)==0x26&&l.peek(11)==2,"no file: control registers");
  // The clock of the machine is its own from then on.
  l.wr(4,0x03);l.wr(9,0x85);for(unsigned n=0;n<3;n++){l.packet(LATER);l.second();}need(l.peek(4)==0x03&&l.peek(9)==0x85,"the machine sets another time and keeps it");}
 {// MiST: one packet a second, and the answers of the card come behind it in
  // the same queue: a byte must never wait for the file.
  for(unsigned n=0;n<140;n++){
   TimeLab l;l.factory();l.miss=30;l.mount(f);for(unsigned k=l.file_requests+n;l.file_requests<k&&l.d.busy;)l.cycle();
   l.d.media_ready=0;const bool open=l.open;l.open=false;l.worst_byte=0;
   for(unsigned i=0;i<8;i++){l.d.packet_valid=1;l.d.packet_index=i;l.d.packet_data=LATER[i];l.d.eval();unsigned g=0;while(!l.d.packet_ready&&++g<200){l.d.media_ready=0;l.cycle();}need(g<200,"a byte of the time waits for the file");l.d.media_ready=0;l.cycle();l.d.packet_valid=0;l.d.eval();}
   l.open=open;l.d.media_ready=!open&&!l.d.media_rsp_valid;l.d.eval();l.settle();l.run(300);
   if(l.d.time_done)continue; // it came after the load
   need(l.peek(4)==0x21&&l.peek(9)==0x87,"a packet during the load is dropped whole");
   l.packet(NOON);l.run(200);need(l.d.time_done,"the next packet");l.shows(NOON,"the next packet");from_file(l,f,"packet after the load");l.century("packet after the load",0x19,f[PLACE*64+21]);}
 }
 {// A file mounted between two bytes: no mixture of two packets.
  for(unsigned n=0;n<8;n++)for(unsigned gap:{0U,3U,40U,60000U}){
   TimeLab l;l.factory();for(unsigned i=0;i<8;i++){if(i==n)l.mount(f);l.byte(i,LATER[i]);l.run(gap);}l.settle();l.run(200);
   if(!l.d.time_done){l.packet(NOON);l.run(200);l.shows(NOON,"cut packet, then a whole one");}else l.shows(LATER,"packet before the file",gap>1000 ? 5:1); // the long gaps take seconds
   l.century("cut packet",0x19,f[PLACE*64+21]);from_file(l,f,"cut packet");}
 }
 {// A whole load between two bytes: the first bytes are under the clock of the file.
  for(unsigned n=1;n<7;n++){
   TimeLab l;l.factory();for(unsigned i=0;i<n;i++)l.byte(i,LATER[i]);l.mount(f);l.settle();l.run(200);for(unsigned i=n;i<8;i++)l.byte(i,LATER[i]);l.run(200);
   need(!l.d.time_done&&l.peek(4)==0x21&&l.peek(9)==0x87,"a load between two bytes drops their packet");
   l.packet(NOON);l.run(200);l.shows(NOON,"a load between two bytes, then a whole packet");from_file(l,f,"a load between two bytes");}
 }
 {// A byte that comes during a save is lost, and its packet with it.
  for(unsigned n=1;n<6;n++){
   // The save starts at the second update after a change; the packet starts just before it.
   TimeLab k;k.factory();k.mount(f);k.settle();k.second();k.wr(33,n);k.second();const unsigned base=k.file_requests;unsigned wait=0;while(!k.d.uip){k.cycle();wait++;}
   TimeLab m;m.factory();m.mount(f);m.settle();m.second();m.wr(33,n);m.second();m.run(wait-400);for(unsigned i=0;i<n;i++)m.byte(i,LATER[i]);
   need(!m.d.uip,"the first bytes come before the update");while(m.file_requests==base)m.cycle();
   m.byte(n,LATER[n]);m.run(20000);need(m.card.file_writes==1,"the save ends");for(unsigned i=n+1;i<8;i++)m.byte(i,LATER[i]);m.run(200);
   need(!m.d.time_done,"a byte lost during a save drops its packet");m.packet(NOON);m.run(200);m.shows(NOON,"a byte lost during a save, then a whole packet");}
 }
 {// The board stops in the middle of a packet and the next one starts during an update.
  TimeLab l;l.factory();for(unsigned i=0;i<4;i++)l.byte(i,LATER[i]);while(!l.d.uip)l.cycle();l.byte(0,NOON[0]);while(l.d.uip)l.cycle();l.run(20);for(unsigned i=1;i<8;i++)l.byte(i,NOON[i]);l.run(200);
  need(!l.d.time_done,"a packet without its first byte is dropped");l.packet(NOON);l.run(200);l.shows(NOON,"half a packet, then a whole one");}
 {// MiSTer sends the time while the core is still in its power on reset.
  TimeLab l;l.factory();l.d.reset=1;l.run(10);l.mister(NOON);l.run(10);l.d.reset=0;l.d.eval();l.wait_done("time during the power on reset");l.shows(NOON,"time during the power on reset");}
 {// Another file later: its settings, but not its time.
  TimeLab l;l.factory();l.packet(NOON);l.seconds(4);l.mount(f);l.settle();l.run(300);l.shows(NOON,"late file",6);from_file(l,f,"late file");l.century("late file",0x19,f[PLACE*64+21]);
  File g=sample(12);g[PLACE*64+20]=0x20;g[511]=check_byte(g);l.mount(g);l.settle();l.run(300);l.shows(NOON,"second late file",8);from_file(l,g,"second late file");need(l.peek(20)==0x20&&l.peek(21)==g[PLACE*64+21],"second late file: nothing to correct");
  l.seconds(3);need(l.card.writes==0,"late files are not written");}
 {// At the end of a year, sent at every moment around the update.
  constexpr Packet LAST{0x59,0x59,0x23,0x31,0x12,0x26,4,0x40};
  // The slow part of the second: the chip announces the update 320 clocks
  // before, more than a packet lasts.
  auto near_end=[](TimeLab&l){l.factory();l.tick_every=1;l.second();while(l.d.phase<32680)l.cycle();l.tick_every=40;};
  unsigned rise=0,fall;{TimeLab l;near_end(l);while(!l.d.uip){l.cycle();rise++;}fall=rise;while(l.d.uip){l.cycle();fall++;}}need(rise>300&&fall>rise+300,"room before and in the update");
  unsigned before=0,after=0,dropped=0;const unsigned first=rise-260,step=(fall+90-first)/240+1;
  for(unsigned n=0;n<240;n++){
   TimeLab l;near_end(l);const unsigned at=first+n*step;l.run(at);const uint8_t day=l.peek(7),year=l.peek(9);l.packet(LAST,n%7);
   if(!l.d.time_done){ // it came during the update: nothing of it is used, and the next one is
    dropped++;while(l.d.uip)l.cycle();l.run(20);need(l.peek(7)==day&&l.peek(9)==year,"end of the year: a dropped packet leaves the clock alone");
    l.packet(NOON);l.run(100);need(l.d.time_done,"end of the year: the next packet");l.shows(NOON,"end of the year: the next packet");continue;}
   (at<rise ? before:after)++;while(!l.d.uip)l.cycle();while(l.d.uip)l.cycle();l.run(20);
   need(l.peek(0)==0&&l.peek(2)==0&&l.peek(4)==0&&l.peek(7)==1&&l.peek(8)==1&&l.peek(9)==0x27&&l.peek(6)==6,"end of the year: all of the next one");}
  need(before>10&&after>10&&dropped>10,"end of the year: before, during and after the update, "+std::to_string(before)+" "+std::to_string(dropped)+" "+std::to_string(after));
 }
 {// The machine reads and writes its own bytes meanwhile.
  for(unsigned n=0;n<200;n++){
   TimeLab l;l.factory();l.d.mister=1;unsigned idx=22+n%40;l.io(true,0,idx);l.run(n%23);l.mister(NOON);
   for(unsigned k=0;k<40;k++){if(l.rng()%3==0){idx=22+l.rng()%40;l.io(true,0,idx);}else need(l.io(false,1)==unsigned(l.nv[idx]),"the machine reads its own index");}
   l.wait_done("busy machine");l.shows(NOON,"busy machine");need(l.worst_wait<16,"a short wait: "+std::to_string(l.worst_wait));}
 }
 {// Days of the week.
  for(unsigned w=0;w<7;w++){TimeLab l;l.factory();Packet p=NOON;p[6]=w;l.packet(p);l.run(100);l.shows(p,"day "+std::to_string(w));}
 }
 std::cout<<"{\"passed\":true,\"property_checks\":"<<checks<<"}\n";return 0;
}catch(const std::exception&e){std::cerr<<e.what()<<'\n';return 2;}}
