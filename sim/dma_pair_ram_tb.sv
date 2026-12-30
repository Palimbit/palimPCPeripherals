// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
`timescale 1ns/1ps
// palim_at_dma with COMPACT=1 under random traffic. +free=0: the processor
// only accesses the ports while it has the bus, and a second pair given as
// `REFERENCE (the pair with a block RAM for each controller and for the pages)
// must give the same outputs in every clock. +free=1: accesses at any time;
// every page register read must give what was written, and every transfer
// must carry the page of its channel and the current address of its
// controller's registers; after it the count is one less or the base count
// and the address one more or less or the base address. In both the block
// must hold what each controller wrote.
// +cycles, +seed.
module dma_pair_ram_tb;
 reg clk=0,reset=1;always #5 clk=!clk;
 integer seed,cycles,free;
 reg tick=0,io_valid=0,io_write=0,rsp_ready=1,eop_n=1,grant=0,t_ready=0,t_rsp=0,t_err=0;
 reg [9:0] io_address=0;reg [7:0] io_wdata=0,dreq=0;
 wire io_ready,io_rv,io_err,hrq,tv,word,rr,busy,tc,fault;wire [7:0] rd,dack,mask;wire [15:0] cmd;
 wire [23:0] ta;wire [2:0] tch;wire [1:0] tty;wire [31:0] transfers,ops;
 palim_at_dma #(.COMPACT(1)) dut(.clk(clk),.reset(reset),.abort(1'b0),.tick(tick),
  .io_valid(io_valid),.io_ready(io_ready),.io_write(io_write),.io_address(io_address),.io_wdata(io_wdata),
  .io_rsp_valid(io_rv),.io_rsp_ready(rsp_ready),.io_rdata(rd),.io_error(io_err),
  .dreq(dreq),.eop_n(eop_n),.hrq(hrq),.grant(grant),.transfer_valid(tv),.transfer_ready(t_ready),
  .transfer_address(ta),.transfer_word(word),.transfer_channel(tch),.transfer_type(tty),
  .transfer_rsp_valid(t_rsp),.transfer_rsp_ready(rr),.transfer_error(t_err),.busy(busy),.dack_n(dack),.tc_pulse(tc),
  .fault(fault),.transfers(transfers),.io_operations(ops),.refresh_page(),.address_probe(),.count_probe(),.page_probe(),
  .mask_probe(mask),.command_probe(cmd));
`ifdef REFERENCE
 wire [88:0] mine={io_ready,io_rv,io_err,hrq,tv,word,rr,busy,tc,fault,rd,dack,mask,cmd,ta,tch,tty,transfers[9:0]};
 wire r_io_ready,r_io_rv,r_io_err,r_hrq,r_tv,r_word,r_rr,r_busy,r_tc,r_fault;wire [7:0] r_rd,r_dack,r_mask;wire [15:0] r_cmd;
 wire [23:0] r_ta;wire [2:0] r_tch;wire [1:0] r_tty;wire [31:0] r_transfers;
 `REFERENCE #(.COMPACT(1)) reference(.clk(clk),.reset(reset),.abort(1'b0),.tick(tick),
  .io_valid(io_valid),.io_ready(r_io_ready),.io_write(io_write),.io_address(io_address),.io_wdata(io_wdata),
  .io_rsp_valid(r_io_rv),.io_rsp_ready(rsp_ready),.io_rdata(r_rd),.io_error(r_io_err),
  .dreq(dreq),.eop_n(eop_n),.hrq(r_hrq),.grant(grant),.transfer_valid(r_tv),.transfer_ready(t_ready),
  .transfer_address(r_ta),.transfer_word(r_word),.transfer_channel(r_tch),.transfer_type(r_tty),
  .transfer_rsp_valid(t_rsp),.transfer_rsp_ready(r_rr),.transfer_error(t_err),.busy(r_busy),.dack_n(r_dack),.tc_pulse(r_tc),
  .fault(r_fault),.transfers(r_transfers),.io_operations(),.refresh_page(),.address_probe(),.count_probe(),.page_probe(),
  .mask_probe(r_mask),.command_probe(r_cmd));
 // The address of a transfer is only looked at while it is offered, and
 // io_ready during an access.
 wire [88:0] theirs={r_io_ready,r_io_rv,r_io_err,r_hrq,r_tv,r_word,r_rr,r_busy,r_tc,r_fault,r_rd,r_dack,r_mask,r_cmd,
  r_ta,r_tch,r_tty,r_transfers[9:0]};
 wire [88:0] care={io_valid,9'h1ff,8'hff,8'hff,8'hff,16'hffff,{24{tv}},{3{tv}},{2{tv}},10'h3ff};
`endif
 reg first=1;reg [9:0] adr;reg [7:0] pages[0:15];reg [3:0] page_at;reg page_w,page_wait=0;reg [7:0] page_d;
 integer waited=0,i,lat=0,hold=0,gdelay=0,page_reads=0,moved=0,collisions=0,n=0;
 wire [3:0] want={tch[2],tch[1:0]==0 ? 3'd7:tch[1:0]==1 ? 3'd3:tch[1:0]==2 ? 3'd1:3'd2};
 // The words of the controllers, as each one writes them.
 integer last_moved=0;always @(posedge clk)if(tv&&t_ready)last_moved<=n;
 reg expect1=0,expect2=0;reg [7:0] byte1,byte2;
 reg [15:0] shadow[0:31];reg [15:0] was_a,was_c,now_a,now_c;reg [4:0] moved_at,now_at;integer since=99;
 wire [4:0] at1={1'b0,dut.compact.a1},at2={1'b1,dut.compact.a2};
 wire [4:0] current={tch[2],2'b00,tch[1:0]};
 function integer r(input integer m);begin r=$urandom(seed)%m;end endfunction
 initial begin
  if(!$value$plusargs("seed=%d",seed))seed=1;
  if(!$value$plusargs("cycles=%d",cycles))cycles=400000;
  if(!$value$plusargs("free=%d",free))free=0;
  for(i=0;i<16;i=i+1)pages[i]=0;
  for(i=0;i<32;i=i+1)shadow[i]=0;
  repeat(8)@(posedge clk);reset<=0;
 end
 always @(posedge clk)if(!reset)begin
  n<=n+1;
  tick<=n%8==0;
  // The bus: granted some clocks after the request, taken back after it.
  // With +free=0 an access under way is finished before the bus is given.
  if(hrq!=grant&&(free!=0||!hrq||(!io_valid&&!io_rv&&!page_wait)))begin if(gdelay==0)begin grant<=hrq;gdelay<=1+r(6);end else gdelay<=gdelay-1;end
  if(r(40)==0)dreq<=dreq^(8'd1<<r(8));
  if(r(3000)==0)dreq<=0;
  eop_n<=r(900)!=0;
  rsp_ready<=r(4)!=0;
  t_ready<=r(3)!=0;
  if(dut.compact.w1[0])shadow[at1][7:0]<=dut.compact.d1[7:0];
  if(dut.compact.w1[1])shadow[at1][15:8]<=dut.compact.d1[15:8];
  if(dut.compact.w2[0])shadow[at2][7:0]<=dut.compact.d2[7:0];
  if(dut.compact.w2[1])shadow[at2][15:8]<=dut.compact.d2[15:8];
  for(i=0;i<32;i=i+1)if({dut.compact.words.cells[i][1][7:0],dut.compact.words.cells[i][0][7:0]}!==shadow[i])begin
   $display("FAIL word %0d of the block: %h, written %h, clock %0d",i,{dut.compact.words.cells[i][1][7:0],dut.compact.words.cells[i][0][7:0]},shadow[i],n);$fatal(1);end
  // No port reads a word in the clock in which the other one writes it.
  if(dut.compact.words.a_address==dut.compact.words.b_address&&(dut.compact.words.a_write!=0||dut.compact.words.b_write!=0))begin
   $display("FAIL both ports at word %0d with a write, clock %0d",dut.compact.words.a_address,n);$fatal(1);end
  // A register read gives the byte of the word that the flip-flop points to.
  expect1<=dut.compact.dma1.io_valid&&dut.compact.dma1.io_ready&&!io_write&&dut.compact.dma1.io_word;
  expect2<=dut.compact.dma2.io_valid&&dut.compact.dma2.io_ready&&!io_write&&dut.compact.dma2.io_word;
  byte1<=dut.compact.dma1.high_byte ? shadow[{2'b00,io_address[0],io_address[2:1]}][15:8]:shadow[{2'b00,io_address[0],io_address[2:1]}][7:0];
  byte2<=dut.compact.dma2.high_byte ? shadow[{2'b10,io_address[1],io_address[3:2]}][15:8]:shadow[{2'b10,io_address[1],io_address[3:2]}][7:0];
  if((expect1&&rd!==byte1)||(expect2&&rd!==byte2))begin
   $display("FAIL register read: %h, register %h, clock %0d",rd,expect1 ? byte1:byte2,n);$fatal(1);end
  if(tv&&t_ready&&(word ? ta[16:1]:ta[15:0])!==shadow[current])begin
   $display("FAIL address of channel %0d: %h, register %h, clock %0d",tch,ta,shadow[current],n);$fatal(1);end
  if(t_rsp&&rr&&!t_err)begin since<=0;moved_at<=now_at;was_a<=now_a;was_c<=now_c;end else if(since<99)since<=since+1;
  if(tv&&t_ready)begin now_at<=current;now_a<=shadow[current];now_c<=shadow[current|5'd4];end
  if(since==5&&free!=0&&!io_valid&&!io_rv&&!((shadow[moved_at|5'd4]===was_c-16'd1||shadow[moved_at|5'd4]===shadow[moved_at|5'd12])&&
    (shadow[moved_at]===was_a+16'd1||shadow[moved_at]===was_a-16'd1||shadow[moved_at]===shadow[moved_at|5'd8])))begin
   $display("FAIL registers after a transfer of word %0d: address %h from %h, count %h from %h, clock %0d",moved_at,shadow[moved_at],was_a,shadow[moved_at|5'd4],was_c,n);$fatal(1);end
  if(tv&&t_ready)begin lat<=2+r(6);t_err<=0;
   if(free!=0&&ta[23:16]!=(word ? {pages[want][7:1],ta[16]}:pages[want]))begin
    $display("FAIL page of channel %0d: %h, register %h, clock %0d",tch,ta[23:16],pages[want],n);$fatal(1);end
   moved<=moved+1;
  end
  else if(lat>1)begin lat<=lat-1;if(lat==2)begin t_rsp<=1;t_err<=r(300)==0;end end
  if(t_rsp&&rr)begin t_rsp<=0;lat<=0;end
  // The processor.
  // An access that a stopped controller does not take is given up.
  waited<=io_valid&&!io_ready ? waited+1:0;
  if(io_valid&&!io_ready&&waited>300)io_valid<=0;
  else if(io_valid&&io_ready)begin
   io_valid<=0;
   if(io_address[9:5]==5'h04)begin
 page_wait<=1;page_at<=io_address[3:0];page_w<=io_write;page_d<=io_wdata;if(io_write)pages[io_address[3:0]]<=io_wdata;
    if(tv||busy)collisions<=collisions+1;end
  end else if(!io_valid&&!io_rv&&!page_wait&&(free!=0 ? r(6)==0:!grant&&!hrq&&r(3)==0))begin
   io_valid<=1;io_write<=r(3)!=0;io_wdata=r(256);
   case(r(8))
    0,1,2:adr=r(16);
    3,4,5:adr=10'h0c0+r(32);
    6:adr=10'h080+r(16);
    default:adr=r(20)==0 ? r(1024):10'h080+r(16);
   endcase
   // With accesses at any time, often the page register of a waiting transfer.
   if(free!=0&&(dut.c1_tv||dut.c2_tv)&&r(2)==0)adr=10'h080+dut.map_address;
   // Channel 4 starts and, with +free=0, stays in cascade mode: the mode
   // register of controller 2 is at D6h.
   // Now and then the controllers are put to work again: enabled, unmasked.
   if(r(5)==0)begin
    io_write<=1;
    case(r(4))
     0:begin adr=10'h008;io_wdata=r(2)*8'h10;end
     1:begin adr=10'h0d0;io_wdata=r(2)*8'h10;end
     2:adr=10'h00e;
     default:adr=10'h0dc;
    endcase
   end
   if(first)begin adr=10'h0d6;io_write<=1;io_wdata=8'hc0;first<=0;end
   // Only channel 4 in cascade mode: with a request by software such a
   // channel would keep the bus for good.
   else if((adr==10'h00b||(adr==10'h0d6&&io_wdata[1:0]!=0))&&io_wdata[7:6]==2'b11)io_wdata[7]=1'b0;
   else if(free==0&&io_wdata[1:0]==0)io_wdata[7:6]=2'b11;
   // Controller 2 (command, D0h): DACK stays active low, it is the grant of
   // controller 1, and DREQ active high. No software request on channel 4
   // (D2h).
   if(adr[9:1]==9'h068)io_wdata[7:6]=0;
   if(adr[9:1]==9'h069&&io_wdata[1:0]==0)io_wdata[2]=0;
   io_address<=adr;
  end
  if(io_rv&&page_wait&&rsp_ready)begin
   page_wait<=0;page_reads<=page_reads+1;
   if(rd!==(page_w ? 8'd0:pages[page_at])||io_err)begin
    $display("FAIL page register %h: %h, written %h, clock %0d",page_at,rd,pages[page_at],n);$fatal(1);end
  end
`ifdef REFERENCE
  if(free==0&&((mine^theirs)&care)!==0)begin
   $display("FAIL outputs differ at clock %0d: %h, reference %h",n,mine&care,theirs&care);
   $fatal(1);end
`endif
  if(n==cycles)begin
   if(moved<cycles/1000||page_reads<cycles/1000)begin
    $display("FAIL too little traffic: %0d transfers, %0d page accesses; states %0d %0d, masks %h %h, commands %h %h, modes %h %h, last transfer at clock %0d",moved,page_reads,
     dut.compact.dma1.state,dut.compact.dma2.state,dut.compact.dma1.mask,dut.compact.dma2.mask,dut.compact.dma1.command,dut.compact.dma2.command,
     dut.compact.dma2.mode[0],dut.compact.dma1.mode[0],last_moved);$fatal(1);end
   $display("PASS %0d clocks, %0d transfers, %0d page accesses, %0d of them with a controller at work",n,moved,page_reads,collisions);$finish;
  end
 end
endmodule
