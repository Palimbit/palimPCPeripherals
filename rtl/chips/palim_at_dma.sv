// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// The DMA subsystem of the IBM PC AT: two 8237A (palim_dma8237_core with
// PLAIN=1) and the 74LS612 page registers (palim_ls612), wired as the IBM 5170
// Technical Reference 6280070 describes them (p.1-9 to 1-11, I/O map p.1-37).
//  - Controller 1 is channels 0-3 at 000h-01Fh (A3-A0). Its HRQ is DREQ0 of
//    controller 2 and DACK0 of controller 2, inverted, is its HLDA: channel 4,
//    in cascade mode, cascades channels 0-3 to the CPU (p.1-9, 1-10; 8237A
//    data sheet 231466-005 p.5, Cascade Mode and Figure 4).
//  - Controller 2 is channels 4-7 at 0C0h-0DFh, register n at 0C0h+2n
//    (A4-A1, p.1-11). Its HRQ is the CPU hold request, grant the CPU's HLDA.
//  - The page registers are at 080h-09Fh (A3-A0). The register used by each
//    channel follows the table on p.1-10: channel 0 87h, 1 83h, 2 81h, 3 82h,
//    5 8Bh, 6 89h, 7 8Ah; 8Fh holds the refresh page, given on refresh_page.
//  - Channels 0-3 move bytes: address = page[7:0] : current address (p.1-9).
//    Channels 5-7 move words: address = page[7:1] : current address : 0, so
//    a block is 128 KiB and A0 is 0 (p.1-10, 1-11). Neither carries into the
//    page: the current address wraps within its 64 KiB or 128 KiB block.
// One transfer is outstanding at a time on the transfer port; transfer_word
// marks a 16-bit transfer. dreq[4] is not used: DRQ4 is the internal cascade
// (p.1-34). Anything else on the I/O port is answered with io_error.
// Memory refresh is not done by DMA on the AT (p.1-7, p.1-22): not modelled.
module palim_at_dma #(
    // 1: palim_dma8237_compact for both controllers: their address and count
    // registers in block RAM, one or two clocks more per access; and the page
    // registers in the same block, one clock more per transfer and not cleared
    // by reset. Each controller has a port of the block; a page register is
    // read or written through the port of a controller that is at rest, so an
    // access to one waits while both controllers work. The address, count and
    // page probes and refresh_page are then 0.
    parameter integer COMPACT=0
)(
    // 'abort' only clashes with a C++ word.
    /* verilator lint_off SYMRSVDWORD */
    input wire clk,reset,abort,tick,
    /* verilator lint_on SYMRSVDWORD */
    input wire io_valid,output wire io_ready,input wire io_write,
    input wire [9:0] io_address,input wire [7:0] io_wdata,
    output wire io_rsp_valid,input wire io_rsp_ready,output wire [7:0] io_rdata,output wire io_error,
    /* verilator lint_off UNUSEDSIGNAL */
    input wire [7:0] dreq, // bit 4 is not used
    /* verilator lint_on UNUSEDSIGNAL */
    input wire eop_n,
    output wire hrq,input wire grant,
    output wire transfer_valid,input wire transfer_ready,
    output wire [23:0] transfer_address,output wire transfer_word,
    output wire [2:0] transfer_channel,output wire [1:0] transfer_type,
    input wire transfer_rsp_valid,output wire transfer_rsp_ready,input wire transfer_error,
    output wire busy,output wire [7:0] dack_n,output wire tc_pulse,
    output wire fault,output wire [31:0] transfers,output reg [31:0] io_operations,
    output wire [7:0] refresh_page,
    output wire [127:0] address_probe,count_probe,page_probe,
    output wire [7:0] mask_probe,output wire [15:0] command_probe
);
    wire sel1=io_address[9:5]==5'h00,selp=io_address[9:5]==5'h04,sel2=io_address[9:5]==5'h06;
    wire c1_ready,c2_ready,p_ready,c1_rv,c2_rv,p_rv,c1_err,c2_err;
    wire [7:0] c1_rd,c2_rd,p_rd;reg own_rv;
    wire held=c1_rv || c2_rv || p_rv || own_rv;
    assign io_ready=!held && !reset && (sel1 ? c1_ready : sel2 ? c2_ready : selp ? p_ready : 1'b1);
    assign io_rsp_valid=held;
    assign io_rdata=c1_rv ? c1_rd : c2_rv ? c2_rd : p_rv ? p_rd : 8'd0;
    assign io_error=c1_rv ? c1_err : c2_rv ? c2_err : p_rv ? 1'b0 : own_rv;

    wire c1_hrq,c2_hrq,c1_tv,c2_tv,c1_rr,c2_rr,c1_busy,c2_busy,c1_tc,c2_tc,c1_fault,c2_fault;
    wire [3:0] c1_dack_n,c2_dack_n,c1_mask,c2_mask;wire [7:0] c1_command,c2_command;
    wire [1:0] c1_ch,c2_ch,c1_type,c2_type;wire [31:0] c1_transfers,c2_transfers;
    wire [63:0] c1_ap,c2_ap,c1_cp,c2_cp;
    /* verilator lint_off UNUSEDSIGNAL */
    wire [19:0] c1_ta,c2_ta;wire [31:0] c1_ops,c2_ops; // [19:16] are 0 with PLAIN=1
    /* verilator lint_on UNUSEDSIGNAL */
    reg outstanding,owner1,page_read;
    wire page_right;
    wire open=!outstanding && (COMPACT==0 || (page_read && page_right));
    // Controller 2 has precedence on the port; while it serves channel 4 it
    // never presents a transfer of its own, so the two do not compete.
    wire second=c2_tv;
    wire [1:0] ch=second ? c2_ch : c1_ch;
    wire [15:0] offset=second ? c2_ta[15:0] : c1_ta[15:0];
    // p.1-10: channel 0 87h, 1 83h, 2 81h, 3 82h; 5 8Bh, 6 89h, 7 8Ah. The
    // same encoding gives 8Fh for channel 4, which only transfers if it is
    // not programmed in cascade mode.
    wire [3:0] map_address={second,ch==0 ? 3'd7 : ch==1 ? 3'd3 : ch==2 ? 3'd1 : 3'd2};
    wire [7:0] page;wire map_read;
    generate if(COMPACT!=0)begin:compact
        // Words 0-15 controller 1, 16-31 controller 2, 32-47 the pages. A
        // controller that is free writes nothing and has io_wdata on its
        // ram_wdata, which is what a page register takes.
        wire [3:0] a1,a2;wire [1:0] w1,w2;wire [15:0] d1,d2;wire free1,free2;wire [17:0] qa,qb;
        wire page_ask=io_valid && selp && !held && !reset;
        wire page_a=page_ask && free1,page_b=page_ask && !free1 && free2;
        // The page of a transfer comes through the port of the other controller,
        // in a clock without an access to the page registers.
        wire map_ask=(c1_tv || c2_tv) && !outstanding;
        wire map_a=map_ask && second && free1 && !page_ask,map_b=map_ask && !second && free2 && !page_ask;
        wire lent_a=page_a || map_a,lent_b=page_b || map_b;
        palim_ram_pair #(.ADDRESS_BITS(6)) words(.clk(clk),
            .a_address(lent_a ? {2'b10,page_a ? io_address[3:0]:map_address}:{2'b00,a1}),
            .a_write(page_a ? {1'b0,io_write}:w1),
            .a_wdata({1'b0,d1[15:8],1'b0,d1[7:0]}),.a_q(qa),
            .b_address(lent_b ? {2'b10,page_b ? io_address[3:0]:map_address}:{2'b01,a2}),
            .b_write(page_b ? {1'b0,io_write}:w2),
            .b_wdata({1'b0,d2[15:8],1'b0,d2[7:0]}),.b_q(qb));
        reg p_valid,p_first,p_read,p_b,read_b;reg [7:0] p_kept;
        wire [7:0] p_now=p_b ? qb[7:0]:qa[7:0];
        always @(posedge clk)begin
            p_valid<=!reset && (page_a || page_b || (p_valid && !io_rsp_ready));
            p_first<=page_a || page_b;
            if(page_a || page_b)begin p_read<=!io_write;p_b<=page_b;end
            if(p_first)p_kept<=p_now;
            read_b<=map_b;
        end
        assign p_ready=free1 || free2;assign p_rv=p_valid;
        assign p_rd=(p_first ? p_now:p_kept) & {8{p_read}};
        assign page=second ? qa[7:0]:qb[7:0];assign page_right=read_b!=second;
        assign map_read=map_a || map_b;assign page_probe=128'd0;
        palim_dma8237_compact dma1(.clk(clk),.reset(reset),.abort(abort),.tick4(tick),
            .io_valid(io_valid && sel1 && !held),.io_ready(c1_ready),.io_write(io_write),
            .io_address({6'd0,io_address[3:0]}),.io_wdata(io_wdata),
            .io_rsp_valid(c1_rv),.io_rsp_ready(io_rsp_ready),.io_rdata(c1_rd),.io_error(c1_err),
            .dreq(dreq[3:0]),.eop_n(eop_n),.hrq(c1_hrq),.grant(~c2_dack_n[0]),
            .transfer_valid(c1_tv),.transfer_ready(transfer_ready && open && !c2_tv),
            .transfer_address(c1_ta[15:0]),.transfer_channel(c1_ch),.transfer_type(c1_type),
            .transfer_rsp_valid(transfer_rsp_valid && outstanding && owner1),.transfer_rsp_ready(c1_rr),
            .transfer_error(transfer_error),.busy(c1_busy),.dack_n(c1_dack_n),.tc_pulse(c1_tc),
            .fault(c1_fault),.transfers(c1_transfers),.io_operations(c1_ops),
            .mask_probe(c1_mask),.command_probe(c1_command),
            .ram_address(a1),.ram_write(w1),.ram_wdata(d1),.ram_q({qa[16:9],qa[7:0]}),.ram_lent(lent_a),.ram_free(free1));
        palim_dma8237_compact dma2(.clk(clk),.reset(reset),.abort(abort),.tick4(tick),
            .io_valid(io_valid && sel2 && !held),.io_ready(c2_ready),.io_write(io_write),
            .io_address({6'b0,io_address[4:1]}),.io_wdata(io_wdata),
            .io_rsp_valid(c2_rv),.io_rsp_ready(io_rsp_ready),.io_rdata(c2_rd),.io_error(c2_err),
            .dreq({dreq[7:5],c1_hrq}),.eop_n(eop_n),.hrq(c2_hrq),.grant(grant),
            .transfer_valid(c2_tv),.transfer_ready(transfer_ready && open),
            .transfer_address(c2_ta[15:0]),.transfer_channel(c2_ch),.transfer_type(c2_type),
            .transfer_rsp_valid(transfer_rsp_valid && outstanding && !owner1),.transfer_rsp_ready(c2_rr),
            .transfer_error(transfer_error),.busy(c2_busy),.dack_n(c2_dack_n),.tc_pulse(c2_tc),
            .fault(c2_fault),.transfers(c2_transfers),.io_operations(c2_ops),
            .mask_probe(c2_mask),.command_probe(c2_command),
            .ram_address(a2),.ram_write(w2),.ram_wdata(d2),.ram_q({qb[16:9],qb[7:0]}),.ram_lent(lent_b),.ram_free(free2));
        assign {c1_ta[19:16],c2_ta[19:16]}=0;assign {c1_ap,c1_cp,c2_ap,c2_cp}=0;
    end else begin:direct
        palim_dma8237_core #(.PLAIN(1)) dma1(.clk(clk),.reset(reset),.abort(abort),.tick4(tick),
            .io_valid(io_valid && sel1 && !held),.io_ready(c1_ready),.io_write(io_write),
            .io_address({6'd0,io_address[3:0]}),.io_wdata(io_wdata),
            .io_rsp_valid(c1_rv),.io_rsp_ready(io_rsp_ready),.io_rdata(c1_rd),.io_error(c1_err),
            .dreq(dreq[3:0]),.eop_n(eop_n),.hrq(c1_hrq),.grant(!c2_dack_n[0]),
            .transfer_valid(c1_tv),.transfer_ready(transfer_ready && open && !c2_tv),
            .transfer_address(c1_ta),.transfer_channel(c1_ch),.transfer_type(c1_type),
            .transfer_rsp_valid(transfer_rsp_valid && outstanding && owner1),.transfer_rsp_ready(c1_rr),
            .transfer_error(transfer_error),.busy(c1_busy),.dack_n(c1_dack_n),.tc_pulse(c1_tc),
            .fault(c1_fault),.transfers(c1_transfers),.io_operations(c1_ops),
            .address_probe(c1_ap),.count_probe(c1_cp),.mask_probe(c1_mask),.command_probe(c1_command));
        palim_dma8237_core #(.PLAIN(1)) dma2(.clk(clk),.reset(reset),.abort(abort),.tick4(tick),
            .io_valid(io_valid && sel2 && !held),.io_ready(c2_ready),.io_write(io_write),
            .io_address({6'd0,io_address[4:1]}),.io_wdata(io_wdata),
            .io_rsp_valid(c2_rv),.io_rsp_ready(io_rsp_ready),.io_rdata(c2_rd),.io_error(c2_err),
            .dreq({dreq[7:5],c1_hrq}),.eop_n(eop_n),.hrq(c2_hrq),.grant(grant),
            .transfer_valid(c2_tv),.transfer_ready(transfer_ready && open),
            .transfer_address(c2_ta),.transfer_channel(c2_ch),.transfer_type(c2_type),
            .transfer_rsp_valid(transfer_rsp_valid && outstanding && !owner1),.transfer_rsp_ready(c2_rr),
            .transfer_error(transfer_error),.busy(c2_busy),.dack_n(c2_dack_n),.tc_pulse(c2_tc),
            .fault(c2_fault),.transfers(c2_transfers),.io_operations(c2_ops),
            .address_probe(c2_ap),.count_probe(c2_cp),.mask_probe(c2_mask),.command_probe(c2_command));
        palim_ls612 pages(.clk(clk),.reset(reset),
            .io_valid(io_valid && selp && !held),.io_ready(p_ready),.io_write(io_write),
            .io_address(io_address[3:0]),.io_wdata(io_wdata),
            .io_rsp_valid(p_rv),.io_rsp_ready(io_rsp_ready),.io_rdata(p_rd),
            .map_address(map_address),.map_data(page),.register_probe(page_probe));
        assign page_right=1'b1;assign map_read=1'b1;
    end endgenerate

    assign transfer_valid=(c1_tv || c2_tv) && open;
    assign transfer_word=second;
    assign transfer_address=second ? {page[7:1],offset,1'b0} : {page,offset};
    assign transfer_channel={second,ch};
    assign transfer_type=second ? c2_type : c1_type;
    assign transfer_rsp_ready=outstanding && (owner1 ? c1_rr : c2_rr);
    assign hrq=c2_hrq;assign busy=c1_busy || c2_busy;
    assign dack_n={c2_dack_n,c1_dack_n};
    assign tc_pulse=c1_tc || c2_tc;assign fault=c1_fault || c2_fault;
    assign transfers=c1_transfers+c2_transfers;
    assign refresh_page=page_probe[127:120];
    assign address_probe={c2_ap,c1_ap};assign count_probe={c2_cp,c1_cp};
    assign mask_probe={c2_mask,c1_mask};assign command_probe={c2_command,c1_command};
    // The page of the waiting transfer is read.
    always @(posedge clk)page_read<=(c1_tv || c2_tv) && !outstanding && !reset && map_read;
    always @(posedge clk)begin
        if(reset)begin
            outstanding<=0;owner1<=0;own_rv<=0;io_operations<=0;
        end else begin
            if(transfer_valid && transfer_ready)begin outstanding<=1;owner1<=!second;end
            else if(transfer_rsp_valid && transfer_rsp_ready)outstanding<=0;
            if(own_rv && io_rsp_ready)own_rv<=0;
            if(io_valid && io_ready)begin
                io_operations<=io_operations+1'b1;
                if(!sel1 && !sel2 && !selp)own_rv<=1;
            end
        end
    end
endmodule
