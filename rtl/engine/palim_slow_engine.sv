// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// A very small 8-bit microcontroller for devices that need little speed:
// program (up to 2048 words of 20 bits) and data (1024 bytes) in block RAM
// outside this module, one accumulator A, one index register X, flags Z and C
// and one return address. Two clocks per instruction. docs/slow_engine.md has
// the instruction set and tools/slow_asm.py is the assembler.
//
// Instruction word, M the data memory operand:
//  00 dd pp qq c mmmm 0 mmmmmm   dd <- P + Q + c
//    dd: 0 A, 1 X, 2 the operand M itself, 3 flags only
//    pp: P = 0 zero, 1 A, 2 A and not M, 3 FFh
//    qq: Q = 0 M, 1 not M, 2 A and M, 3 M and not A
//    m:  0aaaaaaaaa direct (000h-1FFh), 1xxxxxxxpp indexed, address {pp, X}
//    Z is set by a zero result, C is the carry out.
//  00 ttttttttttt 1 ffff n -     jump to t if flag f is not n
//    f: 1 Z, 2 C, 3-13 the flags input, 15 bit X[2:0] of the choice input
//    f = 0: n 0 jump always, n 1 call (the return address is kept)
//    f = 14: n 0 return, n 1 jump to {t[10:8], X}
//  1n ttttttttttt mmmmmmm        jump to t if A = M (n 0) or not (n 1)
//  01 ttttttttttt mmmmmmm        A <- M and jump to t
//    Here m is a direct address, 00h-7Fh, and Z and C stay.
module palim_slow_engine(
 input wire clk,reset,
 // Program memory: the address is taken at a clock edge with rom_enable; the
 // word stays until the next one.
 output wire [10:0] rom_address,output wire rom_enable,input wire [19:0] instruction,
 // Data memory: ram_rdata is the byte at the address of the clock before.
 output wire [9:0] ram_address,output wire ram_write,output wire [7:0] ram_wdata,input wire [7:0] ram_rdata,
 input wire [13:3] flags,input wire [7:0] choice);
 reg execute;reg [10:0] pc,link;reg [7:0] a,x;reg z,c;
 // First clock: the operand address goes to the data memory. Second clock:
 // the result is stored and the next program address leaves.
 wire pair=instruction[19]||instruction[18],test=instruction[19];
 wire [9:0] m={instruction[10:7]&{4{!pair}},instruction[5:0]};
 assign ram_address=m[9]?{m[1:0],x}:{1'b0,m[8:7],pair?instruction[6]:m[6],m[5:0]};
 wire [7:0] p=instruction[15]?(instruction[14]?8'hff:a&~ram_rdata):(instruction[14]?a:8'h00);
 wire [7:0] q=instruction[13]?(instruction[12]?ram_rdata&~a:ram_rdata&a):ram_rdata^{8{instruction[12]}};
 wire [8:0] sum={1'b0,p}+{1'b0,q}+{8'b0,instruction[11]};
 assign ram_wdata=sum[7:0];
 wire branch=!pair&&instruction[6],compute=execute&&!pair&&!instruction[6];
 assign ram_write=compute&&instruction[17:16]==2'd2;
 wire [15:0] all_flags={choice[x[2:0]],1'b0,flags,c,z,1'b0};
 wire [3:0] f=instruction[5:2];
 wire jump=all_flags[f]!=instruction[1]||f==4'd0;
 wire same=a==ram_rdata;
 wire [10:0] next=pc+11'd1;
 wire special=f==4'd14;
 assign rom_address=reset?11'd0:
  pair?(test&&same==instruction[18]?next:instruction[17:7]):
  !instruction[6]||!jump&&!special?next:
  special?(instruction[1]?{instruction[17:15],x}:link):instruction[17:7];
 assign rom_enable=execute||reset;
 always @(posedge clk)begin
  execute<=!execute&&!reset;
  if(rom_enable)pc<=rom_address;
  if(execute&&branch&&f==4'd0&&instruction[1])link<=next;
  if(execute&&pair&&!test)a<=ram_rdata;
  if(compute)begin
   if(instruction[17:16]==2'd0)a<=sum[7:0];
   if(instruction[17:16]==2'd1)x<=sum[7:0];
   z<=sum[7:0]==0;c<=sum[8];
  end
 end
endmodule
