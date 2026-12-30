// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// One block RAM for two users: each port reads or writes one word of two
// 9-bit bytes a clock, anywhere in the block. q follows the address by one
// clock and gives the word as it was before a write of the same clock through
// the same port. Two ports must not write one word in the same clock, and a
// port that reads the word the other one writes gets either value.
// The block starts at zero.
module palim_ram_pair #(parameter integer ADDRESS_BITS=6)(
    input wire clk,
    input wire [ADDRESS_BITS-1:0] a_address,input wire [1:0] a_write,input wire [17:0] a_wdata,output reg [17:0] a_q,
    input wire [ADDRESS_BITS-1:0] b_address,input wire [1:0] b_write,input wire [17:0] b_wdata,output reg [17:0] b_q
);
    (* ramstyle="no_rw_check" *) reg [1:0][8:0] cells[0:(1<<ADDRESS_BITS)-1];
    integer k;
    initial for(k=0;k<(1<<ADDRESS_BITS);k=k+1)cells[k]=18'd0;
    always @(posedge clk)begin
        if(a_write[0])cells[a_address][0]<=a_wdata[8:0];
        if(a_write[1])cells[a_address][1]<=a_wdata[17:9];
        a_q<=cells[a_address];
    end
    always @(posedge clk)begin
        if(b_write[0])cells[b_address][0]<=b_wdata[8:0];
        if(b_write[1])cells[b_address][1]<=b_wdata[17:9];
        b_q<=cells[b_address];
    end
endmodule
