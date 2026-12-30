// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// One DMA controller of the OPTi F82C206 (8237 compatible, four channels).
// DMA8 serves channels 0-3, DMA16 channels 4-7 with its channel 0 cascaded
// to DMA8 (206 p.16-25). Written from the OPTi 82C206 data sheet and, where
// it defers to the 8237, the Intel 8237A data sheet 231466-005; see
// docs/f82c206.md for every reading.
//
// dce is one clk per DMA clock (SYSCLK or SYSCLK/2). Register access: wr and
// rd_end are one clk wide at the end of a CPU write or read of register a;
// rdata is the byte the read in progress returns (rd_a is its register).
// dreq are the request pins as they arrive (the sense bit of the command
// register applies here); dack is active high (the pins are its inverse).
// The 16-bit word of the controller is the address it generates: the top
// level places it on XA and XD for 8-bit or 16-bit transfers.
module palim_f82c206_dmac(
    input wire clk,reset,dce,
    input wire wr,input wire [3:0] a,input wire [7:0] wdata,
    input wire rd_end,input wire [3:0] rd_a,output wire [7:0] rdata,
    input wire [3:0] dreq,
    output reg hrq,input wire hlda,
    output wire [3:0] dack,
    input wire ready,                 // IOCHRDY, asynchronous low
    input wire [1:0] waits,           // configuration: 00 = 1 ... 11 = 4 waits
    output wire owner,                // serving a transfer channel (not cascade)
    output reg [1:0] ch,
    output wire [15:0] address,
    output wire adstb,aen,
    output wire ior,iow,memr,memw,    // commands, active high
    output wire tc
);
    localparam [2:0] SI=3'd0,S0=3'd1,S1=3'd2,S2=3'd3,S3=3'd4,S4=3'd5,SC=3'd6,SR=3'd7;
    reg [2:0] state;
    reg [15:0] base_a[0:3],base_c[0:3],cur_a[0:3],cur_c[0:3];
    reg [5:0] mode[0:3];              // mode register bits 7-2
    reg [7:0] cmd,temp;
    reg [3:0] mask,sw_req,tc_st;
    reg ff;                           // byte pointer
    reg [1:0] mode_rd;                // mode register read counter
    reg [2:0] wcnt;                   // S3 states still to run
    reg rdy_q;
    reg [1:0] lowest;                 // rotating priority: last channel served
    integer i;

    // Command register (206 p.22-23; bit 3 and bit 6 as in the 8237A, see
    // docs/f82c206.md): 7 DACK sense, 6 DREQ sense (1 = active low),
    // 5 extended write, 4 rotating priority, 3 compressed timing,
    // 2 controller disable, 1 address hold, 0 memory to memory.
    wire [3:0] dreq_on=cmd[6] ? ~dreq:dreq;
    wire [3:0] hw_req=dreq_on & ~mask;
    wire [3:0] req=hw_req | sw_req;
    wire compressed=cmd[3],ext_write=cmd[5],rotating=cmd[4],disabled=cmd[2];

    // Priority: fixed (channel 0 highest) or rotating (206 p.20).
    wire [1:0] start=rotating ? lowest+2'd1:2'd0;
    wire [3:0] rreq=(req>>start) | (req<<(3'd4-{1'b0,start}));
    wire [1:0] rpos=rreq[0] ? 2'd0:rreq[1] ? 2'd1:rreq[2] ? 2'd2:2'd3;
    wire [1:0] winner=rpos+start;
    wire any_req=|req;

    wire [5:0] cm=mode[ch];
    wire [1:0] xfer=cm[1:0];          // mode bits 3-2: 00 verify, 01 write, 10 read
    wire cascade=cm[5:4]==2'b11;
    wire [15:0] ca=cur_a[ch],cc=cur_c[ch];
    wire [15:0] ca_next=cm[3] ? ca-16'd1:ca+16'd1;
    wire last=cc==16'h0000;           // this transfer takes the count to FFFFh

    reg dack_on;
    assign dack=dack_on ? 4'b0001<<ch:4'b0000;
    assign owner=dack_on && !cascade && (state==S1 || state==S2 || state==S3 || state==S4);
    assign address=ca;
    assign adstb=state==S1;
    assign aen=owner;
    wire in_cmd=state==S2 || state==S3;
    // Normal timing: the read command from S2, the write command from S3;
    // compressed timing or extended write: both from S2 (206 p.18, 21-22).
    wire wr_early=compressed || ext_write || state==S3;
    assign memr=owner && in_cmd && xfer==2'b10;
    assign iow =owner && in_cmd && xfer==2'b10 && wr_early;
    assign ior =owner && in_cmd && xfer==2'b01;
    assign memw=owner && in_cmd && xfer==2'b01 && wr_early;
    assign tc=owner && last && (state==S2 || state==S3 || state==S4);

    // Register reads (206 p.16-17 table 4-3).
    wire [1:0] rch=rd_a[2:1];
    wire [15:0] rword=rd_a[0] ? cur_c[rch]:cur_a[rch];
    wire [3:0] st_req=dreq_on | sw_req;
    reg [7:0] rmux;
    always @* begin
        case(rd_a)
            4'h8: rmux={st_req,tc_st};
            4'h9: rmux={4'hF,sw_req};
            4'hA: rmux=cmd;
            4'hB: rmux={mode[mode_rd],2'b11};
            4'hD: rmux=temp;
            4'hF: rmux={4'hF,mask};
            4'hC,4'hE: rmux=8'hFF;    // commands: the data is not defined
            default: rmux=ff ? rword[15:8]:rword[7:0];
        endcase
    end
    assign rdata=rmux;

    task master_clear;
        begin
            cmd<=8'h00;tc_st<=4'h0;sw_req<=4'h0;temp<=8'h00;mode_rd<=2'd0;ff<=1'b0;mask<=4'hF;
            state<=SI;hrq<=1'b0;dack_on<=1'b0;lowest<=2'd3;
        end
    endtask

    initial begin
        for(i=0;i<4;i=i+1) begin base_a[i]=0;base_c[i]=0;cur_a[i]=0;cur_c[i]=0;mode[i]=0; end
        cmd=0;temp=0;mask=4'hF;sw_req=0;tc_st=0;ff=0;mode_rd=0;wcnt=0;rdy_q=1;lowest=2'd3;
        state=SI;hrq=0;dack_on=0;ch=0;
    end

    // Wait states: the first S3 plus one per wait state (1-4), one fewer with
    // compressed timing (206 p.15-16 table 4-2, p.21).
    wire [2:0] s3_count={1'b0,waits}+(compressed ? 3'd1:3'd2);

    always @(posedge clk) begin
        if(reset) begin
            master_clear;
        end else begin
            if(wr) begin
                case(a)
                    4'h8: cmd<=wdata;
                    4'h9: sw_req[wdata[1:0]]<=wdata[2];
                    4'hA: mask[wdata[1:0]]<=wdata[2];
                    4'hB: mode[wdata[1:0]]<=wdata[7:2];
                    4'hC: ff<=1'b0;
                    4'hD: master_clear;
                    4'hE: mask<=4'h0;
                    4'hF: mask<=wdata[3:0];
                    default: begin
                        if(!a[0]) begin
                            if(ff) begin base_a[a[2:1]][15:8]<=wdata;cur_a[a[2:1]][15:8]<=wdata; end
                            else begin base_a[a[2:1]][7:0]<=wdata;cur_a[a[2:1]][7:0]<=wdata; end
                        end else begin
                            if(ff) begin base_c[a[2:1]][15:8]<=wdata;cur_c[a[2:1]][15:8]<=wdata; end
                            else begin base_c[a[2:1]][7:0]<=wdata;cur_c[a[2:1]][7:0]<=wdata; end
                        end
                        ff<=!ff;
                    end
                endcase
            end
            if(rd_end) begin
                case(rd_a)
                    4'h8: tc_st<=4'h0;
                    4'hB: mode_rd<=mode_rd+2'd1;
                    4'hC: ff<=1'b1;
                    4'hE: mode_rd<=2'd0;
                    4'h9,4'hA,4'hD,4'hF: ;
                    default: ff<=!ff;
                endcase
            end
            if(dce) begin
                // IOCHRDY low drops the internal READY at once; it rises one
                // DMA clock after IOCHRDY (206 p.9).
                rdy_q<=ready;
                case(state)
                    SI: if(any_req && !disabled) begin hrq<=1'b1;state<=S0; end
                    S0: if(hlda) begin
                        // HLDA freezes the priority and DACK goes to the winner.
                        if(any_req) begin ch<=winner;dack_on<=1'b1;state<=mode[winner][5:4]==2'b11 ? SC:S1; end
                        else begin hrq<=1'b0;state<=SR; end
                    end else if(!any_req || disabled) begin hrq<=1'b0;state<=SI; end
                    SC: if(!req[ch]) begin
                        // Cascade: the master stays out of the cycle while the
                        // second-level request is up (206 p.19).
                        dack_on<=1'b0;hrq<=1'b0;state<=SR;
                        if(rotating)lowest<=ch;
                    end
                    S1: state<=S2;
                    S2: begin state<=S3;wcnt<=s3_count; end
                    S3: if(wcnt>3'd1)wcnt<=wcnt-3'd1;
                        else if(xfer==2'b00 || (ready && rdy_q))state<=S4;
                    S4: begin : end_of_transfer
                        reg done;
                        cur_c[ch]<=cc-16'd1;
                        if(!(ch==2'd0 && cmd[1] && cmd[0]))cur_a[ch]<=ca_next;
                        done=1'b0;
                        if(last) begin
                            tc_st[ch]<=1'b1;sw_req[ch]<=1'b0;done=1'b1;
                            if(cm[2]) begin cur_a[ch]<=base_a[ch];cur_c[ch]<=base_c[ch]; end
                            else mask[ch]<=1'b1;
                        end else case(cm[5:4])
                            2'b01: done=1'b1;                       // single
                            2'b00: done=!(dreq_on[ch] || sw_req[ch]); // demand
                            default: ;                              // block
                        endcase
                        if(done) begin
                            dack_on<=1'b0;hrq<=1'b0;state<=SR;
                            if(rotating)lowest<=ch;
                        end else state<=(ca_next[15:8]!=ca[15:8]) ? S1:S2;
                    end
                    default: if(!hlda)state<=SI;            // SR
                endcase
            end
        end
    end
endmodule
