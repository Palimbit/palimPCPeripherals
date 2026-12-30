// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// Intel 8237A-4 DMA controller, the subset the Amstrad PC1512 uses, modelled
// by function (PC1512 Technical Reference Manual sections 1.5 and 3.5; Intel
// data sheet 231466).
// Service-clock slave; master byte transactions at a 4MHz enable, with waits.
// Not pin/electrical 8237 timing. PC1512 prohibits memory-to-memory transfers.
// palim_dma8237 is the chip with the PC page registers at 81h-83h.
// palim_dma8237_core with PLAIN=1 is the
// bare 8237A for boards that keep their own page registers, such as the IBM
// PC AT pair in palim_at_dma; see docs/dma8237.md.
module palim_dma8237(
    // 'abort' is part of the published port list; the name only clashes with a C++ word.
    /* verilator lint_off SYMRSVDWORD */
    input wire clk,reset,abort,tick4,
    /* verilator lint_on SYMRSVDWORD */
    input wire io_valid,output wire io_ready,input wire io_write,
    input wire [9:0] io_address,input wire [7:0] io_wdata,
    output wire io_rsp_valid,input wire io_rsp_ready,output wire [7:0] io_rdata,output wire io_error,
    input wire [3:0] dreq,input wire eop_n,
    output wire hrq,input wire grant,
    output wire transfer_valid,input wire transfer_ready,
    output wire [19:0] transfer_address,output wire [1:0] transfer_channel,transfer_type,
    input wire transfer_rsp_valid,output wire transfer_rsp_ready,input wire transfer_error,
    output wire busy,output wire [3:0] dack_n,output wire tc_pulse,
    output wire fault,output wire [31:0] transfers,io_operations,
    output wire [63:0] address_probe,count_probe,output wire [3:0] mask_probe,
    output wire [7:0] command_probe
);
    palim_dma8237_core #(.PLAIN(0)) chip(.*);
endmodule

// Cascade mode ignores the transfer type bits (mode bits 3-2 are "XX" when
// bits 7-6 are 11, data sheet p.8), so type 11 is not a fault there.
// PLAIN=0: exactly palim_dma8237.
// PLAIN=1: the 8237A alone, after the Intel data sheet 231466-005:
//  - No page registers: only io_address 0-15 (A3-A0) belong to the chip, any
//    other address is answered with io_error; transfer_address[19:16] is 0.
//  - A request withdrawn before DACK is not served (p.2 DREQ, p.5: "DREQ must
//    be held active until DACK becomes active in order to be recognized"):
//    while waiting for the grant the chip drops HRQ if the channel's DREQ and
//    software request are both gone, without rotating the priority.
/* verilator lint_off DECLFILENAME */
module palim_dma8237_core #(parameter integer PLAIN=0)(
/* verilator lint_on DECLFILENAME */
    /* verilator lint_off SYMRSVDWORD */
    input wire clk,reset,abort,tick4,
    /* verilator lint_on SYMRSVDWORD */
    input wire io_valid,output wire io_ready,input wire io_write,
    input wire [9:0] io_address,input wire [7:0] io_wdata,
    output reg io_rsp_valid,input wire io_rsp_ready,output reg [7:0] io_rdata,output reg io_error,
    input wire [3:0] dreq,input wire eop_n,
    output wire hrq,input wire grant,
    output wire transfer_valid,input wire transfer_ready,
    output wire [19:0] transfer_address,output wire [1:0] transfer_channel,transfer_type,
    input wire transfer_rsp_valid,output wire transfer_rsp_ready,input wire transfer_error,
    output wire busy,output wire [3:0] dack_n,output reg tc_pulse,
    output reg fault,output reg [31:0] transfers,io_operations,
    output wire [63:0] address_probe,count_probe,output wire [3:0] mask_probe,
    output wire [7:0] command_probe
);
    reg [15:0] address[0:3],base_address[0:3],count[0:3],base_count[0:3];
    reg [7:0] mode[0:3];reg [3:0] page01,page2,page3;
    reg [7:0] command;reg [3:0] mask,requests,tc;
    reg high_byte;reg [1:0] priority_base,channel;
    localparam [2:0] IDLE=0,WAIT_GRANT=1,ISSUE=2,RESPONSE=3,CONTINUE=4,RELEASE=5,CASCADE=6,FINAL_WAIT=7;
    reg [2:0] state;reg [2:0] elapsed;reg external_eop;reg withdrawn;
    wire [3:0] active_request=dreq ^ {4{command[6]}};
    // Intel: software requests are non-maskable and defined for block mode.
    wire [3:0] eligible=(active_request & ~mask) | requests;
    reg found;reg [1:0] selected;integer k;
    wire [1:0] priority_start=command[4] ? priority_base:2'd0;
    wire [1:0] idx=io_address[2:1];
    always @* begin
        found=0;selected=0;
        for(integer j=0;j<4;j=j+1)begin
            if(!found && eligible[priority_start+2'(j)])begin selected=priority_start+2'(j);found=1;end
        end
    end
    wire pending=active_request[channel] || requests[channel];
    wire terminal=count[channel]==0 || external_eop || !eop_n;
    wire [3:0] selected_page=PLAIN!=0 ? 4'd0 : channel==2 ? page2 : channel==3 ? page3 : page01;
    assign transfer_address={selected_page,address[channel]};
    assign transfer_channel=channel;assign transfer_type=mode[channel][3:2];
    assign transfer_valid=state==ISSUE && grant && !abort && !reset;
    assign transfer_rsp_ready=state==RESPONSE && !reset;
    assign hrq=state!=IDLE && state!=RELEASE;
    assign busy=state!=IDLE;
    wire acknowledging=state==ISSUE || state==RESPONSE || state==CONTINUE || state==CASCADE;
    assign dack_n=(acknowledging && grant ? ~(4'b1<<channel):4'hf) ^ {4{command[7]}};
    assign io_ready=!io_rsp_valid && (state==IDLE || state==WAIT_GRANT) && !reset && !abort;
    assign mask_probe=mask;assign command_probe=command;
    assign address_probe={address[3],address[2],address[1],address[0]};
    assign count_probe={count[3],count[2],count[1],count[0]};
    task automatic master_clear;
        begin command<=0;mask<=15;requests<=0;tc<=0;high_byte<=0;priority_base<=0;state<=IDLE;external_eop<=0;end
    endtask
    always @(posedge clk)begin
        tc_pulse<=0;
        if(reset)begin
            master_clear();channel<=0;elapsed<=0;io_rsp_valid<=0;io_rdata<=0;io_error<=0;
            fault<=0;transfers<=0;io_operations<=0;page01<=0;page2<=0;page3<=0;withdrawn<=0;
            // FPGA deterministic power-up policy; these registers are undefined on real reset.
            for(k=0;k<4;k=k+1)begin address[k]<=0;base_address[k]<=0;count[k]<=0;base_count[k]<=0;mode[k]<=0;end
        end else begin
            if(io_rsp_valid && io_rsp_ready)io_rsp_valid<=0;
            if(!eop_n && state!=IDLE)external_eop<=1;
            if(tick4 && elapsed!=7)elapsed<=elapsed+1'b1;
            case(state)
                IDLE:if(tick4 && found && !command[2] && !abort && !(io_valid && io_ready))begin
                    channel<=selected;external_eop<=0;elapsed<=0;withdrawn<=0;
                    if(command[0] || (mode[selected][3:2]==3 && mode[selected][7:6]!=3))begin fault<=1;end
                    else state<=WAIT_GRANT;
                end
                WAIT_GRANT:if(abort || command[2])state<=RELEASE;
                    else if(PLAIN!=0 && !pending)begin withdrawn<=1;state<=RELEASE;end
                    else if(grant && tick4)begin elapsed<=0;state<=mode[channel][7:6]==3 ? CASCADE : ISSUE;end
                ISSUE:if(abort)state<=RELEASE;else if(transfer_ready && grant)state<=RESPONSE;
                RESPONSE:if(transfer_rsp_valid)begin
                    if(transfer_error)begin fault<=1;state<=RELEASE;end
                    else if(abort)state<=RELEASE;
                    else begin
                        transfers<=transfers+1'b1;
                        address[channel]<=mode[channel][5] ? address[channel]-1'b1 : address[channel]+1'b1;
                        count[channel]<=count[channel]-1'b1;
                        if(terminal)begin
                            tc[channel]<=1;tc_pulse<=1;requests[channel]<=0;
                            if(mode[channel][4])begin address[channel]<=base_address[channel];count[channel]<=base_count[channel];end
                            else mask[channel]<=1;
                            state<=FINAL_WAIT;
                        end else state<=CONTINUE;
                    end
                end
                CONTINUE:if(abort || external_eop || !eop_n)begin
                        if(!abort)begin tc[channel]<=1;tc_pulse<=1;requests[channel]<=0;
                            if(mode[channel][4])begin address[channel]<=base_address[channel];count[channel]<=base_count[channel];end
                            else mask[channel]<=1;
                        end
                        state<=RELEASE;
                    end else if(tick4 && elapsed>=(channel==0 ? 3:4))begin
                        elapsed<=0;
                        if(mode[channel][7:6]==1 || (mode[channel][7:6]==0 && !pending))state<=RELEASE;
                        else state<=ISSUE;
                    end
                CASCADE:if(abort || !pending)state<=RELEASE; // grant only; child owns its transfers
                FINAL_WAIT:if(abort || (tick4 && elapsed>=(channel==0 ? 3:4)))state<=RELEASE;
                RELEASE:if(!grant)begin
                    if(command[4] && !withdrawn)priority_base<=channel+1'b1;
                    withdrawn<=0;state<=IDLE;
                end
                default:state<=IDLE;
            endcase
            if(io_valid && io_ready)begin
                io_rsp_valid<=1;io_rdata<=0;io_error<=0;io_operations<=io_operations+1'b1;
                if(io_address[9:4]==0)begin
                    if(io_address<8)begin
                        if(io_write)begin
                            if(io_address[0])begin count[idx][high_byte*8 +:8]<=io_wdata;base_count[idx][high_byte*8 +:8]<=io_wdata;end
                            else begin address[idx][high_byte*8 +:8]<=io_wdata;base_address[idx][high_byte*8 +:8]<=io_wdata;end
                        end else io_rdata<=io_address[0] ? count[idx][high_byte*8 +:8]:address[idx][high_byte*8 +:8];
                        high_byte<=!high_byte;
                    end else if(io_write)case(io_address[3:0])
                        8:command<=io_wdata;
                        9:begin
                            if(!io_wdata[2] || mode[io_wdata[1:0]][7:6]==2)requests[io_wdata[1:0]]<=io_wdata[2];
                            else begin fault<=1;io_error<=1;end
                        end
                        10:mask[io_wdata[1:0]]<=io_wdata[2];
                        11:mode[io_wdata[1:0]]<=io_wdata;
                        12:high_byte<=0;
                        13:master_clear();
                        14:mask<=0;
                        15:mask<=io_wdata[3:0];
                        default:io_error<=1;
                    endcase else case(io_address[3:0])
                        8:begin io_rdata<={active_request | requests,tc};tc<=0;end
                        13:io_rdata<=0; // temporary register: no memory-to-memory operation on PC1512
                        default:io_error<=1; // no invented readback of write-only locations
                    endcase
                end else if(io_write && PLAIN==0)case(io_address)
                    10'h081:page2<=io_wdata[3:0];10'h082:page3<=io_wdata[3:0];10'h083:page01<=io_wdata[3:0];
                    default:io_error<=1;
                endcase else io_error<=1;
            end
        end
    end
endmodule
