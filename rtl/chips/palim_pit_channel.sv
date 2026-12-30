// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// One counter of the Intel 8253, modelled by function. It runs on the service
// clock with explicit enables for the rising and falling PIT clock edges.
// GATE/WR coincidences that violate the Intel setup and hold times are not
// modelled.
module palim_pit_channel(
    input wire clk,reset,rise,fall,gate,
    input wire control,write_count,read_count,input wire [7:0] data,
    output wire [7:0] rdata,output reg out,
    output reg [15:0] count,output wire bad_count
);
    reg [1:0] access_mode;
    reg [2:0] mode;
    reg bcd,write_high,read_high,latch_high,latched;
    reg [7:0] low_byte;
    reg [15:0] reload,latch_value;
    reg configured,loaded,running,pending,load_armed;
    reg gate_previous,gate_sample,trigger_pending,trigger_armed,terminal;
    wire [15:0] incoming=access_mode==1 ? {8'b0,data} : access_mode==2 ? {data,8'b0} : {data,low_byte};
    wire complete=write_count && (access_mode!=3 || write_high);
    wire invalid_bcd=bcd && (incoming[3:0]>9 || incoming[7:4]>9 || incoming[11:8]>9 || incoming[15:12]>9);
    // Intel forbids a divide-by-one count in the periodic modes.
    assign bad_count=complete && (invalid_bcd || ((mode==2 || mode==3) && incoming==1));
    wire [15:0] readable=latched ? latch_value:count;
    wire high_select=latched ? latch_high:read_high;
    assign rdata=access_mode==2 || (access_mode==3 && high_select) ? readable[15:8]:readable[7:0];
    wire [1:0] square_step=count[0] ? (out ? 2'd1:2'd3):2'd2;
    wire [1:0] decrement_step=mode==3 ? square_step:2'd1;
    // Subtract the step (1, 2 or 3) with one borrow chain. Each higher
    // decimal digit borrows at most once. The count wraps around, and
    // invalid BCD nibbles are decremented as raw values.
    function automatic [15:0] dec_steps(input [15:0] v,input decimal_mode,input [1:0] step);
        reg [15:0] q;reg [4:0] digit;reg borrow;
        begin
            digit={1'b0,v[3:0]}-{3'b0,step};borrow=digit[4];
            q[3:0]=digit[3:0]+((decimal_mode && borrow) ? 4'd10:4'd0);
            for(integer n=1;n<4;n=n+1)begin
                // Higher digits only subtract zero or one, never step=2/3.
                // Choose decimal nine directly at a zero/borrow boundary.
                q[n*4 +:4]=(decimal_mode && borrow && v[n*4 +:4]==0) ?
                    4'd9:v[n*4 +:4]-{3'b0,borrow};
                borrow=borrow && v[n*4 +:4]==0;
            end
            dec_steps=q;
        end
    endfunction
    wire [15:0] decremented=dec_steps(count,bcd,decrement_step);
    always @(posedge clk)begin
        if(reset)begin
            access_mode<=3;mode<=0;bcd<=0;write_high<=0;read_high<=0;latch_high<=0;latched<=0;
            low_byte<=0;reload<=0;latch_value<=0;count<=0;out<=0;configured<=0;loaded<=0;
            running<=0;pending<=0;load_armed<=0;gate_previous<=0;gate_sample<=0;
            trigger_pending<=0;trigger_armed<=0;terminal<=0;
        end else begin
            gate_previous<=gate;
            if(gate && !gate_previous)trigger_pending<=1;
            if(rise)begin
                gate_sample<=gate;
                load_armed<=pending;
                trigger_armed<=trigger_pending || (gate && !gate_previous);
            end
            if((mode==2 || mode==3) && !gate)out<=1;
            if(fall)begin
                load_armed<=0;trigger_armed<=0;
                if(terminal && (mode==4 || mode==5))out<=1;
                if(trigger_armed)trigger_pending<=0;
                if(configured && ((load_armed && pending) ||
                    (trigger_armed && loaded && (mode==1 || mode==2 || mode==3 || mode==5))))begin
                    count<=reload;running<=1;pending<=0;terminal<=0;
                    if(mode==1)out<=0;
                    else if(mode!=0)out<=1;
                end else if(running && ((mode==1 || mode==5) || gate_sample))begin
                    if(mode==2)begin
                        if(count==1)begin count<=reload;out<=1;end
                        else begin count<=decremented;if(count==2)out<=0;end
                    end else if(mode==3)begin
                        if(count=={14'b0,square_step})begin count<=reload;out<=!out;end
                        else count<=decremented;
                    end else begin
                        count<=decremented;
                        if(count==1 && !terminal)begin terminal<=1;out<=mode==0 || mode==1;end
                        else if(terminal && (mode==4 || mode==5))out<=1;
                    end
                end
            end
            if(read_count)begin
                if(access_mode==3)begin
                    if(latched)begin latch_high<=!latch_high;if(latch_high)latched<=0;end
                    else read_high<=!read_high;
                end else latched<=0;
            end
            if(control)begin
                if(data[5:4]==0)begin
                    if(!latched)begin latch_value<=count;latched<=1;latch_high<=0;end
                end else begin
                    access_mode<=data[5:4];mode<=data[3] && data[2] ? {1'b0,data[2:1]}:data[3:1];bcd<=data[0];
                    write_high<=0;read_high<=0;latch_high<=0;latched<=0;configured<=1;
                    loaded<=0;running<=0;pending<=0;load_armed<=0;trigger_pending<=0;trigger_armed<=0;
                    terminal<=0;out<=data[3:1]!=0;
                end
            end
            if(write_count && configured)begin
                if(access_mode==3)begin
                    write_high<=!write_high;
                    if(!write_high)begin low_byte<=data;if(mode==0)begin running<=0;pending<=0;load_armed<=0;end end
                end
                if(complete && !bad_count)begin
                    reload<=incoming;loaded<=1;
                    if(mode==0 || mode==4 || ((mode==2 || mode==3) && !running))begin pending<=1;load_armed<=0;end
                    if(mode==0)out<=0;
                end
            end
            if(!control && (mode==2 || mode==3) && !gate)out<=1;
        end
    end
endmodule
