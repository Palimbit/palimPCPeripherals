// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// One interrupt controller of the OPTi F82C206 (8259A compatible, x86 mode).
// INTC1 is the master at 020h-021h, INTC2 the slave at 0A0h-0A1h with its
// INT wired to IR2 of INTC1 (206 p.25-33). Written from the OPTi 82C206 data
// sheet and, where it defers to the 8259A, the Intel 8259A data sheet
// 231468-003; docs/f82c206.md lists every reading.
//
// wr and rd_end are one clk wide at the end of a CPU write or read with
// address bit a0; rdata is the byte the read in progress returns (rd_a0 is
// its address bit). inta1 is one clk at the start of the first INTA cycle,
// inta2_end one clk at the end of the second. The master resolves at inta1
// and tells the slave through cas_valid/cas (the internal CAS lines); the
// slave answers only when cas equals its identification.
module palim_f82c206_intc #(parameter MASTER=1)(
    input wire clk,reset,
    input wire [7:0] ir,
    input wire wr,input wire a0,input wire [7:0] wdata,
    input wire rd_end,rd_a0,
    output wire [7:0] rdata,
    input wire inta1,inta2_end,
    input wire cas_valid,input wire [2:0] cas,
    output wire cas_out_valid,output wire [2:0] cas_out,
    output wire int_out,
    output reg [7:0] vector,output reg vector_drive
);
    reg [7:0] imr,isr,edge_l,ir_q,icw3;
    reg [4:0] vbase;
    reg [2:0] lowest;                 // lowest priority level
    reg [1:0] init_state;             // 0 ready, 1 ICW2, 2 ICW3, 3 ICW4
    reg ltim,sngl,sfnm,aeoi,rot_aeoi,smm,ris,poll;
    reg cas_sel;                      // master: the acknowledged input has a slave
    reg [2:0] cas_level;

    // IRR: level mode follows the line; edge mode needs a rising edge and the
    // line still high (206 p.29 ICW1 bit 3).
    wire [7:0] irr=ltim ? ir:(edge_l & ir);
    wire [7:0] slave_in=(MASTER && !sngl) ? icw3:8'h00;

    // Priority order starts at lowest+1.
    function [7:0] rotr(input [7:0] v,input [2:0] n);
        rotr=(v>>n) | (v<<(4'd8-{1'b0,n}));
    endfunction
    function [3:0] first(input [7:0] v);   // index of lowest set bit, 8 if none
        integer k;
        begin
            first=4'd8;
            for(k=7;k>=0;k=k-1) if(v[k])first=k[3:0];
        end
    endfunction
    wire [2:0] start=lowest+3'd1;
    wire [7:0] req=irr & ~imr;
    // Special mask mode: the priority resolver ignores the ISR (206 p.32).
    wire [7:0] block=smm ? 8'h00:isr;
    wire [3:0] rq_pos=first(rotr(req,start));
    wire [3:0] is_pos=first(rotr(block,start));
    wire [2:0] rq_lvl=rq_pos[2:0]+start;
    // Special fully nested mode: a slave input is not blocked by its own ISR bit.
    wire same_ok=MASTER && sfnm && slave_in[rq_lvl] && rq_pos==is_pos;
    wire win=!rq_pos[3] && (rq_pos<is_pos || same_ok);
    assign int_out=win;
    assign cas_out_valid=MASTER && win && slave_in[rq_lvl];
    assign cas_out=rq_lvl;

    // Highest priority ISR bit for a non-specific EOI; in special mask mode a
    // masked ISR bit is skipped (206 p.27).
    wire [3:0] eoi_pos=first(rotr(smm ? isr & ~imr:isr,start));
    wire [2:0] eoi_lvl=eoi_pos[2:0]+start;
    wire eoi_any=!eoi_pos[3];

    // Poll word: bit 7 set and the level when a request is pending; 07h
    // otherwise (206 p.33 table 4-25).
    wire [7:0] poll_word=win ? {5'b10000,rq_lvl}:8'h07;
    assign rdata=rd_a0 ? imr:poll ? poll_word:ris ? isr:irr;

    wire addressed=!MASTER && cas_valid && cas==icw3[2:0];

    task clear_state;
        begin
            imr<=8'h00;edge_l<=8'h00;ir_q<=8'hFF;lowest<=3'd7;icw3<=8'h07;smm<=0;ris<=0;poll<=0;
        end
    endtask

    initial begin
        imr=0;isr=0;edge_l=0;ir_q=8'hFF;icw3=8'h07;vbase=0;lowest=3'd7;init_state=0;
        ltim=0;sngl=0;sfnm=0;aeoi=0;rot_aeoi=0;smm=0;ris=0;poll=0;cas_sel=0;cas_level=0;
        vector=0;vector_drive=0;
    end

    always @(posedge clk) begin
        ir_q<=ir;
        edge_l<=edge_l & ir | (ir & ~ir_q);
        if(reset) begin
            // RESET: edge sense, masks and ICW4 functions cleared, IR0 highest,
            // slave address 7, normal mask mode, IRR selected (206 p.9).
            clear_state;isr<=8'h00;sfnm<=0;aeoi<=0;rot_aeoi<=0;init_state<=0;
            vector_drive<=0;cas_sel<=0;
        end else begin
            if(wr) begin
                if(!a0 && wdata[4]) begin
                    // ICW1 (206 p.28-30): bit 3 LTIM, bit 1 SNGL; bits 2 and 0
                    // are don't care, so ICW4 always follows. Nothing stays in
                    // service (F-22).
                    clear_state;isr<=8'h00;ltim<=wdata[3];sngl<=wdata[1];init_state<=2'd1;
                    sfnm<=0;aeoi<=0;rot_aeoi<=0;
                end else if(a0) begin
                    case(init_state)
                        2'd1: begin vbase<=wdata[7:3];init_state<=sngl ? 2'd3:2'd2; end
                        2'd2: begin icw3<=wdata;init_state<=2'd3; end
                        2'd3: begin sfnm<=wdata[4];aeoi<=wdata[1];init_state<=2'd0; end
                        default: imr<=wdata;            // OCW1
                    endcase
                end else if(!wdata[3]) begin
                    // OCW2 (206 p.31 table 4-21).
                    case(wdata[7:5])
                        3'b001: if(eoi_any)isr[eoi_lvl]<=1'b0;
                        3'b011: isr[wdata[2:0]]<=1'b0;
                        3'b101: if(eoi_any) begin isr[eoi_lvl]<=1'b0;lowest<=eoi_lvl; end
                        3'b100: rot_aeoi<=1'b1;
                        3'b000: rot_aeoi<=1'b0;
                        3'b111: begin isr[wdata[2:0]]<=1'b0;lowest<=wdata[2:0]; end
                        3'b110: lowest<=wdata[2:0];
                        default: ;                      // 010: no operation
                    endcase
                end else begin
                    // OCW3 (206 p.32 table 4-22).
                    if(wdata[6])smm<=wdata[5];
                    if(wdata[2])poll<=1'b1;
                    else if(wdata[1])ris<=wdata[0];
                end
            end
            // A read of the poll word acts as an acknowledge (206 p.32).
            if(rd_end && !rd_a0 && poll) begin
                poll<=1'b0;
                if(win) begin isr[rq_lvl]<=1'b1;edge_l[rq_lvl]<=1'b0; end
            end
            // First INTA: the highest request goes in service; with none the
            // vector is that of level 7 (206 p.26-27).
            if(inta1 && (MASTER || addressed)) begin
                vector_drive<=1'b1;
                cas_sel<=cas_out_valid;cas_level<=rq_lvl;
                if(win) begin
                    isr[rq_lvl]<=1'b1;edge_l[rq_lvl]<=1'b0;
                    vector<={vbase,rq_lvl};
                end else vector<={vbase,3'd7};
                // The master does not drive the vector of a cascaded input.
                if(cas_out_valid)vector_drive<=1'b0;
            end else if(inta1)vector_drive<=1'b0;
            if(inta2_end && (vector_drive || cas_sel)) begin
                vector_drive<=1'b0;cas_sel<=1'b0;
                // Automatic EOI at the end of the second INTA cycle.
                if(aeoi && eoi_any) begin
                    isr[eoi_lvl]<=1'b0;
                    if(rot_aeoi)lowest<=eoi_lvl;
                end
            end
        end
    end
endmodule
