// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
`timescale 1ns/1ps
// Runs sim/slow_engine_test.asm on palim_slow_engine.
module slow_engine_tb;
 reg clk=0,reset=1;always #5 clk=!clk;
 wire [10:0] pa;wire pe;wire [19:0] pq;wire [9:0] da;wire dw;wire [7:0] dd,dq;reg bw=0;wire [7:0] bq;integer n=0;
 palim_slow_engine engine(.clk(clk),.reset(reset),.rom_address(pa),.rom_enable(pe),.instruction(pq),
  .ram_address(da),.ram_write(dw),.ram_wdata(dd),.ram_rdata(dq),.flags(11'b10101010101),.choice(8'h04));
 slow_engine_test_program program_memory(.clk(clk),.enable(pe),.address(pa),.q(pq));
 slow_engine_test_data data_memory(.clk(clk),.a_address(da),.a_write(dw),.a_wdata(dd),.a_q(dq),
  .b_address(bw?10'h141:10'h140),.b_write(bw),.b_wdata(8'ha5),.b_q(bq));
 always @(posedge clk)begin n<=n+1;bw<=n>2000&&n<2003;end
 initial begin
  repeat(4)@(negedge clk);reset=0;
  repeat(4000)@(negedge clk);
  if(bq!==8'h55||data_memory.bytes['h60]!==8'd6)begin $display("FAIL slow engine: %h after %0d checks",bq,data_memory.bytes['h60]);$fatal(1);end
  $display("PASS slow engine: %0d groups of checks",data_memory.bytes['h60]);$finish;
 end
endmodule
