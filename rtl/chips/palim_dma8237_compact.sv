// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// The 8237A of palim_dma8237_core with PLAIN=1 (see there for its behaviour)
// in less logic: the current and base address and count of the four channels
// are sixteen words of a block RAM, and one 16-bit adder updates them. The RAM
// is outside (ram_*): a word is read or written a clock, ram_q follows
// ram_address by one clock, and ram_lent says that the port served another
// user in this clock.
// Registers, priorities, requests, cascade and T/C are the same. What
// differs:
//  - an I/O access takes two clocks to be accepted instead of one;
//  - the response of a transfer is taken once the count has been read, at
//    least two clocks after the request was accepted, and the registers are
//    written in the clocks after it, before the next tick-timed step;
//  - address_probe and count_probe do not exist.
/* verilator lint_off SYMRSVDWORD */
module palim_dma8237_compact(
    input wire clk,reset,abort,tick4,
    input wire io_valid,output wire io_ready,input wire io_write,
    input wire [9:0] io_address,input wire [7:0] io_wdata,
    output reg io_rsp_valid,input wire io_rsp_ready,output reg [7:0] io_rdata,output reg io_error,
    input wire [3:0] dreq,input wire eop_n,
    output wire hrq,input wire grant,
    output wire transfer_valid,input wire transfer_ready,
    output wire [15:0] transfer_address,output wire [1:0] transfer_channel,transfer_type,
    input wire transfer_rsp_valid,output wire transfer_rsp_ready,input wire transfer_error,
    output wire busy,output wire [3:0] dack_n,output reg tc_pulse,
    output reg fault,output reg [31:0] transfers,io_operations,
    output wire [3:0] mask_probe,output wire [7:0] command_probe,
    output wire [3:0] ram_address,output wire [1:0] ram_write,output wire [15:0] ram_wdata,
    input wire [15:0] ram_q,input wire ram_lent,
    // No register word is needed in this clock. A transfer that is not being
    // taken gives the port away and reads its address again.
    output wire ram_free
);
/* verilator lint_on SYMRSVDWORD */
    localparam [2:0] IDLE=0,WAIT_GRANT=1,ISSUE=2,RESPONSE=3,CONTINUE=4,RELEASE=5,CASCADE=6,FINAL_WAIT=7;
    // Register work after a transfer, two clocks a step (read, write):
    // the address moves, or address and count return to the base values.
    localparam [1:0] W_NONE=0,W_ADDRESS=1,W_BASE_ADDRESS=2,W_BASE_COUNT=3;
    reg [2:0] state,elapsed;reg [1:0] work;reg second;
    reg [7:2] mode[0:3];reg [7:0] command;reg [3:0] mask,requests,tc;
    reg high_byte,external_eop,withdrawn,io_phase;reg [1:0] priority_base,channel;
    wire [3:0] active_request=dreq ^ {4{command[6]}};
    wire [3:0] eligible=(active_request & ~mask) | requests;
    reg found;reg [1:0] selected;
    wire [1:0] priority_start=command[4] ? priority_base:2'd0;
    always @* begin
        found=0;selected=0;
        for(integer j=0;j<4;j=j+1)
            if(!found && eligible[priority_start+2'(j)])begin selected=priority_start+2'(j);found=1;end
    end
    wire [7:2] now=mode[channel];
    wire pending=active_request[channel] || requests[channel];
    // ---- The register words: {base, count, channel}.
    wire io_open=!io_rsp_valid && (state==IDLE || state==WAIT_GRANT) && work==W_NONE && !reset && !abort;
    wire io_start=io_valid && io_open;
    wire io_word=io_address[9:3]==0;
    assign io_ready=io_open && io_phase;
    wire [15:0] q=ram_q;reg [3:0] q_address;reg q_fresh;
    wire [3:0] own={work[1],work==W_BASE_COUNT || state==RESPONSE,channel};
    wire [3:0] read_address=io_start ? {1'b0,io_address[0],io_address[2:1]}:own;
    wire q_valid=q_fresh && q_address==read_address && !io_start;
    wire accept=transfer_rsp_valid && transfer_rsp_ready;
    wire good=accept && !transfer_error && !abort;
    // Count down after a transfer; the address either way; a base unchanged.
    wire down=!work[1] && (work==W_NONE || now[5]),up=work==W_ADDRESS && !now[5];
    wire [15:0] next=q+{16{down}}+{15'd0,up};
    wire own_write=good || (work!=W_NONE && second);
    wire io_store=io_start && io_write && io_word;
    // An I/O write goes to the base register first and then to the current one.
    wire [3:0] write_address=io_store ? {!io_phase,io_address[0],io_address[2:1]}:{1'b0,own[2:0]};
    // io_wdata in both bytes in every clock without a write of its own.
    wire [15:0] write_data=own_write ? next:{io_wdata,io_wdata};
    wire storing=own_write || io_store;
    assign ram_address=storing ? write_address:read_address;
    assign ram_write={own_write || (io_store && high_byte),own_write || (io_store && !high_byte)};
    assign ram_wdata=write_data;
    assign ram_free=!storing && !io_start && work==W_NONE && state!=RESPONSE && !(state==ISSUE && transfer_ready);
    always @(posedge clk)begin q_address<=read_address;q_fresh<=!storing && !ram_lent;end
    wire terminal=q==0 || external_eop || !eop_n;
    assign transfer_address=q;
    assign transfer_channel=channel;assign transfer_type=now[3:2];
    assign transfer_valid=state==ISSUE && work==W_NONE && q_valid && grant && !abort && !reset;
    assign transfer_rsp_ready=state==RESPONSE && q_valid && !reset;
    assign hrq=state!=IDLE && state!=RELEASE;
    assign busy=state!=IDLE;
    wire acknowledging=state==ISSUE || state==RESPONSE || state==CONTINUE || state==CASCADE;
    assign dack_n=(acknowledging && grant ? ~(4'b1<<channel):4'hf) ^ {4{command[7]}};
    assign mask_probe=mask;assign command_probe=command;
    wire spaced=tick4 && elapsed>=(channel==0 ? 3:4);
    task automatic master_clear;
        begin command<=0;mask<=15;requests<=0;tc<=0;high_byte<=0;priority_base<=0;state<=IDLE;external_eop<=0;end
    endtask
    // End of the block: status, and the base values or the mask bit.
    task automatic finish_block;
        begin tc[channel]<=1;tc_pulse<=1;requests[channel]<=0;if(!now[4])mask[channel]<=1;end
    endtask
    always @(posedge clk)begin
        tc_pulse<=0;
        if(reset)begin
            master_clear();channel<=0;elapsed<=0;io_rsp_valid<=0;io_rdata<=0;io_error<=0;io_phase<=0;work<=W_NONE;second<=0;
            fault<=0;transfers<=0;io_operations<=0;withdrawn<=0;
            for(integer n=0;n<4;n=n+1)mode[n]<=0;
        end else begin
            if(io_rsp_valid && io_rsp_ready)io_rsp_valid<=0;
            if(!eop_n && state!=IDLE)external_eop<=1;
            if(tick4 && elapsed!=7)elapsed<=elapsed+1'b1;
            if(work!=W_NONE)begin
                second<=!second;
                if(second)work<=work==W_BASE_ADDRESS ? W_BASE_COUNT:W_NONE;
            end
            case(state)
                IDLE:if(tick4 && found && !command[2] && !abort && !io_valid && work==W_NONE)begin
                    channel<=selected;external_eop<=0;elapsed<=0;withdrawn<=0;
                    if(command[0] || (mode[selected][3:2]==3 && mode[selected][7:6]!=3))fault<=1;
                    else state<=WAIT_GRANT;
                end
                WAIT_GRANT:if(abort || command[2])state<=RELEASE;
                    else if(!pending)begin withdrawn<=1;state<=RELEASE;end
                    else if(grant && tick4 && !io_valid)begin elapsed<=0;state<=now[7:6]==3 ? CASCADE:ISSUE;end
                ISSUE:if(abort)state<=RELEASE;else if(transfer_ready && transfer_valid)state<=RESPONSE;
                RESPONSE:if(accept)begin
                    if(transfer_error)begin fault<=1;state<=RELEASE;end
                    else if(abort)state<=RELEASE;
                    else begin
                        transfers<=transfers+1'b1;second<=0;
                        work<=terminal && now[4] ? W_BASE_ADDRESS:W_ADDRESS;
                        if(terminal)finish_block();
                        state<=terminal ? FINAL_WAIT:CONTINUE;
                    end
                end
                CONTINUE:if(work!=W_NONE)begin end
                    else if(abort || external_eop || !eop_n)begin
                        if(!abort)begin finish_block();if(now[4])begin work<=W_BASE_ADDRESS;second<=0;end end
                        state<=RELEASE;
                    end else if(spaced)begin
                        elapsed<=0;
                        if(now[7:6]==1 || (now[7:6]==0 && !pending))state<=RELEASE;
                        else state<=ISSUE;
                    end
                CASCADE:if(abort || !pending)state<=RELEASE; // grant only; child owns its transfers
                FINAL_WAIT:if(work==W_NONE && (abort || spaced))state<=RELEASE;
                RELEASE:if(!grant && work==W_NONE)begin
                    if(command[4] && !withdrawn)priority_base<=channel+1'b1;
                    withdrawn<=0;state<=IDLE;
                end
                default:state<=IDLE;
            endcase
            io_phase<=io_start && !io_phase;
            if(io_valid && io_ready)begin
                io_rsp_valid<=1;io_rdata<=0;io_error<=0;io_operations<=io_operations+1'b1;
                if(io_word)begin
                    if(!io_write)io_rdata<=high_byte ? q[15:8]:q[7:0];
                    high_byte<=!high_byte;
                end else if(io_address[9:4]!=0)io_error<=1;
                else if(io_write)case(io_address[2:0])
                    0:command<=io_wdata;
                    1:if(!io_wdata[2] || mode[io_wdata[1:0]][7:6]==2)requests[io_wdata[1:0]]<=io_wdata[2];
                      else begin fault<=1;io_error<=1;end
                    2:mask[io_wdata[1:0]]<=io_wdata[2];
                    3:mode[io_wdata[1:0]]<=io_wdata[7:2];
                    4:high_byte<=0;
                    5:master_clear();
                    6:mask<=0;
                    default:mask<=io_wdata[3:0];
                endcase else case(io_address[2:0])
                    0:begin io_rdata<={active_request | requests,tc};tc<=0;end
                    5:begin end // temporary register: no memory-to-memory transfers
                    default:io_error<=1;
                endcase
            end
        end
    end
endmodule
