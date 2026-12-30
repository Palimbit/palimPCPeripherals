// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// The address decode of palim_isa_mpu401 in Icarus Verilog: io_selected and
// probe_hit follow the settings taken during reset with io_port held still,
// then every port with each setting. An event-driven simulator evaluates a
// continuous assignment only when a signal named in it changes, so a decode
// that reads a register inside a function stays unknown here.
`timescale 1ns/1ps
module isa_mpu401_tb;
    reg clk=0;always #5 clk=!clk;
    reg reset=1,enable=1,base_300=0,mio=0;reg [15:0] port=16'h0330;
    wire selected,ready,rsp,irq9,midi_out;wire [1:0] hit;wire [7:0] rdata,driven;
    palim_isa_mpu401 #(.CLOCK_HZ(8000000)) dut(.clk(clk),.reset(reset),.enable(enable),.base_300(base_300),
        .probe_mio(mio),.probe_a({8'h00,port[15:1]}),.probe_be(2'b11),.probe_hit(hit),
        .io_valid(1'b0),.io_write(1'b0),.io_port(port),.io_wdata(8'h00),.io_selected(selected),.io_ready(ready),
        .io_rsp_valid(rsp),.io_rdata(rdata),.io_driven(driven),.irq9(irq9),.midi_out(midi_out),.midi_in(1'b1));
    integer checks=0,p;
    task need(input want,input [8*40-1:0] what);begin
        checks=checks+1;
        if(selected!==want || hit!=={2{want}})begin
            $display("FAIL %0s: port %h io_selected %b probe_hit %b, expected %b",what,port,selected,hit,want);$fatal(1);end
    end endtask
    task setting(input e,input b);begin @(negedge clk);reset=1;enable=e;base_300=b;repeat(2)@(negedge clk);reset=0;@(negedge clk);end endtask
    initial begin
        // The port never changes here: the decode has to follow the settings.
        setting(1,0);need(1,"330h after reset");setting(1,1);need(0,"base moved to 300h");
        setting(1,0);need(1,"base back at 330h");setting(0,0);need(0,"no card");
        port=16'h0300;setting(1,1);need(1,"300h after reset");
        for(p=0;p<4;p=p+1)begin:settings
            integer q;
            setting(p[0],p[1]);
            for(q=0;q<65536;q=q+1)begin port=16'(q);#1 need(p[0] && q[15:1]==(p[1] ? 15'h0180:15'h0198),"every port");end
        end
        setting(1,0);port=16'h0330;mio=1;#1 checks=checks+1;
        if(hit!==2'b00 || selected!==1'b1)begin $display("FAIL memory cycle: probe_hit %b",hit);$fatal(1);end
        $display("PASS isa_mpu401 decode: %0d checks",checks);$finish;
    end
endmodule
