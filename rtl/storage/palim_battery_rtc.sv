// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// Keeps the 64 bytes of a 146818 clock chip in a 512-byte file, as the
// batteries of the machine did. It sits between the machine's bus and the
// guest port of the chip and uses that port as the CPU does: index, data and
// then the machine's own index again, so the chip needs no other port.
//
// File: the byte of register n at 64*PLACE+n and a check byte at 511. Another
// PLACE for each machine makes the file of one invalid for the others, and so
// is a file of zeros. The other bytes are kept as they are.
//
// Load, on the pulse "load" (a file was mounted): the file is read and checked,
// and only then copied to the chip. A bad or missing file leaves the chip as
// it is. The core holds the CPU in reset while "busy".
// Save: the machine wrote a register that is not in STAMP and one whole second
// of the clock has gone by without another such write. It starts when the clock
// has just advanced, so the date and time are read between two updates. With
// the clock stopped (divider or SET bit) nothing is saved until it runs.
// STAMP marks what the machine writes by itself while it runs: registers A to
// D, and here the "last used" date and time that the Amstrad BIOSes copy to
// bytes 14-19 every 14 seconds. They are saved with the rest.
// The clock goes on from the time that was saved: no time passes in the file.
//
// BOARD_TIME: the first whole time packet of the board after power on sets the
// clock, and the later ones are ignored. From then on a file that is loaded
// does not set it. The module never makes the board wait for the file: a byte
// that comes at a bad moment is dropped with the rest of its packet, so the
// board has to repeat the packet until time_done. The chip has to be in BCD
// and 24-hour mode, as the Amstrad BIOSes leave it.
// CENTURY: byte 20 is the century and byte 21 the sum of bytes 14 to 20, as in
// the PC2086. The century of the board's time is 20.
module palim_battery_rtc #(
 parameter bit [2:0] PLACE=0, // 0 to 6
 parameter bit [63:0] STAMP=64'h00000000_000ffc00,
 parameter bit BOARD_TIME=0,CENTURY=0
)(
 input wire clk,reset, // reset: power on only
 input wire load,present,update, // update: the UIP output of the chip
 output wire busy,
 // Machine side
 input wire guest_valid,output wire guest_ready,input wire guest_write,guest_address,input wire [7:0] guest_wdata,
 output wire guest_rsp_valid,input wire guest_rsp_ready,
 // Guest port of the chip; its read data goes to both. It must hold ready low
 // while a response waits.
 output wire rtc_valid,input wire rtc_ready,output wire rtc_write,rtc_address,output wire [7:0] rtc_wdata,
 input wire rtc_rsp_valid,output wire rtc_rsp_ready,input wire [7:0] rtc_rdata,
 // Bytes of sector 0 of the file. The write at 511 has to reach the card.
 output wire file_valid,input wire file_ready,output wire file_write,output wire [8:0] file_offset,output wire [7:0] file_wdata,
 input wire file_rsp_valid,input wire [7:0] file_rdata,input wire file_error,
 // Time of the board in BCD, one byte at a time: seconds, minutes, hours, day,
 // month, year, day of the week from 0 for Sunday; byte 7 is not used.
 input wire time_valid,output wire time_ready,input wire [2:0] time_index,input wire [7:0] time_data,output wire time_done
);
 localparam [2:0] IDLE=0,INDEX=1,DATA=2,BACK=3,FILE=4,REPLY=5,CHECK=6;
 // Save: COPY, SUM, TAIL. Load: SUM, TAIL, RESTORE.
 localparam [1:0] COPY=0,SUM=1,TAIL=2,RESTORE=3;
 reg [2:0] state;reg [1:0] pass;reg saving,mine,load_pending,changed,quiet,old_update;
 reg [5:0] step,index;reg [7:0] data;
 // From 63 down to 0: the first byte waits for the sector, and those of the
 // clock are then read together. The step after 0 gives 63 again, and 511.
 wire [5:0] address=~step;
 wire last=&step;
 wire renew=load || load_pending;
 wire tick=old_update && !update;
 assign busy=renew || (state!=IDLE && !saving);

 wire answer=rtc_rsp_valid && mine;
 // Time of the board: one register for each byte. The first one waits for a
 // clock that is not about to advance, so the packet goes between two updates.
 reg set,whole,timed,fix,century;
 wire time_byte=BOARD_TIME && time_valid && !timed && time_index!=7;
 wire time_start=time_byte && !set && !century && state==IDLE && !renew && (time_index==0 ? !update:whole);
 assign time_done=timed;
 assign time_ready=set ? state==BACK && answer:!time_start;
 wire [3:0] time_register=time_index==6 ? 4'd6:time_index>=3 ? {1'b0,time_index}+4'd4:{time_index,1'b0};
 // A file does not set a clock that has the time of the board.
 wire of_clock=address[5:4]==0 && (address[3] ? address[2:1]==0:!address[0] || &address[2:1]);
 wire keep=BOARD_TIME && timed && !saving && !set && !century && of_clock;

 // The machine waits only from the index to its own index again.
 wire own=state==DATA || state==BACK || (state==INDEX && !guest_valid);
 assign rtc_valid=own || guest_valid;
 assign rtc_write=own ? state!=DATA || !(saving || keep || (century && !step[1])):guest_write;
 assign rtc_address=own ? state==DATA:guest_address;
 // Reading register C would clear its flags: D is read in its place.
 wire [5:0] target=century ? {5'b01010,step[1]^step[0]}:set ? {2'b0,time_register}:{address[5:1],address[0] || address==12};
 assign rtc_wdata=!own ? guest_wdata:state==DATA ? data:state==BACK ? {2'b0,index}:{2'b0,target};
 assign guest_ready=rtc_ready && !own;
 assign guest_rsp_valid=rtc_rsp_valid && !mine;
 assign rtc_rsp_ready=mine || guest_rsp_ready;
 wire guest_store=guest_valid && guest_ready && guest_write;
 // During a save every write counts, or the file could hold half a stamp.
 wire change=guest_store && guest_address && (!STAMP[index] || saving);

 assign file_valid=state==FILE && !renew;
 assign file_write=saving && pass!=SUM;
 assign file_offset={pass==TAIL ? 3'd7:PLACE,address};
 assign file_wdata=data;

 always @(posedge clk)begin
  if(reset)begin
   set<=0;whole<=0;timed<=0;fix<=0;century<=0;
   state<=IDLE;pass<=COPY;saving<=0;mine<=0;load_pending<=0;changed<=0;quiet<=0;old_update<=0;
   step<=0;index<=0;data<=0;
  end else begin
   old_update<=update;
   if(rtc_valid && rtc_ready)mine<=own;
   if(guest_store && !guest_address)index<=guest_wdata[5:0];
   if(load)load_pending<=1;
   if(tick)quiet<=changed;
   if(time_byte && !set && !time_start)whole<=0;
   case(state)
    IDLE:begin
     step<=0;data<=0;saving<=0;
     // The clock of the file goes over the bytes of a packet that was cut.
     if(renew)begin load_pending<=0;whole<=0;pass<=SUM;state<=FILE;end
     else if(CENTURY && fix)begin fix<=0;century<=1;data<=8'h20;state<=INDEX;end
     else if(time_start)begin set<=1;data<=time_index==6 ? {5'b0,time_data[2:0]+3'd1}:time_data;state<=INDEX;end
     else if(present && changed && quiet && tick)begin saving<=1;changed<=0;quiet<=0;pass<=COPY;state<=INDEX;end
    end
    INDEX:if(answer)state<=DATA;
    DATA:if(answer)begin
     if(saving)data<=rtc_rdata;
     // The new sum is the old one, less the old century and plus the new one.
     else if(century && !step[1])data<=step[0] ? data+rtc_rdata:data-rtc_rdata;
     state<=BACK;
    end
    BACK:if(answer)begin
     if(saving)state<=FILE;
     else if(century)begin
      step<=step+1'b1;state<=INDEX;
      if(step[1])data<=8'h20;
      if(&step[1:0])begin century<=0;state<=IDLE;end
     end else if(set)begin
      set<=0;whole<=1;state<=IDLE;
      if(time_index==6)begin timed<=1;fix<=1;end
     end else begin step<=step+1'b1;state<=last ? IDLE:FILE;if(last)begin changed<=0;fix<=timed;end end
    end
    // Another file was mounted: nothing more for the previous one.
    FILE:if(renew)state<=IDLE;else if(file_ready)state<=REPLY;
    REPLY:if(file_rsp_valid)begin
     if(pass!=RESTORE && pass!=TAIL)step<=step+1'b1;
     case(pass)
      COPY:begin data<=0;state<=INDEX;if(last)begin pass<=SUM;state<=FILE;end end
      // One less for each byte: zeros do not add up.
      SUM:begin data<=data-file_rdata-8'd1;state<=FILE;if(last)pass<=TAIL;end
      TAIL:begin data<=data-file_rdata-8'd1;state<=saving ? IDLE:CHECK;end
      RESTORE:begin data<=file_rdata;state<=INDEX;end
     endcase
     if(file_error)state<=IDLE;
    end
    default:begin pass<=RESTORE;state<=&data ? FILE:IDLE;end // CHECK
   endcase
   if(change)begin changed<=1;quiet<=0;end
  end
 end
endmodule
