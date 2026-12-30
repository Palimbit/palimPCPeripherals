// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// Self-checking bench for palim_f82c206. The expected values come from the
// OPTi 82C206 data sheet (and the 8237A, 8259A, 8254 and MC146818A sheets
// where it defers to them), written out here independently of the RTL; see
// docs/f82c206.md. Every check prints PASS or FAIL with its name; any
// failure ends with $fatal. Run by tools/run_f82c206_tests.py.
`timescale 1ns/1ns
module f82c206_tb;
    reg clk=0;always #5 clk=!clk;
    reg reset=1;
    reg sys_en=1,osc_en=0;
    reg [1:0] sysdiv=0;
    reg tmrclk_ce=0,osci_ce=0;
    reg pwrgd=1,psrst_n=1,test=0,ack_n=1;
    reg [9:0] xa=0;reg [7:0] xd=0;
    reg xior_n=1,xiow_n=1,inta_n=1,as=0;
    reg hlda=0,hlda_en=1;
    reg [7:0] dreq=0;
    reg iochrdy=1;
    reg [15:0] irq=0;
    reg gate2=0;
    reg [6:0] img_addr=0;reg img_we=0;reg [7:0] img_wdata=0;
    wire sysclk_ce=sys_en && sysdiv==2'd1;
    always @(posedge clk) sysdiv<=sysdiv+2'd1;   // SYSCLK = clk/4
    always @(posedge clk) osci_ce<=osc_en;

    wire [8:0] xa_o,xa_oe;wire [7:0] xd_o;wire xd_oe;
    wire xior_n_o,xiow_n_o,xcmd_oe,dmamemr_n,dmamemw_n,dmamem_oe;
    wire hrq;wire [7:0] dack_n;wire tc,adstb8,adstb16,aen8_n,aen16_n;
    wire [23:17] a_o;wire a_oe,xa16_o,xa16_oe,iochrdy_oe,intr,out1,out2;
    wire [7:0] img_rdata;wire cmos_write;
    palim_f82c206 dut(.clk(clk),.reset(reset),.sysclk_ce(sysclk_ce),.tmrclk_ce(tmrclk_ce),.osci_ce(osci_ce),
        .pwrgd(pwrgd),.psrst_n(psrst_n),.test(test),.ack_n(ack_n),
        .xa_i(xa),.xa_o(xa_o),.xa_oe(xa_oe),.xd_i(xd),.xd_o(xd_o),.xd_oe(xd_oe),
        .xior_n_i(xior_n),.xiow_n_i(xiow_n),.xior_n_o(xior_n_o),.xiow_n_o(xiow_n_o),.xcmd_oe(xcmd_oe),
        .dmamemr_n(dmamemr_n),.dmamemw_n(dmamemw_n),.dmamem_oe(dmamem_oe),
        .hrq(hrq),.hlda(hlda),.dreq(dreq),.dack_n(dack_n),.tc(tc),.adstb8(adstb8),.adstb16(adstb16),
        .aen8_n(aen8_n),.aen16_n(aen16_n),.a_o(a_o),.a_oe(a_oe),.xa16_o(xa16_o),.xa16_oe(xa16_oe),
        .iochrdy_i(iochrdy),.iochrdy_oe(iochrdy_oe),.irq(irq),.inta_n(inta_n),.intr(intr),
        .gate2(gate2),.out1(out1),.out2(out2),.as(as),
        .img_addr(img_addr),.img_we(img_we),.img_wdata(img_wdata),.img_rdata(img_rdata),.cmos_write(cmos_write));

    integer checks=0,failures=0;
    task check(input cond,input [8*64-1:0] name);
        begin
            checks=checks+1;
            if(cond)$display("PASS: %0s",name);
            else begin failures=failures+1;$display("FAIL: %0s",name); end
        end
    endtask
    task checkv(input [31:0] got,input [31:0] exp,input [8*64-1:0] name);
        begin
            checks=checks+1;
            if(got===exp)$display("PASS: %0s",name);
            else begin failures=failures+1;$display("FAIL: %0s (got %h expected %h)",name,got,exp); end
        end
    endtask

    // ------------------------------------------------------------------
    // CPU bus
    task clocks(input integer n); repeat(n) @(posedge clk); endtask
    task iow(input [9:0] a,input [7:0] d);
        begin
            @(negedge clk) xa=a;xd=d;
            @(negedge clk) xiow_n=0;
            clocks(4);
            @(negedge clk) xiow_n=1;
            @(negedge clk) xa=10'h3FF;
            clocks(1);
        end
    endtask
    reg [7:0] rdv;reg rdoe;
    task ior(input [9:0] a,output [7:0] d);
        begin
            @(negedge clk) xa=a;
            @(negedge clk) xior_n=0;
            clocks(3);
            @(negedge clk) begin d=xd_o;rdoe=xd_oe; end
            xior_n=1;
            @(negedge clk) xa=10'h3FF;
            clocks(1);
        end
    endtask
    function [7:0] rd(input dummy); rd=rdv; endfunction
    reg [7:0] vec;reg vec_oe;
    task inta_cycle(output [7:0] v);
        begin
            @(negedge clk) inta_n=0;clocks(3);
            @(negedge clk) inta_n=1;clocks(2);
            @(negedge clk) inta_n=0;clocks(3);
            @(negedge clk) begin v=xd_o;vec_oe=xd_oe; end
            inta_n=1;clocks(2);
        end
    endtask
    // Port 70h as the chipset drives it: ASRTC during the write, the index
    // latched on its falling edge.
    task rtc_index(input [7:0] i);
        begin
            @(negedge clk) xa=10'h070;xd=i;
            @(negedge clk) begin xiow_n=0;as=1; end
            clocks(3);
            @(negedge clk) begin xiow_n=1;as=0; end
            clocks(2);
        end
    endtask
    task rtc_wr(input [7:0] i,input [7:0] d); begin rtc_index(i);iow(10'h071,d); end endtask
    task rtc_rd(input [7:0] i,output [7:0] d); begin rtc_index(i);ior(10'h071,d); end endtask
    task tmr(input integer n);
        integer k;
        for(k=0;k<n;k=k+1) begin @(negedge clk) tmrclk_ce=1;@(negedge clk) tmrclk_ce=0;clocks(1); end
    endtask

    // Chipset: HLDA follows HRQ two clocks later.
    reg hq1;
    always @(posedge clk) begin hq1<=hrq && hlda_en;hlda<=hq1 && hrq; end

    // ------------------------------------------------------------------
    // DMA transfer monitor: physical address and channel at the end of each
    // command, built from the pins as the board would latch them.
    reg [7:0] lat8=0,lat16=0;
    always @(posedge clk) begin
        if(adstb8)lat8<=xd_o;
        if(adstb16)lat16<=xd_o;
    end
    reg memr_q=0,memw_q=0,ior_q=0,iow_q=0;
    integer nx=0,n_hrq=0,n_adstb=0,cmd_len=0,cmd_cnt=0,last_cmd_len=0;
    reg [23:0] xaddr[0:63];reg [2:0] xch[0:63];reg xwr[0:63];reg xtc[0:63];reg xio_ok[0:63];
    reg tc_seen=0,hrq_q=0,adstb_q=0;
    function [2:0] chan(input [7:0] dn);
        integer k;
        begin chan=3'd4;for(k=0;k<8;k=k+1) if(!dn[k] && k!=4)chan=k; end
    endfunction
    wire [23:0] phys=!aen8_n ? {a_o,xa16_o,lat8,xa_o[7:0]}:{a_o,lat16,xa_o[8:1],1'b0};
    always @(posedge clk) begin
        memr_q<=!dmamemr_n && dmamem_oe;memw_q<=!dmamemw_n && dmamem_oe;
        ior_q<=!xior_n_o && xcmd_oe;iow_q<=!xiow_n_o && xcmd_oe;
        hrq_q<=hrq;if(hrq && !hrq_q)n_hrq=n_hrq+1;
        adstb_q<=adstb8 || adstb16;if((adstb8 || adstb16) && !adstb_q)n_adstb=n_adstb+1;
        if(tc)tc_seen<=1;
        if(!dmamemr_n && dmamem_oe)cmd_len=cmd_len+1;
        if((memr_q && dmamemr_n) || (memw_q && dmamemw_n)) begin
            last_cmd_len=cmd_len;cmd_len=0;
            if(nx<64) begin
                xaddr[nx]=phys;xch[nx]=chan(dack_n);xwr[nx]=memw_q;xtc[nx]=tc_seen;
                xio_ok[nx]=memw_q ? ior_q:iow_q;
            end
            nx=nx+1;tc_seen<=0;
        end
    end
    task clear_mon; begin nx=0;n_hrq=0;n_adstb=0; end endtask
    task wait_idle(input integer limit);
        integer k;
        begin k=0;while((hrq || hlda) && k<limit) begin clocks(1);k=k+1; end clocks(20); end
    endtask

    // ------------------------------------------------------------------
    // Expected models
    function [7:0] bcd_inc(input [7:0] v); bcd_inc=v[3:0]==4'd9 ? {v[7:4]+4'd1,4'd0}:v+8'd1; endfunction

    integer i,j,t0,t1,n;
    reg [7:0] v,v2;
    reg [15:0] w;
    reg [23:0] e;
    initial begin
        clocks(5);reset=0;clocks(5);

        // ==============================================================
        // Configuration register (206 p.15-16)
        iow(10'h022,8'h01);ior(10'h023,rdv);checkv(rdv,8'hC0,"config reset value C0h");
        iow(10'h023,8'h7E);ior(10'h023,rdv);checkv(rdv,8'h7E,"config read-back");
        iow(10'h022,8'h20);ior(10'h023,rdv);check(!rdoe,"config other index not driven");
        iow(10'h023,8'h55);iow(10'h022,8'h01);ior(10'h023,rdv);checkv(rdv,8'h7E,"config other index ignored");
        ior(10'h022,rdv);check(!rdoe,"config index port not driven on read");
        iow(10'h023,8'hC0);
        // CPU access wait states: 4 SYSCLK at reset value.
        begin : waits
            integer lo;clocks(40);lo=0;
            fork
                ior(10'h021,rdv);
                begin repeat(40) begin @(posedge clk); if(iochrdy_oe)lo=lo+1; end end
            join
            check(lo>=13 && lo<=16,"IOCHRDY low 4 SYSCLK on access");
            iow(10'h022,8'h01);iow(10'h023,8'h00);clocks(40);lo=0;
            fork
                ior(10'h021,rdv);
                begin repeat(40) begin @(posedge clk); if(iochrdy_oe)lo=lo+1; end end
            join
            check(lo>=1 && lo<=4,"IOCHRDY low 1 SYSCLK with bits 7-6 = 00");
            iow(10'h023,8'hC0);
        end

        // ==============================================================
        // Page registers (206 p.21 table 4-5)
        for(i=0;i<16;i=i+1)iow(10'h080+i,8'h11*i+8'h05);
        n=0;for(i=0;i<16;i=i+1) begin ior(10'h080+i,rdv);if(rdv!==((8'h11*i+8'h05) & 8'hFF))n=n+1; end
        checkv(n,0,"page registers 80h-8Fh read-back");
        ior(10'h070,rdv);check(!rdoe,"port 70h not decoded");
        ior(10'h061,rdv);check(!rdoe,"port 61h not decoded");
        ior(10'h171,rdv);check(!rdoe,"XA8 set: not decoded");
        ack_n=0;ior(10'h080,rdv);check(!rdoe,"ACK# low disables the decoder");ack_n=1;

        // ==============================================================
        // DMA registers (206 p.16-25)
        ior(10'h00F,rdv);checkv(rdv,8'hFF,"DMA8 mask after reset");
        ior(10'h0DE,rdv);checkv(rdv,8'hFF,"DMA16 mask after reset");
        ior(10'h008,rdv);checkv(rdv,8'h00,"DMA8 status after reset");
        iow(10'h00C,0);iow(10'h004,8'h34);iow(10'h004,8'h12);iow(10'h005,8'h78);iow(10'h005,8'h56);
        iow(10'h00C,0);ior(10'h004,v);ior(10'h004,v2);checkv({v2,v},16'h1234,"DMA8 ch2 address read-back");
        ior(10'h005,v);ior(10'h005,v2);checkv({v2,v},16'h5678,"DMA8 ch2 count read-back");
        ior(10'h00C,rdv);ior(10'h004,v);checkv(v,8'h12,"read of 0Ch sets the byte pointer");
        iow(10'h00C,0);
        for(i=0;i<4;i=i+1)iow(10'h00B,{6'b010000+i[5:0]*6'd5,i[1:0]});
        ior(10'h00E,rdv);n=0;
        for(i=0;i<4;i=i+1) begin ior(10'h00B,rdv);if(rdv!=={6'b010000+i[5:0]*6'd5,2'b11})n=n+1; end
        checkv(n,0,"DMA8 mode registers read in order with bits 1-0 = 11");
        ior(10'h00E,rdv);ior(10'h00B,rdv);checkv(rdv,{6'b010000,2'b11},"clear mode counter restarts at channel 0");
        iow(10'h008,8'h14);ior(10'h00A,rdv);checkv(rdv,8'h14,"DMA8 command read at 0Ah");
        iow(10'h009,8'h05);ior(10'h009,rdv);checkv(rdv,8'hF2,"request register read, bits 7-4 = 1");
        iow(10'h009,8'h01);
        iow(10'h00F,8'h05);ior(10'h00F,rdv);checkv(rdv,8'hF5,"write all mask bits");
        iow(10'h00E,0);ior(10'h00F,rdv);checkv(rdv,8'hF0,"clear mask register");
        iow(10'h00A,8'h07);ior(10'h00F,rdv);checkv(rdv,8'hF8,"single mask bit set");
        iow(10'h00D,0);ior(10'h00F,rdv);checkv(rdv,8'hFF,"master clear sets the masks");
        ior(10'h00A,rdv);checkv(rdv,8'h00,"master clear clears the command");
        iow(10'h0D8,0);iow(10'h0C4,8'hCD);iow(10'h0C5,8'hAB);
        iow(10'h0D9,0);ior(10'h0C4,v);ior(10'h0C4,v2);checkv({v2,v},16'hABCD,"DMA16 ch1: XA0 ignored");
        iow(10'h0D6,8'hC0);iow(10'h0D4,8'h00);                 // channel 4 cascade, unmasked
        ior(10'h0DE,rdv);checkv(rdv,8'hFE,"DMA16 channel 4 unmasked");

        // ==============================================================
        // DMA8 single read transfer, address wrap inside the page, TC, mask.
        iow(10'h083,8'h12);                                   // page of channel 1
        iow(10'h00C,0);iow(10'h002,8'hFE);iow(10'h002,8'hFF);iow(10'h003,8'h03);iow(10'h003,8'h00);
        iow(10'h00B,8'h49);                                   // single, increment, read, ch1
        iow(10'h00A,8'h01);
        clear_mon;dreq[1]=1;
        wait(nx>=4);dreq[1]=0;wait_idle(2000);
        checkv(nx,4,"DMA8 single: four transfers for count 3");
        checkv(n_hrq,4,"DMA8 single: HRQ released after every transfer");
        checkv({xaddr[0],xaddr[1],xaddr[2],xaddr[3]},{24'h12FFFE,24'h12FFFF,24'h120000,24'h120001},
               "DMA8 page and address wrap inside 64K");
        check(xch[0]==1 && xch[3]==1,"DMA8 DACK1 during transfers");
        check(!xwr[0] && xio_ok[0] && xio_ok[3],"DMA8 read transfer: DMAMEMR# with XIOW#");
        check(!xtc[2] && xtc[3],"DMA8 TC on the last transfer only");
        ior(10'h008,rdv);checkv(rdv[3:0],4'b0010,"DMA8 status TC bit 1");
        ior(10'h008,rdv);checkv(rdv[3:0],4'b0000,"status read clears TC bits");
        ior(10'h00F,rdv);checkv(rdv[1],1'b1,"mask set at TC without auto-init");
        iow(10'h00C,0);ior(10'h003,v);ior(10'h003,v2);checkv({v2,v},16'hFFFF,"DMA single transfer count ends at FFFFh");

        // Block write, decrement, auto-init, software request.
        iow(10'h081,8'h56);
        iow(10'h00C,0);iow(10'h004,8'h01);iow(10'h004,8'h01);iow(10'h005,8'h02);iow(10'h005,8'h00);
        iow(10'h00B,8'hB6);iow(10'h00A,8'h02);                // block, decrement, auto-init, write, ch2
        clear_mon;iow(10'h009,8'h06);
        wait(nx>=3);wait_idle(2000);
        checkv(nx,3,"DMA8 block: three transfers");
        checkv(n_hrq,1,"DMA8 block: one HRQ for the block");
        checkv({xaddr[0],xaddr[1],xaddr[2]},{24'h560101,24'h560100,24'h5600FF},"DMA8 block decrement addresses");
        checkv(n_adstb,2,"ADSTB8 only when A15-A8 change");
        check(xwr[0] && xio_ok[0],"DMA8 write transfer: XIOR# with DMAMEMW#");
        iow(10'h00C,0);ior(10'h004,v);ior(10'h004,v2);checkv({v2,v},16'h0101,"auto-init reloads the address");
        ior(10'h005,v);ior(10'h005,v2);checkv({v2,v},16'h0002,"auto-init reloads the count");
        ior(10'h00F,rdv);checkv(rdv[2],1'b0,"auto-init leaves the mask clear");
        ior(10'h009,rdv);checkv(rdv[2],1'b0,"TC clears the software request");

        // Demand mode: stops when DREQ drops, resumes when it returns.
        iow(10'h082,8'h00);
        iow(10'h00C,0);iow(10'h006,8'h00);iow(10'h006,8'h10);iow(10'h007,8'h09);iow(10'h007,8'h00);
        iow(10'h00B,8'h0B);iow(10'h00A,8'h03);               // demand, increment, read, ch3
        clear_mon;dreq[3]=1;wait(nx>=3);dreq[3]=0;wait_idle(2000);
        n=nx;
        check(n>=3 && n<=4 && !hrq,"DMA8 demand: stops when DREQ drops");
        iow(10'h00C,0);ior(10'h007,v);ior(10'h007,v2);checkv({v2,v},16'h0009-n,"DMA8 demand: count of the transfers done");
        dreq[3]=1;wait(nx>=10);dreq[3]=0;wait_idle(2000);
        checkv(nx,10,"DMA8 demand: resumes and ends at TC");
        checkv(n_hrq,2,"DMA8 demand: one HRQ per burst");
        checkv(xaddr[9],24'h001009,"DMA8 demand: last address");

        // Cascade: channel 4 masked, a DMA8 request does not reach HRQ.
        iow(10'h0D4,8'h04);
        iow(10'h00C,0);iow(10'h000,8'h00);iow(10'h000,8'h00);iow(10'h001,8'h00);iow(10'h001,8'h00);
        iow(10'h00B,8'h48);iow(10'h00A,8'h00);clear_mon;dreq[0]=1;clocks(200);
        check(!hrq && nx==0,"DMA8 request held off while channel 4 is masked");
        iow(10'h0D4,8'h00);wait(nx>=1);dreq[0]=0;wait_idle(2000);
        checkv(nx,1,"DMA8 through the channel 4 cascade");

        // Priority: fixed and rotating, four channels requesting at once.
        for(j=0;j<2;j=j+1) begin
            iow(10'h00D,0);iow(10'h008,j ? 8'h10:8'h00);
            for(i=0;i<4;i=i+1) begin
                iow(10'h00C,0);iow(10'h000+2*i,8'h00);iow(10'h000+2*i,8'h00);
                iow(10'h001+2*i,8'h01);iow(10'h001+2*i,8'h00);iow(10'h00B,8'h48+i);
            end
            clear_mon;dreq[3:0]=4'hF;iow(10'h00F,8'h00);
            wait(nx>=8);dreq[3:0]=0;wait_idle(4000);
            if(j==0)checkv({xch[0],xch[1],xch[2],xch[3],xch[4],xch[5],xch[6],xch[7]},
                           {3'd0,3'd0,3'd1,3'd1,3'd2,3'd2,3'd3,3'd3},"DMA8 fixed priority order");
            else checkv({xch[0],xch[1],xch[2],xch[3],xch[4],xch[5],xch[6],xch[7]},
                        {3'd0,3'd1,3'd2,3'd3,3'd0,3'd1,3'd2,3'd3},"DMA8 rotating priority order");
        end
        iow(10'h00D,0);iow(10'h008,8'h00);

        // DMA16 block read on channel 5: A16-A1 from the word address, page
        // bits 7-1 on A23-A17, XA0 and XA16 off, AEN16# and ADSTB16.
        iow(10'h08B,8'h35);
        iow(10'h0D8,0);iow(10'h0C4,8'hFE);iow(10'h0C4,8'hFF);iow(10'h0C6,8'h03);iow(10'h0C6,8'h00);
        iow(10'h0D6,8'h89);iow(10'h0D4,8'h01);
        clear_mon;dreq[5]=1;wait(nx>=1);dreq[5]=0;wait(nx>=4);wait_idle(2000);
        checkv(nx,4,"DMA16 block: four transfers");
        checkv({xaddr[0],xaddr[1],xaddr[2],xaddr[3]},{24'h35FFFC,24'h35FFFE,24'h340000,24'h340002},
               "DMA16 word addresses wrap inside 128K");
        check(xch[0]==5,"DMA16 DACK5");
        checkv(n_adstb,2,"ADSTB16 only when A16-A9 change");
        // Pin view during a 16-bit transfer.
        iow(10'h0D8,0);iow(10'h0CC,8'h10);iow(10'h0CC,8'h00);iow(10'h0CE,8'h00);iow(10'h0CE,8'h00);
        iow(10'h08A,8'h00);iow(10'h0D6,8'h4B);iow(10'h0D4,8'h03);
        clear_mon;dreq[7]=1;
        wait(!dmamemr_n);
        check(xa_oe==9'h1FE && !xa16_oe && a_oe && !aen16_n && aen8_n && !dack_n[7],"DMA16 pins: XA8-XA1, AEN16#, DACK7#");
        checkv(xa_o[8:1],8'h10,"DMA16 XA8-XA1 = word address bits 7-0");
        dreq[7]=0;wait_idle(2000);

        // Wait states and IOCHRDY: DMAMEMR# length in clk (DMA clock = 8 clk).
        iow(10'h0D8,0);iow(10'h0CC,8'h00);iow(10'h0CC,8'h00);iow(10'h0CE,8'h00);iow(10'h0CE,8'h00);
        iow(10'h0D6,8'h4B);iow(10'h0D4,8'h03);
        clear_mon;dreq[7]=1;wait(nx>=1);dreq[7]=0;wait_idle(2000);
        checkv(last_cmd_len,24,"16-bit DMA, 1 wait: DMAMEMR# for S2 + 2 S3");
        iow(10'h022,8'h01);iow(10'h023,8'hF0);
        iow(10'h0D8,0);iow(10'h0CE,8'h00);iow(10'h0CE,8'h00);iow(10'h0D6,8'h4B);iow(10'h0D4,8'h03);
        clear_mon;dreq[7]=1;wait(nx>=1);dreq[7]=0;wait_idle(2000);
        checkv(last_cmd_len,48,"16-bit DMA, 4 waits: DMAMEMR# for S2 + 5 S3");
        iow(10'h023,8'hC1);
        iow(10'h0D8,0);iow(10'h0CE,8'h00);iow(10'h0CE,8'h00);iow(10'h0D6,8'h4B);iow(10'h0D4,8'h03);
        clear_mon;dreq[7]=1;wait(nx>=1);dreq[7]=0;wait_idle(2000);
        checkv(last_cmd_len,12,"DMA clock = SYSCLK with bit 0 set");
        iow(10'h023,8'hC0);
        iow(10'h0D8,0);iow(10'h0CE,8'h00);iow(10'h0CE,8'h00);iow(10'h0D6,8'h4B);iow(10'h0D4,8'h03);
        clear_mon;dreq[7]=1;wait(!dmamemr_n);iochrdy=0;clocks(100);iochrdy=1;
        wait(nx>=1);dreq[7]=0;wait_idle(2000);
        check(last_cmd_len>=100,"IOCHRDY low extends the DMA cycle");
        // Compressed timing (command bit 3): both commands from S2, one S3.
        iow(10'h0D0,8'h08);
        iow(10'h0D8,0);iow(10'h0CE,8'h00);iow(10'h0CE,8'h00);iow(10'h0D6,8'h4B);iow(10'h0D4,8'h03);
        clear_mon;dreq[7]=1;wait(nx>=1);dreq[7]=0;wait_idle(2000);
        checkv(last_cmd_len,16,"compressed timing: one S3 fewer");
        iow(10'h0D0,8'h00);
        // Verify transfer: no commands, the count still runs.
        iow(10'h0D8,0);iow(10'h0CE,8'h01);iow(10'h0CE,8'h00);iow(10'h0D6,8'h83);iow(10'h0D4,8'h03);
        clear_mon;dreq[7]=1;clocks(400);dreq[7]=0;wait_idle(2000);
        iow(10'h0D8,0);ior(10'h0CE,v);ior(10'h0CE,v2);
        check(nx==0 && {v2,v}==16'hFFFF,"verify transfer: no commands, count to FFFFh");
        // DREQ sense (command bit 6 set: active low).
        iow(10'h0D0,8'h40);iow(10'h0DE,8'h0E);clocks(200);
        check(hrq || hlda,"DREQ active low with command bit 6");
        iow(10'h0DE,8'h0F);iow(10'h0D0,8'h00);wait_idle(2000);

        // ==============================================================
        // Interrupt controllers (206 p.25-33)
        iow(10'h020,8'h11);iow(10'h021,8'h08);iow(10'h021,8'h04);iow(10'h021,8'h01);
        iow(10'h0A0,8'h11);iow(10'h0A1,8'h70);iow(10'h0A1,8'h02);iow(10'h0A1,8'h01);
        ior(10'h021,rdv);checkv(rdv,8'h00,"ICW1 clears the mask");
        iow(10'h021,8'hFA);ior(10'h021,rdv);checkv(rdv,8'hFA,"OCW1 read-back");
        iow(10'h021,8'h00);iow(10'h0A1,8'h00);
        check(!intr,"no request, no INTR");
        irq[3]=1;clocks(3);check(intr,"IRQ3 raises INTR");
        inta_cycle(vec);checkv(vec,8'h0B,"IRQ3 vector 0Bh");check(vec_oe,"vector driven on XD");
        iow(10'h020,8'h0B);ior(10'h020,rdv);checkv(rdv,8'h08,"ISR bit 3 in service");
        check(!intr,"edge mode: a held line does not request again");
        iow(10'h020,8'h20);ior(10'h020,rdv);checkv(rdv,8'h00,"PIC EOI clears service");
        clocks(3);check(!intr,"edge mode: no request without a new edge");
        irq[3]=0;clocks(2);irq[3]=1;clocks(2);check(intr,"edge mode: a new edge requests");
        iow(10'h020,8'h0A);ior(10'h020,rdv);checkv(rdv,8'h08,"IRR read");
        inta_cycle(vec);iow(10'h020,8'h20);irq[3]=0;
        // Nesting: lower priority blocked, higher passes.
        irq[5]=1;clocks(2);inta_cycle(vec);checkv(vec,8'h0D,"IRQ5 vector");
        irq[6]=1;clocks(2);check(!intr,"lower priority blocked while IRQ5 in service");
        irq[4]=1;clocks(2);check(intr,"higher priority nests");
        inta_cycle(vec);checkv(vec,8'h0C,"IRQ4 vector");
        iow(10'h020,8'h20);iow(10'h020,8'h0B);ior(10'h020,rdv);checkv(rdv,8'h20,"non-specific EOI clears the highest");
        iow(10'h020,8'h65);ior(10'h020,rdv);checkv(rdv,8'h00,"specific EOI");
        inta_cycle(vec);checkv(vec,8'h0E,"IRQ6 after EOI");iow(10'h020,8'h20);
        irq[4]=0;irq[5]=0;irq[6]=0;clocks(2);
        // Simultaneous requests: highest wins.
        irq[7]=1;irq[1]=1;clocks(2);inta_cycle(vec);checkv(vec,8'h09,"IRQ1 before IRQ7");
        iow(10'h020,8'h20);inta_cycle(vec);checkv(vec,8'h0F,"then IRQ7");iow(10'h020,8'h20);
        irq[7]=0;irq[1]=0;clocks(2);
        // Cascade: IRQ10 through INTC2 on IR2.
        irq[10]=1;clocks(3);check(intr,"IRQ10 reaches INTR through IR2");
        inta_cycle(vec);checkv(vec,8'h72,"IRQ10 vector from the slave");
        ior(10'h020,rdv);v=rdv;ior(10'h0A0,rdv);
        iow(10'h0A0,8'h0B);ior(10'h0A0,v2);iow(10'h020,8'h0B);ior(10'h020,v);
        check(v==8'h04 && v2==8'h04,"cascade: IS2 in both controllers");
        iow(10'h0A0,8'h20);iow(10'h020,8'h20);irq[10]=0;
        // Spurious: request gone before INTA gives level 7, no ISR bit.
        irq[5]=1;clocks(2);irq[5]=0;clocks(1);
        inta_cycle(vec);checkv(vec,8'h0F,"spurious request gives level 7");
        ior(10'h020,rdv);checkv(rdv,8'h00,"spurious: IS7 not set");
        // Specific rotation (set priority) and rotate on EOI.
        iow(10'h020,8'hC3);                                   // lowest = 3
        irq[1]=1;irq[4]=1;clocks(2);inta_cycle(vec);checkv(vec,8'h0C,"set priority: IR4 above IR1");
        iow(10'h020,8'hA0);                                   // rotate on non-specific EOI: lowest = 4
        inta_cycle(vec);checkv(vec,8'h09,"rotation: IR1 next");
        iow(10'h020,8'hA0);irq[1]=0;irq[4]=0;iow(10'h020,8'hC7);
        // Special mask mode.
        irq[3]=1;clocks(2);inta_cycle(vec);irq[5]=1;clocks(2);check(!intr,"IR5 blocked by IS3");
        iow(10'h020,8'h68);iow(10'h021,8'h08);clocks(2);check(intr,"special mask mode lets IR5 in");
        iow(10'h020,8'h20);iow(10'h020,8'h0B);ior(10'h020,rdv);
        checkv(rdv,8'h08,"special mask mode: non-specific EOI skips masked IS3");
        iow(10'h020,8'h63);iow(10'h020,8'h48);iow(10'h021,8'h00);irq[3]=0;irq[5]=0;clocks(2);
        // Poll.
        irq[6]=1;clocks(2);iow(10'h020,8'h0C);ior(10'h020,rdv);checkv(rdv,8'h86,"poll word 86h");
        iow(10'h020,8'h0B);ior(10'h020,rdv);checkv(rdv,8'h40,"poll sets the ISR bit");
        iow(10'h020,8'h20);irq[6]=0;clocks(2);
        iow(10'h020,8'h0C);ior(10'h020,rdv);checkv(rdv,8'h07,"poll with nothing pending");
        // Level mode and AEOI on the slave.
        iow(10'h0A0,8'h19);iow(10'h0A1,8'h70);iow(10'h0A1,8'h02);iow(10'h0A1,8'h03);
        irq[11]=1;clocks(2);inta_cycle(vec);checkv(vec,8'h73,"slave level mode IRQ11");
        iow(10'h0A0,8'h0B);ior(10'h0A0,rdv);checkv(rdv,8'h00,"AEOI clears the slave ISR");
        iow(10'h020,8'h20);clocks(2);
        check(intr,"level mode: a held line requests again");
        inta_cycle(vec);iow(10'h020,8'h20);irq[11]=0;
        iow(10'h0A0,8'h11);iow(10'h0A1,8'h70);iow(10'h0A1,8'h02);iow(10'h0A1,8'h01);iow(10'h0A1,8'h00);
        // Slave identification must match the cascade address.
        iow(10'h0A0,8'h11);iow(10'h0A1,8'h70);iow(10'h0A1,8'h05);iow(10'h0A1,8'h01);iow(10'h0A1,8'h00);
        irq[9]=1;clocks(3);inta_cycle(vec);check(!vec_oe,"slave with another ID does not answer");
        iow(10'h020,8'h20);irq[9]=0;
        iow(10'h0A0,8'h11);iow(10'h0A1,8'h70);iow(10'h0A1,8'h02);iow(10'h0A1,8'h01);iow(10'h0A1,8'h00);
        clocks(2);
        // ICW1 needs a new edge.
        irq[3]=1;clocks(2);iow(10'h020,8'h11);iow(10'h021,8'h08);iow(10'h021,8'h04);iow(10'h021,8'h01);
        clocks(2);check(!intr,"ICW1 resets the edge sense");irq[3]=0;
        // A level in service without EOI does not block the lower ones after
        // a new initialisation (a CPU reset inside the keyboard handler).
        irq[1]=1;clocks(3);inta_cycle(vec);irq[1]=0;clocks(2);
        irq[6]=1;clocks(3);check(!intr,"IRQ1 in service blocks IRQ6");irq[6]=0;clocks(2);
        iow(10'h020,8'h11);iow(10'h021,8'h08);iow(10'h021,8'h04);iow(10'h021,8'h01);iow(10'h021,8'h00);
        irq[6]=1;clocks(3);check(intr,"ICW1 clears the in-service register");
        if(intr) begin inta_cycle(vec);iow(10'h020,8'h20); end irq[6]=0;clocks(2);
        // RESET clears the masks.
        iow(10'h021,8'hFF);reset=1;clocks(2);reset=0;ior(10'h021,rdv);checkv(rdv,8'h00,"RESET clears the PIC mask");
        iow(10'h020,8'h11);iow(10'h021,8'h08);iow(10'h021,8'h04);iow(10'h021,8'h01);
        iow(10'h0A0,8'h11);iow(10'h0A1,8'h70);iow(10'h0A1,8'h02);iow(10'h0A1,8'h01);
        iow(10'h021,8'h00);iow(10'h0A1,8'h00);

        // ==============================================================
        // Counter/timer (206 p.33-38; 8254)
        // Mode 0, counter 2, N = 5: OUT low at the write, high N+1 pulses later.
        gate2=1;iow(10'h043,8'hB0);check(!out2,"mode 0: OUT low after the control word");
        iow(10'h042,8'h05);iow(10'h042,8'h00);
        n=0;while(!out2 && n<20) begin tmr(1);n=n+1; end
        checkv(n,6,"mode 0: OUT high N+1 pulses after the count");
        iow(10'h042,8'h03);check(!out2,"mode 0: writing a count sets OUT low");tmr(2);
        gate2=0;tmr(5);check(!out2,"mode 0: GATE low stops the count");
        iow(10'h042,8'h00);tmr(1);gate2=1;
        n=0;while(!out2 && n<20) begin tmr(1);n=n+1; end
        checkv(n,3,"mode 0: counts on after GATE");
        // Mode 1: one-shot from a GATE2 trigger.
        gate2=0;iow(10'h043,8'hB2);iow(10'h042,8'h04);iow(10'h042,8'h00);tmr(3);
        check(out2,"mode 1: OUT high before the trigger");
        gate2=1;tmr(1);check(!out2,"mode 1: OUT low after the trigger");
        n=0;while(!out2 && n<20) begin tmr(1);n=n+1; end
        checkv(n,4,"mode 1: one-shot N pulses");
        gate2=0;tmr(1);gate2=1;tmr(2);gate2=0;tmr(1);gate2=1;
        n=0;while(!out2 && n<20) begin tmr(1);n=n+1; end
        checkv(n,5,"mode 1: retrigger: trigger pulse plus N");
        // Mode 2 on counter 1 (OUT1): period N, low for one pulse.
        iow(10'h043,8'h54);iow(10'h041,8'h04);
        tmr(1);t0=0;n=0;for(i=0;i<16;i=i+1) begin tmr(1);if(!out1)n=n+1; end
        checkv(n,4,"mode 2: one low pulse every N");
        iow(10'h043,8'h54);iow(10'h041,8'h03);n=0;
        for(i=0;i<9;i=i+1) begin tmr(1);if(!out1) begin n=n+1;if(n==1)t0=i; end end
        check(n==3 && t0==2,"mode 2: OUT low N pulses after the write");
        // Mode 3 on counter 2: odd and even counts; GATE low forces OUT high.
        gate2=1;iow(10'h043,8'hB6);iow(10'h042,8'h05);iow(10'h042,8'h00);tmr(1);
        begin : m3
            reg [9:0] seq;
            for(i=0;i<10;i=i+1) begin seq[9-i]=out2;tmr(1); end
            checkv(seq,10'b1110011100,"PIT mode 3 odd count: high 3 low 2");
            iow(10'h043,8'hB6);iow(10'h042,8'h04);iow(10'h042,8'h00);tmr(1);
            for(i=0;i<8;i=i+1) begin seq[9-i]=out2;tmr(1); end
            checkv(seq[9:2],8'b11001100,"PIT mode 3 even count: high 2 low 2");
        end
        while(out2)tmr(1);gate2=0;clocks(2);check(out2,"mode 3: GATE low forces OUT high");
        gate2=1;
        // Mode 4 on counter 2: strobe N+1 pulses after the write.
        iow(10'h043,8'hB8);iow(10'h042,8'h03);iow(10'h042,8'h00);
        n=0;t0=-1;for(i=1;i<=8;i=i+1) begin tmr(1);if(!out2) begin n=n+1;t0=i; end end
        check(n==1 && t0==4,"mode 4: one strobe N+1 pulses after the count");
        // Mode 5 on counter 2: strobe N+1 pulses after the trigger.
        gate2=0;iow(10'h043,8'hBA);iow(10'h042,8'h03);iow(10'h042,8'h00);tmr(3);
        check(out2,"mode 5: no strobe before the trigger");
        gate2=1;n=0;t0=-1;for(i=1;i<=8;i=i+1) begin tmr(1);if(!out2) begin n=n+1;t0=i; end end
        check(n==1 && t0==4,"mode 5: one strobe N+1 pulses after the trigger");
        // BCD count and the counter latch command.
        iow(10'h043,8'hB1);iow(10'h042,8'h10);iow(10'h042,8'h00);
        tmr(3);iow(10'h043,8'h80);tmr(2);ior(10'h042,v);ior(10'h042,v2);
        checkv({v2,v},16'h0008,"BCD counting and latch: 10, 9, 8");
        ior(10'h042,v);ior(10'h042,v2);checkv({v2,v},16'h0006,"latch released after the read");
        n=0;while(!out2 && n<20) begin tmr(1);n=n+1; end
        checkv(n,6,"BCD mode 0 reaches zero");
        tmr(1);iow(10'h043,8'h80);tmr(2);iow(10'h043,8'h80);ior(10'h042,v);ior(10'h042,v2);
        checkv({v2,v},16'h9999,"second latch ignored; BCD wraps to 9999");
        // Read-back: status and count; Null Count.
        iow(10'h043,8'hB6);iow(10'h043,8'hE8);ior(10'h042,rdv);
        checkv(rdv,8'hF6,"read-back status: OUT, Null Count, RW 11, mode 3");
        iow(10'h042,8'h34);iow(10'h042,8'h12);tmr(1);
        iow(10'h043,8'hC8);ior(10'h042,rdv);checkv(rdv[6],1'b0,"Null Count clear after the load");
        ior(10'h042,v);ior(10'h042,v2);checkv({v2,v},16'h1234,"read-back count");
        iow(10'h043,8'h76);iow(10'h041,8'h12);iow(10'h041,8'h00);tmr(1);
        iow(10'h043,8'hD6);ior(10'h041,v);ior(10'h041,v2);ior(10'h042,rdv);
        checkv({v2,v},16'h0012,"read-back of counters 1 and 2: counter 1 count");
        checkv(rdv,8'h32,"read-back of counters 1 and 2: counter 2 count (mode 3 steps by 2)");
        ior(10'h042,rdv);
        // Counter 0 drives IR0.
        iow(10'h043,8'h34);iow(10'h040,8'h02);iow(10'h040,8'h00);
        irq=0;for(i=0;i<4 && !intr;i=i+1)tmr(1);
        check(intr,"OUT0 requests IR0");inta_cycle(vec);checkv(vec,8'h08,"timer vector 08h");
        iow(10'h020,8'h20);iow(10'h021,8'h01);
        iow(10'h043,8'h54);iow(10'h041,8'h12);
        // RESET leaves the RTC alone but the timer restarts.

        // ==============================================================
        // Real-time clock (206 p.38-43)
        osc_en=1;
        rtc_rd(8'h0D,rdv);checkv(rdv,8'h80,"register D: VRT");
        psrst_n=0;clocks(2);rtc_rd(8'h0D,rdv);check(!rdoe,"RTC not accessible while PSRSTB# is low");
        psrst_n=1;clocks(2);rtc_rd(8'h0D,rdv);checkv(rdv,8'h00,"PSRSTB# clears VRT");
        rtc_rd(8'h0D,rdv);checkv(rdv,8'h80,"reading D sets VRT");
        pwrgd=0;rtc_index(8'h0E);iow(10'h071,8'hAA);pwrgd=1;rtc_rd(8'h0E,rdv);checkv(rdv,8'h00,"PWRGD low blocks access");
        for(i=14;i<128;i=i+1)rtc_wr(i,i^8'h5A);
        n=0;for(i=14;i<128;i=i+1) begin rtc_rd(i,rdv);if(rdv!==(i^8'h5A))n=n+1; end
        checkv(n,0,"114 bytes of CMOS RAM");
        iow(10'h070,8'h20);ior(10'h071,rdv);checkv(rdv,8'h7F^8'h5A,"index comes from AS, not from a plain write to 70h");
        rtc_wr(8'h0B,8'h86);rtc_rd(8'h0B,rdv);checkv(rdv,8'h82,"SQWE and DM fixed to 0");
        rtc_wr(8'h0A,8'hA6);rtc_rd(8'h0A,rdv);checkv(rdv[6:0],7'h26,"register A bit 7 read only");
        // 23:59:58 Friday 31 Dec 99.
        rtc_wr(8'h00,8'h58);rtc_wr(8'h02,8'h59);rtc_wr(8'h04,8'h23);rtc_wr(8'h06,8'h06);
        rtc_wr(8'h07,8'h31);rtc_wr(8'h08,8'h12);rtc_wr(8'h09,8'h99);
        rtc_wr(8'h01,8'h00);rtc_wr(8'h03,8'h00);rtc_wr(8'h05,8'h00);
        rtc_rd(8'h0C,rdv);rtc_wr(8'h0B,8'h02);
        // Find the rise of UIP, then the end of the update.
        wait(dut.rtc.uip_r);t0=$time;
        rtc_rd(8'h0A,rdv);checkv(rdv[7],1'b1,"UIP reads 1 before the update");
        wait(!dut.rtc.uip_r);t1=$time;
        n=(t1-t0)/10;   // one OSCI cycle = 1 clk = 10 ns
        check(n>=72 && n<=74,"UIP high 244 us + update");
        rtc_rd(8'h00,rdv);checkv(rdv,8'h59,"seconds 58 to 59");
        rtc_rd(8'h0C,rdv);checkv(rdv & 8'hB0,8'h10,"UF set after the update");
        rtc_rd(8'h0C,rdv);checkv(rdv & 8'hB0,8'h00,"RTC C clear on read");
        wait(dut.rtc.uip_r);wait(!dut.rtc.uip_r);
        rtc_rd(8'h00,v);rtc_rd(8'h02,v2);rtc_rd(8'h04,rdv);
        checkv({rdv,v2,v},24'h000000,"midnight 00:00:00");
        rtc_rd(8'h06,v);rtc_rd(8'h07,v2);checkv({v,v2},16'h0701,"day of week 7, date 1");
        rtc_rd(8'h08,v);rtc_rd(8'h09,v2);checkv({v,v2},16'h0100,"January, year 00");
        rtc_rd(8'h0C,rdv);checkv(rdv[5],1'b1,"alarm 00:00:00 matched");
        // Bytes 0-9 are not writable during the update.
        wait(dut.rtc.busy);rtc_wr(8'h09,8'h55);wait(!dut.rtc.uip_r);
        rtc_rd(8'h09,rdv);checkv(rdv,8'h00,"no write to bytes 0-9 during the update");
        // Leap year: 28 Feb 96 23:59:59 goes to 29 Feb; 97 goes to 1 Mar.
        for(j=0;j<2;j=j+1) begin
            rtc_wr(8'h0B,8'h82);rtc_wr(8'h00,8'h59);rtc_wr(8'h02,8'h59);rtc_wr(8'h04,8'h23);
            rtc_wr(8'h07,8'h28);rtc_wr(8'h08,8'h02);rtc_wr(8'h09,j ? 8'h97:8'h96);rtc_wr(8'h0B,8'h02);
            wait(dut.rtc.uip_r);wait(!dut.rtc.uip_r);
            rtc_rd(8'h07,v);rtc_rd(8'h08,v2);
            if(j==0)checkv({v2,v},16'h0229,"RTC leap year 96: 29 February");
            else checkv({v2,v},16'h0301,"RTC 97: 1 March");
        end
        // 12-hour mode: 11:59:59 PM to 12:00:00 AM, 11:59:59 AM to 12 PM.
        rtc_wr(8'h0B,8'h80);rtc_wr(8'h04,8'h91);rtc_wr(8'h02,8'h59);rtc_wr(8'h00,8'h59);rtc_wr(8'h0B,8'h00);
        wait(dut.rtc.uip_r);wait(!dut.rtc.uip_r);rtc_rd(8'h04,rdv);checkv(rdv,8'h12,"12-hour: 11 PM to 12 AM");
        rtc_wr(8'h0B,8'h80);rtc_wr(8'h04,8'h11);rtc_wr(8'h02,8'h59);rtc_wr(8'h00,8'h59);rtc_wr(8'h0B,8'h00);
        wait(dut.rtc.uip_r);wait(!dut.rtc.uip_r);rtc_rd(8'h04,rdv);checkv(rdv,8'h92,"12-hour: 11 AM to 12 PM");
        rtc_wr(8'h0B,8'h80);rtc_wr(8'h04,8'h92);rtc_wr(8'h02,8'h59);rtc_wr(8'h00,8'h59);rtc_wr(8'h0B,8'h00);
        wait(dut.rtc.uip_r);wait(!dut.rtc.uip_r);rtc_rd(8'h04,rdv);checkv(rdv,8'h81,"12-hour: 12 PM to 1 PM");
        // BCD only: DM written 1 still counts 09 to 10.
        rtc_wr(8'h0B,8'h86);rtc_wr(8'h00,8'h09);rtc_wr(8'h0B,8'h06);
        wait(dut.rtc.uip_r);wait(!dut.rtc.uip_r);rtc_rd(8'h00,rdv);checkv(rdv,8'h10,"BCD only: 09 to 10");
        // Daylight saving: first Sunday of April 1:59:59 AM to 3:00:00 AM.
        rtc_wr(8'h0B,8'h83);rtc_wr(8'h04,8'h01);rtc_wr(8'h02,8'h59);rtc_wr(8'h00,8'h59);
        rtc_wr(8'h06,8'h01);rtc_wr(8'h07,8'h05);rtc_wr(8'h08,8'h04);rtc_wr(8'h0B,8'h03);
        wait(dut.rtc.uip_r);wait(!dut.rtc.uip_r);rtc_rd(8'h04,rdv);checkv(rdv,8'h03,"DSE: April 1:59:59 to 3:00:00");
        rtc_wr(8'h0B,8'h83);rtc_wr(8'h04,8'h01);rtc_wr(8'h02,8'h59);rtc_wr(8'h00,8'h59);
        rtc_wr(8'h07,8'h29);rtc_wr(8'h08,8'h10);rtc_wr(8'h0B,8'h03);
        wait(dut.rtc.uip_r);wait(!dut.rtc.uip_r);rtc_rd(8'h04,v);rtc_rd(8'h02,v2);
        checkv({v,v2},16'h0100,"DSE: October 1:59:59 to 1:00:00");
        rtc_wr(8'h0B,8'h82);rtc_wr(8'h02,8'h59);rtc_wr(8'h00,8'h59);rtc_wr(8'h0B,8'h03);
        wait(dut.rtc.uip_r);wait(!dut.rtc.uip_r);rtc_rd(8'h04,rdv);checkv(rdv,8'h02,"DSE: October only once");
        // Alarm with don't care bytes and the interrupt through IR0 of INTC2.
        rtc_wr(8'h01,8'hC0);rtc_wr(8'h03,8'hC0);rtc_wr(8'h05,8'hC0);rtc_rd(8'h0C,rdv);
        rtc_wr(8'h0B,8'h22);iow(10'h021,8'h00);
        wait(dut.rtc.uip_r);wait(!dut.rtc.uip_r);clocks(3);
        check(intr,"alarm interrupt reaches INTR");
        inta_cycle(vec);checkv(vec,8'h70,"RTC vector 70h");
        rtc_rd(8'h0C,rdv);checkv(rdv & 8'hB0,8'hB0,"register C: IRQF, AF, UF");
        iow(10'h0A0,8'h20);iow(10'h020,8'h20);rtc_wr(8'h0B,8'h02);
        // SET clears UIE and UIP.
        rtc_wr(8'h0B,8'h12);rtc_wr(8'h0B,8'h92);rtc_rd(8'h0B,rdv);checkv(rdv,8'h82,"SET going high clears UIE");
        rtc_wr(8'h0B,8'h02);
        // Periodic rates: period in OSCI cycles from the PF events.
        for(j=0;j<4;j=j+1) begin
            case(j) 0:v=8'h23; 1:v=8'h26; 2:v=8'h21; default:v=8'h22; endcase
            rtc_wr(8'h0A,v);
            @(posedge dut.rtc.periodic);t0=$time;@(posedge dut.rtc.periodic);t1=$time;
            n=(t1-t0)/10;
            case(j)
                0: checkv(n,4,"periodic RS 3: 122 us");
                1: checkv(n,32,"periodic RS 6: 976.5 us");
                2: checkv(n,128,"periodic RS 1: 3.90625 ms at 32.768 kHz");
                default: checkv(n,256,"periodic RS 2: 7.8125 ms at 32.768 kHz");
            endcase
        end
        rtc_wr(8'h0A,8'h01);
        @(posedge dut.rtc.periodic);t0=$time;@(posedge dut.rtc.periodic);t1=$time;
        checkv((t1-t0)/10,128,"periodic RS 1 at 4.194304 MHz: one 30.5 us step");
        rtc_wr(8'h0A,8'h2F);@(posedge dut.rtc.periodic);t0=$time;@(posedge dut.rtc.periodic);t1=$time;
        checkv((t1-t0)/10,16384,"periodic RS 15: 500 ms");
        // Divider reset: the first update 500 ms after leaving it.
        rtc_wr(8'h0A,8'h70);clocks(100);rtc_wr(8'h0A,8'h20);t0=$time;
        wait(dut.rtc.uip_r);t1=$time;n=(t1-t0)/10;
        check(n>=16380 && n<=16386,"first UIP 500 ms after the divider reset");
        // 1.048576 MHz base: UIP lasts 244 us + 248 us (16 steps of 32 cycles).
        rtc_wr(8'h0A,8'h70);rtc_wr(8'h0A,8'h10);wait(dut.rtc.uip_r);t0=$time;wait(!dut.rtc.uip_r);t1=$time;
        n=(t1-t0)/10;if(n<500 || n>520)$display("measured %0d",n);check(n>=500 && n<=520,"1.048576 MHz base: 248 us update cycle");
        rtc_wr(8'h0A,8'h26);
        // Image port.
        img_addr=7'h40;img_wdata=8'hC3;img_we=1;clocks(1);img_we=0;
        rtc_rd(8'h40,rdv);checkv(rdv,8'hC3,"image write reaches CMOS RAM");
        n=0;fork rtc_wr(8'h41,8'h3C); begin repeat(60) begin @(posedge clk);if(cmos_write)n=n+1; end end join
        img_addr=7'h41;clocks(2);checkv(img_rdata,8'h3C,"image read of CMOS RAM");
        checkv(n,1,"cmos_write pulses on a CPU write");
        img_addr=7'h0C;clocks(2);v=img_rdata;rtc_rd(8'h0C,rdv);checkv(rdv,v,"image read of C has no side effect");
        // RESET does not touch the RTC.
        rtc_rd(8'h0B,v);reset=1;clocks(2);reset=0;rtc_rd(8'h0B,rdv);checkv(rdv,v,"RESET leaves register B");
        osc_en=0;

        $display("SUMMARY: %0d checks, %0d failures",checks,failures);
        if(failures!=0)$fatal(1,"f82c206 bench failed");
        $finish;
    end
    initial begin #25000000;$display("FAIL: timeout");$fatal(1,"timeout"); end
endmodule
