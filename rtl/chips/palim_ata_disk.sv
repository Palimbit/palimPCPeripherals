// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// ATA hard disk drive: the Conner Peripherals CP30104 (121.7 Mbyte, 1991) as
// the host sees it through its task file. Written from the AT Attachment
// Interface for Disk Drives (X3T10 791D revision 4c, ANSI X3.221; "ATA" below,
// clause and printed page from its table of contents) and the Conner
// CP30064/CP30084/CP30104 Product Manual (00501-045, revision 1.2, July 1991;
// "CP" below, printed page). docs/ata_disk.md lists every reading.
//
// The drive is Drive 0, jumpered as drive C with no slave present (CP p.12).
// Host side: one register access per accepted request, held response. cs0 is
// CS1FX- (-HOST CS0, 1F0-1F7) and cs1 is CS3FX- (-HOST CS1, 3F6-3F7), both
// active high here; address is DA2-DA0 (ATA 7.2 table 6, p.13; CP p.23). An
// access to the data register is one DIOR-/DIOW- strobe and moves one 16-bit
// word; the other registers use bits 7-0. rsp_float: the drive leaves the data
// bus in high impedance for that read; rsp_d7_float: it leaves bit 7 floating
// (drive address register, CP p.31-32).
// Image side: one request per 512-byte sector by LBA, then 256 words (bytes
// 2n and 2n+1 of the sector in bits 7-0 and 15-8, CP p.24), then one done
// beat with sec_done_error: 0 good, 1 uncorrectable (read) or write fault
// (write), 2 corrected (read), 3 sector ID not found.
//
// Timing parameters are model choices for the board; POWER_ON_US and RESET_US
// default to the shortest times of CP p.55 and the index period follows the
// 3400 RPM of CP p.5. Command execution takes BUSY_CLOCKS plus the image
// latency; it models no seek or rotational delay.
module palim_ata_disk #(
    parameter integer CLOCK_HZ=48000000,
    parameter integer POWER_ON_US=4000000,      // CP p.55: 4 to 43 seconds to ready
    parameter integer RESET_US=5000,            // CP p.55: 4 to 6 ms while spinning
    parameter integer BUSY_CLOCKS=16,
    parameter integer INDEX_WIDTH_US=441,       // one fortieth of a revolution
    parameter integer POWER_DOWN_UNIT_US=5000000, // CP p.49: 5-second units
    parameter [159:0] SERIAL=160'd0,            // IDENTIFY words 10-19, 0000h = not specified
    parameter [63:0] FIRMWARE=64'd0             // IDENTIFY words 23-26, 0000h = not specified
)(
    input wire clk,reset,              // reset: power on
    input wire host_reset,             // RESET- asserted
    input wire valid,output wire ready,input wire write,input wire cs0,cs1,
    input wire [2:0] address,input wire [15:0] wdata,
    output reg rsp_valid,input wire rsp_ready,output reg [15:0] rdata,output reg rsp_float,output reg rsp_d7_float,
    output wire iocs16,                // IOCS16- asserted for the addressed data register
    output wire intrq,intrq_enable,    // INTRQ level, and whether the drive drives it
    output wire active,                // -ACTIVE (CP p.18): the drive is busy
    input wire media_ready,            // an image is attached
    output wire sec_req_valid,input wire sec_req_ready,output wire sec_req_write,output wire [27:0] sec_req_lba,
    input wire sec_rd_valid,output wire sec_rd_ready,input wire [15:0] sec_rd_data,
    output wire sec_wr_valid,input wire sec_wr_ready,output wire [15:0] sec_wr_data,
    input wire sec_done_valid,output wire sec_done_ready,input wire [1:0] sec_done_error,
    output wire [7:0] status_probe,output wire [4:0] state_probe,output wire [17:0] cylinders_probe
);
    // CP p.4: 237,744 blocks; default translation 762 cylinders, 8 heads, 39
    // sectors; physical 1524 cylinders. CP p.5: 64K buffer. CP p.29: four ECC bytes.
    localparam [17:0] TOTAL=18'd237744;
    localparam [17:0] DEF_CYLS=18'd762;
    localparam [4:0] DEF_HEADS=5'd8;
    localparam [7:0] DEF_SPT=8'd39;
    localparam [319:0] MODEL="CP30104                                 ";
    localparam integer CLOCKS_PER_US=(CLOCK_HZ+999999)/1000000;
    localparam [31:0] POWER_ON_CLOCKS=32'(POWER_ON_US*CLOCKS_PER_US);
    localparam [31:0] RESET_CLOCKS=32'(RESET_US*CLOCKS_PER_US);
    localparam [31:0] PD_UNIT_CLOCKS=32'(POWER_DOWN_UNIT_US*CLOCKS_PER_US);
    localparam [31:0] INDEX_PERIOD=32'((CLOCK_HZ/170)*3);   // 60 s / 3400
    localparam [31:0] INDEX_WIDTH=32'(INDEX_WIDTH_US*CLOCKS_PER_US);
    localparam [7:0] BUSY_N=8'(BUSY_CLOCKS<1 ? 1:BUSY_CLOCKS);

    localparam [4:0] S_POWERON=0,S_RESET=1,S_IDLE=2,S_BUSY=3,S_DIV=4,S_CALC1=5,S_CALC2=6,S_SECTOR=7,
        S_FREQ=8,S_FDATA=9,S_FDONE=10,S_DRQ_IN=11,S_DRQ_OUT=12,S_SREQ=13,S_SLOAD=14,S_SDATA=15,
        S_SDONE=16,S_IDENT=17,S_SLEEP=18;
    localparam [3:0] OP_ABORT=0,OP_READ=1,OP_VERIFY=2,OP_WRITE=3,OP_FORMAT=4,OP_RBUF=5,OP_WBUF=6,
        OP_IDENT=7,OP_SEEK=8,OP_RECAL=9,OP_DIAG=10,OP_INIT=11,OP_SETMULT=12,OP_FEAT=13,OP_POWER=14;
    // Error register bits, CP p.24-25.
    localparam [7:0] E_UNC=8'h40,E_IDNF=8'h10,E_ABRT=8'h04;

    reg [4:0] state;
    reg [7:0] err_r,sc,sn,cl,dh;
    reg [1:0] ch;          // CP p.27: the two high order cylinder bits; unused read bits read 0 (p.24)
    reg srst,nien,pending,err_f,dwf,corr;
    reg [3:0] op;reg [2:0] cmd;reg multi;
    reg [7:0] feat;        // features (write precomp) register, CP p.25
    reg [4:0] cur_h;reg [7:0] cur_s;reg [17:0] cur_c;
    reg [4:0] mult;        // block count for READ/WRITE MULTIPLE, 0 = disabled
    reg lookahead;         // CP p.52, no effect on the image transfers
    reg standby,pd_enable;reg [7:0] pd_units;reg [31:0] pd_clocks;reg [7:0] pd_count;
    reg [31:0] count;reg [31:0] index_count;
    reg [8:0] left;        // sectors of the command still to do
    reg [4:0] blk_n,blk_k; // sectors in this block, sector being processed
    reg [12:0] buf_ptr,words_end;
    reg [7:0] word_cnt;
    reg end_after;         // the command ends when this data block is transferred
    reg [27:0] lba;reg [14:0] prod;
    reg [12:0] div_rem;reg [17:0] div_quo;reg [12:0] div_d;reg [4:0] div_i;
    reg [7:0] fmt_left;reg fmt;

    wire [9:0] cyl={ch,cl};
    wire [3:0] head=dh[3:0];
    wire sel0=!dh[4];
    wire bsy=state==S_POWERON || state==S_RESET || state==S_BUSY || state==S_DIV || state==S_CALC1 ||
        state==S_CALC2 || state==S_SECTOR || state==S_FREQ || state==S_FDATA || state==S_FDONE ||
        state==S_SREQ || state==S_SLOAD || state==S_SDATA || state==S_SDONE || state==S_IDENT;
    wire drq=state==S_DRQ_IN || state==S_DRQ_OUT;
    wire drdy=state!=S_POWERON && media_ready;
    wire dsc=drdy;         // CP p.29: seek complete with ready; also in standby (p.7)
    wire idx=drdy && !standby && state!=S_SLEEP && index_count<INDEX_WIDTH;
    wire [7:0] status={bsy,drdy,dwf,dsc,drq,corr,idx,err_f};   // ATA 7.2.13, CP p.28
    wire writing=state==S_SREQ || state==S_SLOAD || state==S_SDATA || state==S_SDONE;
    wire [7:0] drive_address={1'b0,!writing,~head,1'b1,!sel0};  // ATA 7.2.7, CP p.31-32

    // Bus decode, ATA 7.2 table 6 (p.13), CP p.23.
    reg pend,pend_ram;reg [15:0] pend_data;reg pend_float,pend_d7;
    assign ready=!rsp_valid && !pend;
    wire accept=valid && ready;
    wire cmd_sel=cs0 && !cs1;
    wire ctl_sel=cs1 && !cs0;
    wire host_read_data=accept && !write && cmd_sel && address==3'd0 && sel0 && state==S_DRQ_IN;
    wire host_write_data=accept && write && cmd_sel && address==3'd0 && sel0 && state==S_DRQ_OUT;
    // CP p.56: while BSY the host can only read status; ATA 7.1.2: only the
    // selected drive executes a command, except EXECUTE DRIVE DIAGNOSTIC.
    wire task_write=accept && write && cmd_sel && !bsy && state!=S_SLEEP;
    wire cmd_write=task_write && address==3'd7 && (sel0 || wdata[7:0]==8'h90);
    wire status_read=accept && !write && cmd_sel && address==3'd7 && sel0;
    wire ctl_write=accept && write && ctl_sel && address==3'd6;
    assign iocs16=cmd_sel && address==3'd0 && sel0 && drq;
    // ATA 6.3.10 (p.10), 7.2.6 (p.14); CP p.17, p.31.
    assign intrq_enable=sel0 && !nien;
    assign intrq=intrq_enable && pending;
    assign active=bsy;
    assign status_probe=status;
    assign state_probe=state;
    assign cylinders_probe=cur_c;

    // Command decode: CP p.33-35, ATA 9 table 9 (p.21-22).
    function automatic [3:0] decode(input [7:0] c);
        casez(c)
            8'b0001_????:decode=OP_RECAL;
            8'b0010_00?0:decode=OP_READ;          // 20h, 21h; long forms and bits 3-2 set abort (CP p.38)
            8'b0010_0001:decode=OP_READ;
            8'b0011_00?0:decode=OP_WRITE;         // 30h, 31h (CP p.39)
            8'b0011_0001:decode=OP_WRITE;
            8'b0100_000?:decode=OP_VERIFY;        // 40h, 41h
            8'h50:decode=OP_FORMAT;
            8'b0111_????:decode=OP_SEEK;
            8'h90:decode=OP_DIAG;
            8'h91:decode=OP_INIT;
            8'hc4,8'hc5:decode=c[0] ? OP_WRITE:OP_READ;
            8'hc6:decode=OP_SETMULT;
            8'he0,8'he1,8'he2,8'he3,8'he5,8'he6:decode=OP_POWER;
            8'he4:decode=OP_RBUF;
            8'he8:decode=OP_WBUF;
            8'hec:decode=OP_IDENT;
            8'hef:decode=OP_FEAT;
            default:decode=OP_ABORT;
        endcase
        // Read and write long (22h, 23h, 32h, 33h) are aborted.
        if((c[7:4]==4'h2 || c[7:4]==4'h3) && c[1])decode=OP_ABORT;
    endfunction

    // IDENTIFY DRIVE, CP p.50-52 (ATA 9.9 table 11, p.25-28). Strings: the
    // first character in bits 15-8 of each word.
    function automatic [15:0] ident(input [7:0] w,input [17:0] cc,input la);
        ident=16'd0;
        case(w)
            8'd0:ident=16'h0c5a;
            8'd1:ident=16'(DEF_CYLS);
            8'd3:ident=16'(DEF_HEADS);
            8'd6:ident=16'(DEF_SPT);
            8'd20:ident=16'd3;     // dual ported multiple sector buffer with look-ahead
            8'd21:ident=16'd128;   // 64K in 512-byte units
            8'd22:ident=16'd4;
            8'd47:ident=16'd16;    // CP p.47: block sizes up to 16
            8'd49:ident=16'd1;     // assign alternate capable
            8'd128:ident=16'd1524;
            8'd130:ident=cc>18'hffff ? 16'hffff:cc[15:0];
            8'd132:ident={1'b0,la,14'd0};   // bit E: look-ahead reads enabled
            default:;
        endcase
        if(w>=8'd10 && w<=8'd19)ident=SERIAL[159-16*(w-8'd10) -:16];
        if(w>=8'd23 && w<=8'd26)ident=FIRMWARE[63-16*(w-8'd23) -:16];
        if(w>=8'd27 && w<=8'd46)ident=MODEL[319-16*(w-8'd27) -:16];
    endfunction

    // Sector buffer: 16 sectors (CP p.47 largest block).
    reg [15:0] buffer[0:4095];reg [15:0] ram_q;
    wire ident_we=state==S_IDENT;
    wire fill_we=state==S_FDATA && sec_rd_valid && op!=OP_VERIFY;
    wire ram_we=ident_we || fill_we || host_write_data;
    wire [11:0] ram_waddr=ident_we ? {4'd0,word_cnt}:fill_we ? {blk_k[3:0],word_cnt}:buf_ptr[11:0];
    wire [15:0] ram_wdata=ident_we ? ident(word_cnt,cur_c,lookahead):fill_we ? sec_rd_data:wdata;
    wire [11:0] ram_raddr=state==S_DRQ_IN ? buf_ptr[11:0]:{blk_k[3:0],word_cnt};
    always @(posedge clk)begin
        if(ram_we)buffer[ram_waddr]<=ram_wdata;
        ram_q<=buffer[ram_raddr];
    end

    assign sec_req_valid=state==S_FREQ || state==S_SREQ;
    assign sec_req_write=state==S_SREQ;
    assign sec_req_lba=lba;
    assign sec_rd_ready=state==S_FDATA;
    assign sec_wr_valid=state==S_SDATA;
    assign sec_wr_data=fmt ? 16'd0:ram_q;
    assign sec_done_ready=state==S_FDONE || state==S_SDONE;

    wire in_range=sn!=8'd0 && sn<=cur_s && {1'b0,head}<cur_h && 18'(cyl)<cur_c;
    wire [4:0] bsize=multi ? mult:5'd1;
    wire [4:0] next_n=left<9'(bsize) ? left[4:0]:bsize;
    wire last=left==9'd1;
    // Read value of an accepted read.
    reg [15:0] rvalue;reg rfloat,rd7,rram;
    always @*begin
        rvalue=16'd0;rfloat=0;rd7=0;rram=0;
        if(cmd_sel)begin
            if(!sel0)begin
                // ATA 7.2.13 note 6: with no Drive 1, Drive 0 clears the Drive 1 status to 00h.
                if(address==3'd0)rfloat=1;
                else if(address==3'd7)rvalue=16'd0;
                else case(address)
                    3'd1:rvalue={8'd0,err_r};3'd2:rvalue={8'd0,sc};3'd3:rvalue={8'd0,sn};
                    3'd4:rvalue={8'd0,cl};3'd5:rvalue={14'd0,ch};default:rvalue={8'd0,dh};
                endcase
            end else if(bsy)rvalue={8'd0,status};   // ATA 7.2.13: any command block register reads status
            else case(address)
                3'd0:rram=state==S_DRQ_IN;
                3'd1:rvalue={8'd0,err_r};3'd2:rvalue={8'd0,sc};3'd3:rvalue={8'd0,sn};
                3'd4:rvalue={8'd0,cl};3'd5:rvalue={14'd0,ch};3'd6:rvalue={8'd0,dh};
                default:rvalue={8'd0,status};
            endcase
        end else if(ctl_sel && address==3'd6)rvalue=sel0 ? {8'd0,status}:16'd0;
        else if(ctl_sel && address==3'd7)begin rvalue={8'd0,drive_address};rd7=1;end
        else rfloat=1;
    end

    task automatic finish(input [7:0] e);
        pending<=1;state<=S_IDLE;
        if(e!=8'd0)begin err_f<=1;err_r<=e;end
    endtask
    task automatic defaults;
        // ATA 8.1 (p.18), CP p.54: initial task file, parameters back to default.
        err_r<=8'h01;sc<=8'h01;sn<=8'h01;cl<=8'h00;ch<=2'd0;dh<=8'h00;
        cur_h<=DEF_HEADS;cur_s<=DEF_SPT;cur_c<=DEF_CYLS;mult<=5'd0;lookahead<=1;
        err_f<=0;dwf<=0;corr<=0;pending<=0;pd_enable<=0;
    endtask
    task automatic advance;   // next sector in the current translation
        if(sn>=cur_s)begin
            sn<=8'd1;
            if({1'b0,head}>=cur_h-5'd1)begin dh[3:0]<=4'd0;{ch,cl}<=cyl+10'd1;end
            else dh[3:0]<=head+4'd1;
        end else sn<=sn+8'd1;
    endtask

    always @(posedge clk)begin
        if(rsp_valid && rsp_ready)rsp_valid<=0;
        if(pend)begin
            pend<=0;rsp_valid<=1;rdata<=pend_ram ? ram_q:pend_data;rsp_float<=pend_float;rsp_d7_float<=pend_d7;
        end
        if(accept)begin
            pend<=1;pend_ram<=!write && rram;pend_data<=write ? 16'd0:rvalue;
            pend_float<=!write && rfloat;pend_d7<=!write && rd7;
        end
        index_count<=index_count>=INDEX_PERIOD-32'd1 ? 32'd0:index_count+32'd1;
        if(status_read)begin pending<=0;dwf<=0;end   // ATA 7.2.13, 7.2.6: interrupt acknowledge

        // Task file writes (ATA 7.2, CP p.24-27).
        if(task_write)case(address)
            3'd2:sc<=wdata[7:0];3'd3:sn<=wdata[7:0];3'd4:cl<=wdata[7:0];
            3'd5:ch<=wdata[1:0];3'd6:dh<=wdata[7:0];default:;
        endcase
        if(task_write && address==3'd1)feat<=wdata[7:0];
        if(ctl_write)begin srst<=wdata[2];nien<=wdata[1];end

        // Auto power-down (CP p.49): units of five seconds after the last command.
        if(pd_enable && !standby && state==S_IDLE)begin
            if(pd_clocks>=PD_UNIT_CLOCKS-32'd1)begin
                pd_clocks<=0;
                if(pd_count>=pd_units-8'd1)begin standby<=1;pd_count<=0;end else pd_count<=pd_count+8'd1;
            end else pd_clocks<=pd_clocks+32'd1;
        end

        case(state)
            S_POWERON:if(count>=POWER_ON_CLOCKS)begin defaults;state<=S_IDLE;end else count<=count+32'd1;
            S_RESET:if(!srst)begin
                if(count>=RESET_CLOCKS)begin defaults;state<=S_IDLE;end else count<=count+32'd1;
            end
            S_BUSY:if(count[7:0]>=BUSY_N-8'd1)begin
                count<=0;
                if(!drdy && op!=OP_DIAG && op!=OP_INIT)finish(E_ABRT);  // ATA 7.2.9 ABRT: not ready
                else case(op)
                    OP_READ,OP_VERIFY,OP_WRITE:begin
                        if(multi && mult==5'd0)finish(E_ABRT);   // ATA 9.17, 9.30; CP p.45-46
                        else begin standby<=0;blk_n<=next_n;blk_k<=0;fmt<=0;state<=S_CALC1;end
                    end
                    OP_FORMAT:begin standby<=0;fmt<=1;buf_ptr<=0;words_end<=13'd256;end_after<=0;state<=S_DRQ_OUT;end
                    OP_WBUF:begin buf_ptr<=0;words_end<=13'd256;end_after<=1;state<=S_DRQ_OUT;end
                    OP_RBUF:begin buf_ptr<=0;words_end<=13'd256;end_after<=1;pending<=1;state<=S_DRQ_IN;end
                    OP_IDENT:begin word_cnt<=0;state<=S_IDENT;end
                    OP_SEEK:begin standby<=0;finish(18'(cyl)<cur_c ? 8'd0:E_IDNF);end   // CP p.43
                    OP_RECAL:begin standby<=0;cl<=8'd0;ch<=2'd0;finish(8'd0);end      // CP p.37
                    OP_DIAG:begin   // CP p.43-44, ATA 9.7: code 01h, registers to initial values
                        sc<=8'h01;sn<=8'h01;cl<=8'h00;ch<=2'd0;dh<=8'h00;finish(8'd0);err_r<=8'h01;
                    end
                    OP_INIT:begin   // ATA 9.12, CP p.44: not checked until an access
                        cur_s<=sc;cur_h<={1'b0,head}+5'd1;div_d<=13'(sc)*13'({1'b0,head}+5'd1);
                        div_rem<=0;div_quo<=TOTAL;div_i<=5'd18;state<=S_DIV;
                    end
                    OP_SETMULT:begin   // CP p.47: 1, 2, 4, 8 and 16; 0 disables
                        if(sc==8'd0 || sc==8'd1 || sc==8'd2 || sc==8'd4 || sc==8'd8 || sc==8'd16)begin
                            mult<=sc[4:0];finish(8'd0);
                        end else begin mult<=5'd0;finish(E_ABRT);end
                    end
                    OP_FEAT:begin      // CP p.52: AAh enables, 55h disables look-ahead reads
                        if(feat==8'haa)begin lookahead<=1;finish(8'd0);end
                        else if(feat==8'h55)begin lookahead<=0;finish(8'd0);end
                        else finish(E_ABRT);
                    end
                    OP_POWER:begin     // CP p.48-50
                        case(cmd)
                            3'd0,3'd2:standby<=1;
                            3'd1,3'd3:standby<=0;
                            3'd5:sc<=standby ? 8'h00:8'hff;
                            default:standby<=1;   // E6h sleep
                        endcase
                        if(cmd[2:1]==2'd1)begin
                            pd_enable<=sc!=8'd0;pd_units<=sc<8'd12 ? 8'd12:sc>8'd220 ? 8'd220:sc;pd_count<=0;pd_clocks<=0;
                        end
                        finish(8'd0);
                        if(cmd==3'd6)state<=S_SLEEP;
                    end
                    default:finish(E_ABRT);
                endcase
            end else count<=count+32'd1;
            S_DIV:begin   // current cylinders = capacity / (heads * sectors)
                if(div_d==13'd0)begin cur_c<=0;finish(8'd0);end
                else if(div_i==5'd0)begin cur_c<=div_quo;finish(8'd0);end
                else begin
                    if({div_rem,div_quo[17]}>=14'(div_d))begin
                        div_rem<=13'({div_rem,div_quo[17]}-14'(div_d));div_quo<={div_quo[16:0],1'b1};
                    end else begin div_rem<={div_rem[11:0],div_quo[17]};div_quo<={div_quo[16:0],1'b0};end
                    div_i<=div_i-5'd1;
                end
            end
            S_CALC1:begin prod<=15'(cyl)*15'(cur_h)+15'(head);state<=S_CALC2;end
            S_CALC2:begin
                lba<=28'(prod)*28'(cur_s)+(fmt ? 28'd0:28'(sn)-28'd1);
                if(op==OP_WRITE)begin buf_ptr<=0;words_end<={blk_n,8'd0};end_after<=0;state<=S_DRQ_OUT;end
                else state<=S_SECTOR;
            end
            S_SECTOR:begin
                if(fmt ? !({1'b0,head}<cur_h && 18'(cyl)<cur_c && cur_s!=8'd0):!in_range)begin
                    // ATA 9.18, 9.32; CP p.38-42: ID not found
                    if(op==OP_READ && blk_k!=5'd0)begin
                        err_f<=1;err_r<=E_IDNF;buf_ptr<=0;words_end<={blk_k,8'd0};end_after<=1;pending<=1;state<=S_DRQ_IN;
                    end else finish(E_IDNF);
                end else begin
                    word_cnt<=0;state<=(op==OP_WRITE || fmt) ? S_SREQ:S_FREQ;
                end
            end
            S_FREQ:if(sec_req_ready)begin word_cnt<=0;state<=S_FDATA;end
            S_FDATA:if(sec_rd_valid)begin
                word_cnt<=word_cnt+8'd1;
                if(word_cnt==8'd255)state<=S_FDONE;
            end
            S_FDONE:if(sec_done_valid)begin
                if(sec_done_error==2'd0 || sec_done_error==2'd2)begin
                    if(sec_done_error==2'd2)corr<=1;   // ATA 7.2.13 CORR: the transfer goes on
                    left<=left-9'd1;sc<=sc-8'd1;
                    if(!last)begin advance;lba<=lba+28'd1;end
                    blk_k<=blk_k+5'd1;
                    if(op==OP_VERIFY)begin if(last)finish(8'd0);else state<=S_SECTOR;end
                    else if(blk_k+5'd1==blk_n || last)begin
                        buf_ptr<=0;words_end<={blk_k+5'd1,8'd0};end_after<=last;pending<=1;state<=S_DRQ_IN;
                    end else state<=S_SECTOR;
                end else begin
                    // ATA 9.18: the read ends at the sector in error, its data in the buffer.
                    if(op==OP_VERIFY)finish(sec_done_error==2'd3 ? E_IDNF:E_UNC);
                    else if(sec_done_error==2'd3 && blk_k==5'd0)finish(E_IDNF);
                    else begin
                        err_f<=1;err_r<=sec_done_error==2'd3 ? E_IDNF:E_UNC;buf_ptr<=0;
                        words_end<=sec_done_error==2'd3 ? {blk_k,8'd0}:{blk_k+5'd1,8'd0};
                        end_after<=1;pending<=1;state<=S_DRQ_IN;
                    end
                end
            end
            S_DRQ_IN:if(host_read_data)begin
                buf_ptr<=buf_ptr+13'd1;
                if(buf_ptr+13'd1==words_end)begin
                    if(end_after)state<=S_IDLE;
                    else begin blk_n<=next_n;blk_k<=0;state<=S_SECTOR;end
                end
            end
            S_DRQ_OUT:if(host_write_data)begin
                buf_ptr<=buf_ptr+13'd1;
                if(buf_ptr+13'd1==words_end)begin
                    if(op==OP_WBUF)finish(8'd0);
                    else if(fmt)begin blk_k<=0;fmt_left<=cur_s;state<=S_CALC1;end
                    else begin blk_k<=0;state<=S_SECTOR;end
                end
            end
            S_SREQ:if(sec_req_ready)begin word_cnt<=0;state<=S_SLOAD;end
            S_SLOAD:state<=S_SDATA;
            S_SDATA:if(sec_wr_ready)begin
                word_cnt<=word_cnt+8'd1;
                state<=word_cnt==8'd255 ? S_SDONE:S_SLOAD;
            end
            S_SDONE:if(sec_done_valid)begin
                if(sec_done_error==2'd1)begin dwf<=1;finish(E_ABRT);end   // ATA 7.2.9 ABRT: write fault
                else if(sec_done_error==2'd3)finish(E_IDNF);
                else if(fmt)begin
                    // CP p.40-42: every sector of the logical track filled with zeroes.
                    lba<=lba+28'd1;fmt_left<=fmt_left-8'd1;
                    if(fmt_left==8'd1)finish(8'd0);else begin word_cnt<=0;state<=S_SREQ;end
                end else begin
                    left<=left-9'd1;sc<=sc-8'd1;
                    if(!last)begin advance;lba<=lba+28'd1;end
                    blk_k<=blk_k+5'd1;
                    if(last)finish(8'd0);
                    else if(blk_k+5'd1==blk_n)begin
                        blk_n<=left-9'd1<9'(bsize) ? 5'(left-9'd1):bsize;
                        buf_ptr<=0;words_end<=left-9'd1<9'(bsize) ? {5'(left-9'd1),8'd0}:{bsize,8'd0};
                        pending<=1;state<=S_DRQ_OUT;
                    end else state<=S_SECTOR;
                end
            end
            S_IDENT:begin
                word_cnt<=word_cnt+8'd1;
                if(word_cnt==8'd255)begin buf_ptr<=0;words_end<=13'd256;end_after<=1;pending<=1;state<=S_DRQ_IN;end
            end
            default:;   // S_IDLE, S_SLEEP
        endcase

        // A command (ATA 9, CP p.36): accepted with BSY=0; abandons a data transfer.
        if(cmd_write)begin
            cmd<=wdata[2:0];op<=decode(wdata[7:0]);multi<=wdata[7:4]==4'hc;
            left<=sc==8'd0 ? 9'd256:{1'b0,sc};
            pending<=0;err_f<=0;dwf<=0;corr<=0;err_r<=8'h00;count<=0;pd_clocks<=0;pd_count<=0;
            state<=S_BUSY;
        end
        // SRST holds the drive reset (ATA 7.2.6, 8.1; CP p.31, p.54).
        if(srst && state!=S_POWERON)begin state<=S_RESET;count<=0;pending<=0;end
        if(state==S_SLEEP && srst)standby<=1;   // CP p.50: wakes into standby
        if(host_reset)begin
            state<=S_RESET;count<=0;srst<=0;nien<=0;pending<=0;
            if(state==S_SLEEP)standby<=1;
        end
        if(reset)begin
            state<=S_POWERON;count<=0;srst<=0;nien<=0;standby<=0;pd_enable<=0;pd_clocks<=0;pd_count<=0;pd_units<=0;
            pend<=0;rsp_valid<=0;rdata<=0;rsp_float<=0;rsp_d7_float<=0;pending<=0;index_count<=0;
            err_r<=0;sc<=0;sn<=0;cl<=0;ch<=0;dh<=0;err_f<=0;dwf<=0;corr<=0;op<=OP_ABORT;cmd<=0;multi<=0;
            cur_h<=DEF_HEADS;cur_s<=DEF_SPT;cur_c<=DEF_CYLS;mult<=0;lookahead<=1;left<=0;blk_n<=0;blk_k<=0;
            buf_ptr<=0;words_end<=0;word_cnt<=0;end_after<=0;lba<=0;prod<=0;fmt<=0;fmt_left<=0;
            div_rem<=0;div_quo<=0;div_d<=0;div_i<=0;feat<=0;pend_ram<=0;pend_data<=0;pend_float<=0;pend_d7<=0;
        end
    end
endmodule
