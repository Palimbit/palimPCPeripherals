// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// Western Digital WD37C65B floppy disk subsystem controller, working on sector
// images, written from the WD37C65/A/B data sheet (cited as A/B p.N, printed
// page numbers) and, where that scan is unreadable, the WD37C65C data sheet
// (C p.31-N); see docs/wd37c65.md.
//
// Inside: the 765-compatible command set as the WD sheet describes it, the
// operations register (LDOR), the control register (LDCR, data rate), the
// disk change bit read through LDCR, the Base, Special and PC AT modes, MCLK
// generation and four Present Cylinder Registers with parallel seeks. Two
// physical drives can be attached (DS1 = drive A, DS2 = drive B). No READY
// input: drives are always ready (A/B p.8, p.26). No flux, data separator or
// write precompensation; the head load times only with HEAD_LOAD.
module palim_wd37c65 #(
 // Frequency of clk, 4 MHz or more. Every time of the chip follows it.
 parameter integer CLOCK_HZ=48_000_000,
 // How long the sector backend may take to answer before the command fails
 // with overrun: 262144 clocks at 48 MHz, the same time at other clocks.
 parameter integer MEDIA_TIMEOUT_CLOCKS=int'((64'd262144*64'(CLOCK_HZ)+64'd24_000_000)/64'd48_000_000),
 // Two index holes at 300 rpm (400 ms): how long a search that finds no
 // address mark or no matching sector lasts (A/B p.9, p.21-22).
 parameter integer MISSING_MARK_CLOCKS=int'((64'(CLOCK_HZ)*64'd2+64'd2)/64'd5),
 // 1: a data command waits HLT when the head is unloaded, and the head
 // unloads HUT after the execution phase (A/B p.20-21, p.25). 0: the head is
 // always loaded.
 parameter HEAD_LOAD=0)(
 // cold_reset: power-on. reset: the RST pin.
 input wire clk,cold_reset,reset,
 // io_address is the low three bits of the port: 2 is the operations
 // register (LDOR, write only), 4 and 5 the status and data registers (CS
 // with A0), 7 the control register (LDCR): write sets the rate, read gives
 // disk change.
 input wire io_valid,output wire io_ready,input wire io_write,input wire [2:0] io_address,input wire [7:0] io_wdata,
 output reg io_rsp_valid,input wire io_rsp_ready,output reg [7:0] io_rdata,output reg io_error,
 // Data bus bits this chip drives on a read. A read at 7 drives bit 7 only,
 // and only with dchg_enable; the board supplies the other bits.
 output reg [7:0] io_rdata_driven,
 // Board straps: DRV pin low (two-speed spindle drives), DCHGEN pin low.
 input wire two_speed_spindle,dchg_enable,
 // Drives: index 0 is DS1 (drive A), 1 is DS2 (drive B). drive_type and
 // media_type are packed, A in the low bits. Drive types: 0 360K, 1 1.2M,
 // 2 720K, 3 1.44M. Media: 0 160K, 1 180K, 2 320K, 3 360K, 4 720K, 5 1.2M,
 // 6 1.44M, 7 unformatted. disk_changed is the drive's DSKCHG line, 1 while
 // the drive holds it low (disk changed or door open).
 input wire [1:0] drive_installed,input wire [3:0] drive_type,input wire [5:0] media_type,
 input wire [1:0] media_present,write_protected,disk_changed,
 // irq and drq are the IRQ and DMA pins as the bus sees them: low while
 // the chip does not drive them (irq_enable, drq_enable low).
 output wire irq,drq,irq_enable,drq_enable,
 // tc is the TC pin; dma_valid is a DMA cycle (DACK with RD or WR).
 // dma_complete, the end of a DMA cycle, is not needed.
 input wire tc,dma_complete,
 input wire dma_valid,output wire dma_ready,input wire dma_write,input wire [7:0] dma_wdata,
 output reg dma_rsp_valid,input wire dma_rsp_ready,output reg [7:0] dma_rdata,output reg dma_error,
 // Sector backend: one request per byte of a 512-byte sector; media_lba is
 // (cylinder x sides + head) x sectors + sector - 1 on the medium of drive
 // media_unit. media_error: bit 0 sector not found (ND), bit 1 ID CRC error
 // (DE), bit 2 data CRC error (DE and DD). media_deleted: the sector has a
 // deleted data address mark (given with the response to offset 0).
 output wire media_valid,input wire media_ready,output wire media_write,
 output wire [1:0] media_unit,output wire [11:0] media_lba,output wire [8:0] media_offset,output wire [7:0] media_wdata,output wire media_mark_deleted,
 input wire media_rsp_valid,output wire media_rsp_ready,input wire [7:0] media_rdata,input wire [2:0] media_error,input wire media_deleted,
 // Drive interface, active high: DS1-DS4, MO1/MO2 (PC AT mode), RPM (PC AT
 // mode, CR0). step_pulse: one clock per SEEK/RECALIBRATE that steps drive
 // A or B, at its first step pulse.
 output wire [3:0] drive_select,output wire [1:0] motor_on,output wire rpm,output reg [1:0] step_pulse,
 output wire [1:0] mode,output wire [1:0] control,output wire [7:0] operations,
 output wire [7:0] msr,output wire [3:0] state_probe,
 // Drive motion for a drive sound model. The tick is the controller
 // microsecond (two MCLK): one microsecond at 250 and 125 kbit/s, shorter at
 // 300 and 500, whatever CLOCK_HZ is. motion_active: drive A or B is being
 // stepped; motion_started: one clock when a SEEK/RECALIBRATE starts on it.
 output wire motion_us_tick,output wire [1:0] motion_active,output wire [3:0] motion_srt,output reg [1:0] motion_started
);
 localparam [1:0] HELD=0,BASE=1,SPECIAL=2,AT=3;
 // ---------------------------------------------------------------- clocks
 // MCLK, the microsequencer clock, is eight times the MFM data rate: 4 MHz
 // at 500 kbit/s, 2.4 MHz at 300 (9.6 MHz clock), 2 MHz at 250 and at 125
 // kbit/s FM (A/B p.13 Table 9). It is a clock enable from a phase
 // accumulator: each clk adds the MCLK frequency and a tick comes when the
 // sum reaches CLOCK_HZ, both divided by their greatest common divisor.
 // Exact on average and never more than one clk late.
 function automatic integer gcd(input integer a,input integer b);
  integer x,y,t;
  begin x=a;y=b;while(y!=0)begin t=x%y;x=y;y=t;end gcd=x;end
 endfunction
 generate if(CLOCK_HZ<4_000_000)begin:too_slow
`ifdef ALTERA_RESERVED_QIS
  // Quartus 21.1 Lite rejects $error in a generate block (Error 10170):
  // instantiating a module that does not exist stops elaboration instead.
  palim_wd37c65_CLOCK_HZ_must_be_at_least_4_MHz invalid_clock_hz();
`else
  $error("palim_wd37c65: CLOCK_HZ must be at least 4 MHz");
`endif
 end endgenerate
 localparam integer G=gcd(400_000,CLOCK_HZ);
 localparam integer MODULUS=CLOCK_HZ/G,PB=$clog2(MODULUS+1);
 localparam [PB-1:0] STEP500=PB'(4_000_000/G),STEP300=PB'(2_400_000/G),STEP250=PB'(2_000_000/G),LIMIT=PB'(MODULUS);
 reg [1:0] mode_r,cr;reg [7:0] oper;
 // Control register (A/B p.7 Table 1, clean copy C p.31-10 Table 1): 00 500
 // kbit/s, 01 300 kbit/s from the 9.6 MHz clock or 250 kbit/s with the DRV
 // pin low (two-speed drives, A/B p.3), 10 250 kbit/s, 11 125 kbit/s FM.
 wire rate500=cr==2'b00,rate300=cr==2'b01 && !two_speed_spindle,rate_fm=cr==2'b11;
 wire [PB-1:0] mstep=rate500 ? STEP500:rate300 ? STEP300:STEP250;
 reg [PB-1:0] phase;
 wire [PB:0] psum={1'b0,phase}+{1'b0,mstep};
 wire mclk=psum>={1'b0,LIMIT};
 // The controller microsecond (two MCLK), 1 ms of the 16 MHz clock (4000
 // MCLK, the SRT unit, A/B p.25) and the polling period, 1.024 ms at 500
 // kbit/s and 2.048 ms at 250 (4096 MCLK, A/B p.12). The 1 ms timer runs
 // freely, so the first step interval of a seek can be up to 1 ms short
 // (A/B p.24).
 reg us_half;reg [11:0] ms_count;
 wire ms_tick=mclk && ms_count==12'd3999;
 assign motion_us_tick=mclk && us_half;
 always @(posedge clk)begin
  if(cold_reset)begin phase<=0;us_half<=0;ms_count<=0;end
  else begin
   phase<=mclk ? PB'(psum-{1'b0,LIMIT}):psum[PB-1:0];
   if(mclk)begin us_half<=!us_half;ms_count<=ms_tick ? 12'd0:ms_count+12'd1;end
  end
 end
 // ---------------------------------------------------------------- drives
 // What each drive can read (drive behaviour, not the chip's): a medium is
 // readable when the drive takes it and the selected rate is the one it was
 // written at. RPM (PC AT mode, CR0 = 1) slows a two-speed drive to 300 rpm.
 wire spindle_slow=two_speed_spindle && mode_r==AT && cr[0];
 function automatic readable_at(input [1:0] dt,input [2:0] mt,input slow,input r500,input r300,input rfm);
  reg r250;
  begin
   r250=!r500 && !r300 && !rfm;
   case(dt)
    2'd0:readable_at=mt<=3'd3 && r250;
    2'd1:readable_at=(mt<=3'd3 && (slow ? r250:r300)) || (mt==3'd5 && !slow && r500);
    2'd2:readable_at=mt==3'd4 && r250;
    default:readable_at=(mt==3'd4 && r250) || (mt==3'd6 && r500);
   endcase
  end
 endfunction
 function automatic [4:0] medium_spt(input [2:0] mt);
  case(mt)
   3'd0,3'd2:medium_spt=5'd8;
   3'd5:medium_spt=5'd15;
   3'd6:medium_spt=5'd18;
   default:medium_spt=5'd9;
  endcase
 endfunction
 // Registered, so no command logic sees the decode of the inputs.
 reg [1:0] d_ok,d_dstep,d_ss,d_index,d_wp,d_inst;reg [4:0] d_spt[0:1];reg [7:0] d_last[0:1];
 always @(posedge clk)begin
  for(integer d=0;d<2;d=d+1)begin
   d_inst[d]<=drive_installed[d];
   // Index pulses need a drive with a disk in it.
   d_index[d]<=drive_installed[d] && media_present[d];
   d_ok[d]<=drive_installed[d] && media_present[d] && media_type[3*d+:3]!=3'd7 &&
            readable_at(drive_type[2*d+:2],media_type[3*d+:3],spindle_slow,rate500,rate300,rate_fm);
   // 48 tpi media in a 96 tpi (1.2M) drive: a track every second step.
   d_dstep[d]<=drive_type[2*d+:2]==2'd1 && media_type[3*d+:3]<=3'd3;
   d_ss[d]<=media_type[3*d+:3]<=3'd1;
   d_wp[d]<=drive_installed[d] && write_protected[d];
   d_spt[d]<=medium_spt(media_type[3*d+:3]);
   // The head stops at the last cylinder of the drive.
   d_last[d]<=drive_type[2*d+:2]==2'd0 ? 8'd39:8'd79;
  end
 end
 // ------------------------------------------------- modes and drive select
 wire dmaen=oper[3];
 // PC AT mode: DS1 with DSEL 0 and MOEN1, DS2 with DSEL 1 and MOEN2; OR1
 // must be 0 (A/B p.11 Table 8).
 wire at_ds1=mode_r==AT && !oper[1] && !oper[0] && oper[4];
 wire at_ds2=mode_r==AT && !oper[1] && oper[0] && oper[5];
 // RST holds the chip in soft reset until Base mode starts (A/B p.11); SRST
 // (OR2 low) resets it in Special and PC AT modes. Base mode has none.
 wire host_reset=cold_reset || reset;
 wire ctl_reset=host_reset || mode_r==HELD || ((mode_r==SPECIAL || mode_r==AT) && !oper[2]);
 // IRQ and DMA: driven in Base mode, qualified by DMAEN in Special and PC AT
 // modes, not driven after RST (A/B p.2, p.11). DACK is qualified the same.
 wire gate=mode_r==BASE || ((mode_r==SPECIAL || mode_r==AT) && dmaen);
 assign irq_enable=gate;assign drq_enable=gate;
 assign mode=mode_r;assign control=cr;assign operations=oper;
 assign motor_on=mode_r==AT ? oper[5:4]:2'b00;
 // RPM is active in PC AT mode when CR0 = 1 (A/B p.4, Table 1).
 assign rpm=mode_r==AT && cr[0];
 reg [1:0] cmd_unit;
 // Base and Special modes: the unit of the last command, decoded 1 of 4
 // (A/B p.4); the polling sequence on these lines is not modelled.
 assign drive_select=mode_r==AT ? {2'b00,at_ds2,at_ds1}:mode_r==HELD ? 4'b0000:4'b0001<<cmd_unit;
 wire sel_valid=mode_r==AT ? at_ds1 || at_ds2:mode_r!=HELD && !cmd_unit[1];
 wire sel_index=mode_r==AT ? at_ds2:cmd_unit[0];
 // DCHG is the selected drive's line, active low with a pull-up (A/B p.4,
 // p.6 Figure 2). With DCHGEN low its status goes to bit 7 of a control
 // register read (A/B p.3): 1 while the pin is low, 0 while it is high,
 // which is also what no selected drive gives. A 360K drive has no DSKCHG
 // line.
 wire dchg_low=sel_valid && (sel_index ? drive_installed[1] && drive_type[3:2]!=2'd0 && disk_changed[1]:
                                         drive_installed[0] && drive_type[1:0]!=2'd0 && disk_changed[0]);
 reg [7:0] head_pos[0:1];
 // The physical drive a command works on: in PC AT mode the one the
 // operations register selects, else the command's unit (units 2 and 3
 // have no drive here).
 /* verilator lint_off UNUSEDSIGNAL */
 function automatic pv_valid(input [1:0] unit);
  pv_valid=mode_r==AT ? at_ds1 || at_ds2:!unit[1];
 endfunction
 function automatic pv_index(input [1:0] unit);
  pv_index=mode_r==AT ? at_ds2:unit[0];
 endfunction
 /* verilator lint_on UNUSEDSIGNAL */
 function automatic pv_wp(input [1:0] unit);
  pv_wp=pv_valid(unit) && d_wp[pv_index(unit)];
 endfunction
 function automatic pv_t0(input [1:0] unit);
  pv_t0=pv_valid(unit) && d_inst[pv_index(unit)] && head_pos[pv_index(unit)]==8'd0;
 endfunction
 // ------------------------------------------------------------- commands
 localparam [3:0] C_NONE=0,C_RD=1,C_RDEL=2,C_WR=3,C_WDEL=4,C_RTRK=5,C_RID=6,C_FMT=7,
                  C_SEQ=8,C_SLE=9,C_SHE=10,C_RECAL=11,C_SIS=12,C_SPEC=13,C_SDS=14,C_SEEK=15;
 // Command codes with their fixed bits (C p.31-26 to 31-32, Tables 15-29;
 // SENSE DRIVE STATUS from A/B p.19 Table 24). Anything else is invalid.
 function automatic [3:0] decode(input [7:0] b);
  if(b[4:0]==5'b00110)decode=C_RD;
  else if(b[4:0]==5'b01100)decode=C_RDEL;
  else if(b[5:0]==6'b000101)decode=C_WR;
  else if(b[5:0]==6'b001001)decode=C_WDEL;
  else if(!b[7] && b[4:0]==5'b00010)decode=C_RTRK;
  else if(!b[7] && b[5:0]==6'b001010)decode=C_RID;
  else if(!b[7] && b[5:0]==6'b001101)decode=C_FMT;
  else if(b[4:0]==5'b10001)decode=C_SEQ;
  else if(b[4:0]==5'b11001)decode=C_SLE;
  else if(b[4:0]==5'b11101)decode=C_SHE;
  else if(b==8'h07)decode=C_RECAL;
  else if(b==8'h08)decode=C_SIS;
  else if(b==8'h03)decode=C_SPEC;
  else if(b==8'h04)decode=C_SDS;
  else if(b==8'h0f)decode=C_SEEK;
  else decode=C_NONE;
 endfunction
 function automatic [3:0] parameters(input [3:0] k);
  case(k)
   C_RID,C_RECAL,C_SDS:parameters=4'd1;
   C_SPEC,C_SEEK:parameters=4'd2;
   C_FMT:parameters=4'd5;
   C_SIS:parameters=4'd0;
   default:parameters=4'd8;
  endcase
 endfunction
 // state_probe values; S_RESULT is 7.
 localparam [3:0] S_IDLE=0,S_CMD=1,S_DISP=2,S_FETCH=3,S_MWAIT=4,S_OFFER=5,S_SLOT=6,S_RESULT=7,
                  S_WREQ=8,S_SEARCH=9,S_LBA=10,S_SECEND=11,S_NOMARK=12,S_FMTCHK=13,S_PREP=14,S_HEAD=15;
 reg [3:0] st,cls,param_count,param_need;reg [7:5] opcode;reg [7:0] p[0:7];
 assign state_probe=st;
 wire mt=opcode[7],mf=opcode[6],sk=opcode[5];
 wire c_read=cls==C_RD || cls==C_RDEL || cls==C_RTRK;
 wire c_write=cls==C_WR || cls==C_WDEL;
 wire c_scan=cls==C_SEQ || cls==C_SLE || cls==C_SHE;
 // Data from the host during execution: writes, FORMAT, SCAN.
 wire host_in=c_write || cls==C_FMT || c_scan;
 // Execution: the ID register (C, H, R, N), EOT, STP, the head, the unit,
 // the physical drive, the byte offset and the status collected so far.
 reg [7:0] ic,ih,ir,in_,eot,stp,sc_left;reg [1:0] cu;reg chs,pdv,pdi;
 reg [8:0] off;reg [7:0] buffer,fill,ps,count;reg [1:0] fidx;
 reg [7:0] f_st1,f_st2,nm_st1,nm_st2;
 reg tc_seen,drain,cm,skip,s_ne,s_gt,s_lt,fill_phase,end_wait;reg [1:0] lstep;
 // MCLK since the last byte arrived.
 reg [6:0] bt;
 reg [7:0] track_index;reg [11:0] lba_base,lba;
 reg [7:0] res[0:6];reg [2:0] res_n,res_i;reg res_int,res_sis;
 // SPECIFY: SRT and HUT, HLT and ND (A/B p.19 Table 23).
 reg [7:0] srt_hut,hlt_nd;
 wire nd=hlt_nd[0];
 // HDL and its timers in 1 ms units: HLT x 2 ms, HUT x 16 ms at 500 kbit/s
 // (A/B p.25). They count on the free-running 1 ms timer, as SRT does.
 reg head_on;reg [7:0] head_wait,head_hold;
 // One seek engine per unit (A/B p.24): PCN, NCN, the countdown in 1 ms
 // units, the RECALIBRATE step count, the seek end cause (att) and its ST0.
 reg [7:0] pcn[0:3],ncn[0:3],att_st0[0:3];reg [4:0] cdown[0:3];reg [6:0] steps[0:3];
 reg [3:0] busy,stepping,recal,go,check,first,att,e_pdv,e_pdi,e_hs;
 // Polling (A/B p.12): the Ready line change the first poll after a reset
 // finds on each unit (rchg) and the interrupt of that poll (rchg_int).
 reg poll_wait;reg [11:0] poll_count;reg [3:0] rchg;reg rchg_int;
 // Backend handshake.
 reg mpend,mlive;reg [$clog2(MEDIA_TIMEOUT_CLOCKS+1)-1:0] mwait;
 localparam integer MISSING_BITS=$clog2(MISSING_MARK_CLOCKS+1);
 reg [MISSING_BITS-1:0] nm_wait;
 // The track under the head of the command's drive, registered: the
 // sequencer waits a clock after a change of drive or head (S_PREP,
 // S_SEARCH).
 wire [7:0] head=head_pos[pdi];
 reg track_valid,side_valid,readable,rt_last;reg [7:0] track_c;
 always @(posedge clk)begin
  track_valid<=!d_dstep[pdi] || !head[0];
  track_c<=d_dstep[pdi] ? {1'b0,head[7:1]}:head;
  side_valid<=!d_ss[pdi] || !chs;
  readable<=pdv && d_ok[pdi] && mf && (!d_dstep[pdi] || !head[0]) && (!d_ss[pdi] || !chs);
  rt_last<=count+8'd1==eot;
 end
 wire [4:0] spt=d_spt[pdi];
 wire sector_on_track=ir!=8'd0 && ir<={3'b0,spt};
 // -------------------------------------------------------------- service
 wire exec=st==S_FETCH || st==S_MWAIT || st==S_OFFER || st==S_SLOT || st==S_WREQ || st==S_SEARCH ||
           st==S_LBA || st==S_SECEND || st==S_NOMARK || st==S_FMTCHK || st==S_PREP || st==S_HEAD;
 wire offer=st==S_OFFER;
 assign io_ready=!io_rsp_valid && !host_reset;
 wire accept=io_valid && io_ready;
 wire wr5=accept && io_write && io_address==3'd5,rd5=accept && !io_write && io_address==3'd5;
 wire pio_offer=offer && nd;
 wire pio_serve=pio_offer && ((wr5 && host_in) || (rd5 && !host_in));
 assign dma_ready=offer && !nd && gate && !dma_rsp_valid && !host_reset;
 wire dma_accept=dma_valid && dma_ready;
 wire dma_serve=dma_accept && dma_write==host_in;
 wire serve=pio_serve || dma_serve;
 wire [7:0] host_byte=dma_serve ? dma_wdata:io_wdata;
 // TC: qualified by DACK in DMA transfers, and DACK needs DMAEN in Special
 // and PC AT modes; in non-DMA transfers TC counts in Base and Special mode
 // but not in PC AT mode, where it needs the inactive DACK (A/B p.2, p.7).
 wire tc_valid=tc && exec && (nd ? mode_r!=AT:mode_r==BASE || dmaen);
 // A byte arrives every byte time: 64 MCLK in MFM (8 bit cells of eight
 // MCLK). The host must take or give it within 13 us at 500 kbit/s MFM, 52
 // MCLK, else overrun (A/B p.21-22; doubled at the slower rates, p.7).
 wire due=mclk && bt>=7'd63;
 wire overrun=offer && mclk && bt==7'd51 && !serve;
 assign drq=offer && !nd && gate;
 // Interrupt causes (A/B p.24): the result phase of a data command, each
 // byte in non-DMA mode, each seek or recalibrate end, and the Ready line
 // change after a reset, which is one interrupt for the four units (A/B
 // p.12, p.26). Issuing SENSE INTERRUPT STATUS resets the line (A/B p.24);
 // it comes back after the result while seek ends are left to report.
 wire int_line=res_int || pio_offer || ((att!=0 || rchg_int) && !(st==S_RESULT && res_sis));
 assign irq=int_line && gate && !ctl_reset;
 // Main status register (A/B p.8 Table 2): drive busy bits, CB, EXM, DIO,
 // RQM. During a reset nothing is ready.
 wire m_rqm=st==S_IDLE || st==S_CMD || st==S_RESULT || pio_offer;
 wire m_dio=st==S_RESULT || (pio_offer && !host_in);
 assign msr=ctl_reset ? 8'h00:{m_rqm,m_dio,nd && exec,st!=S_IDLE,busy};
 assign media_valid=(st==S_FETCH || st==S_WREQ) && !mpend && !ctl_reset;
 assign media_write=st==S_WREQ;
 assign media_unit={1'b0,pdi};
 assign media_lba=lba;
 assign media_offset=off;
 assign media_wdata=fill;
 assign media_mark_deleted=cls==C_WDEL;
 assign media_rsp_ready=mpend && !cold_reset;
 assign motion_srt=srt_hut[7:4];
 assign motion_active={|(stepping & e_pdv & e_pdi),|(stepping & e_pdv & ~e_pdi)};
 task automatic result7(input [7:0] s0,s1,s2,c,h,r,n);
  begin
   res[0]<=s0;res[1]<=s1;res[2]<=s2;res[3]<=c;res[4]<=h;res[5]<=r;res[6]<=n;
   res_n<=3'd7;res_i<=0;res_int<=1;res_sis<=0;st<=S_RESULT;
  end
 endtask
 // C, H, R, N after the last sector transferred (A/B p.21 Table 28, clean
 // copy C p.31-36 Table 32).
 task automatic finish(input [1:0] code,input [7:0] s1,s2);
  begin
   if(ir!=eot)result7({code,3'b000,chs,cu},s1,s2,ic,ih,ir+8'd1,in_);
   else if(!mt)result7({code,3'b000,chs,cu},s1,s2,ic+8'd1,ih,8'd1,in_);
   else if(!chs)result7({code,3'b000,chs,cu},s1,s2,ic,{ih[7:1],!ih[0]},8'd1,in_);
   else result7({code,3'b000,chs,cu},s1,s2,ic+8'd1,{ih[7:1],!ih[0]},8'd1,in_);
  end
 endtask
 // Abnormal termination: ST0 bits 7 and 6 at 0 and 1, the ID register as
 // it is.
 task automatic fail(input [7:0] s1,s2);
  result7({2'b01,3'b000,chs,cu},s1,s2,ic,ih,ir,in_);
 endtask
 // No address mark or no matching sector: give up after two index holes.
 task automatic search_fails(input [7:0] s1,s2);
  begin nm_st1<=s1;nm_st2<=s2;nm_wait<=0;st<=S_NOMARK;end
 endtask
 // One step pulse of engine e. The head stops at track 0 and at the last
 // cylinder of the drive.
 task automatic step_head(input [1:0] e,input outward);
  begin
   if(e_pdv[e])begin
    if(outward)begin if(head_pos[e_pdi[e]]!=8'd0)head_pos[e_pdi[e]]<=head_pos[e_pdi[e]]-8'd1;end
    else if(head_pos[e_pdi[e]]<d_last[e_pdi[e]])head_pos[e_pdi[e]]<=head_pos[e_pdi[e]]+8'd1;
    if(first[e])step_pulse[e_pdi[e]]<=1;
   end
   first[e]<=0;check[e]<=1;cdown[e]<=5'd16-{1'b0,srt_hut[7:4]};
  end
 endtask
 task automatic seek_end(input [1:0] e,input [7:0] code);
  begin stepping[e]<=0;att[e]<=1;att_st0[e]<=code | {5'b0,e_hs[e],e};end
 endtask
 // The unit SENSE INTERRUPT STATUS reports: the lowest with a seek end,
 // else the lowest with a Ready line change.
 reg [1:0] sis_unit,rchg_unit;
 always @*begin
  sis_unit=0;rchg_unit=0;
  for(integer k=3;k>=0;k=k-1)begin
   if(att[k])sis_unit=2'(k);
   if(rchg[k])rchg_unit=2'(k);
  end
 end
 wire [3:0] dcls=decode(io_wdata);
 // The byte a read of port 5 returns now.
 wire [7:0] data_out=st==S_RESULT ? res[res_i]:pio_offer && !host_in ? buffer:8'hff;
 wire [1:0] p_unit=p[0][1:0];
 integer su;
 always @(posedge clk)begin
  step_pulse<=0;motion_started<=0;
  if(cold_reset)begin
   st<=S_IDLE;cls<=C_NONE;opcode<=0;param_count<=0;param_need<=0;
   for(integer k=0;k<8;k=k+1)p[k]<=0;
   for(integer k=0;k<7;k=k+1)res[k]<=0;
   res_n<=0;res_i<=0;res_int<=0;res_sis<=0;
   ic<=0;ih<=0;ir<=0;in_<=0;eot<=0;stp<=0;sc_left<=0;cu<=0;chs<=0;pdv<=0;pdi<=0;cmd_unit<=0;
   off<=0;buffer<=0;fill<=0;ps<=0;count<=0;fidx<=0;f_st1<=0;f_st2<=0;nm_st1<=0;nm_st2<=0;
   tc_seen<=0;drain<=0;cm<=0;skip<=0;s_ne<=0;s_gt<=0;s_lt<=0;fill_phase<=0;end_wait<=0;lstep<=0;bt<=0;
   track_index<=0;lba_base<=0;lba<=0;srt_hut<=0;hlt_nd<=0;
   for(integer k=0;k<4;k=k+1)begin pcn[k]<=0;ncn[k]<=0;att_st0[k]<=0;cdown[k]<=0;steps[k]<=0;end
   busy<=0;stepping<=0;recal<=0;go<=0;check<=0;first<=0;att<=0;e_pdv<=0;e_pdi<=0;e_hs<=0;
   head_pos[0]<=0;head_pos[1]<=0;poll_wait<=1;poll_count<=0;rchg<=0;rchg_int<=0;
   mpend<=0;mlive<=0;mwait<=0;nm_wait<=0;head_on<=0;head_wait<=0;head_hold<=0;
   dma_rsp_valid<=0;dma_rdata<=0;dma_error<=0;
  end else begin
   // A DMA cycle in the wrong direction is answered with an error and
   // transfers nothing.
   if(dma_rsp_valid && dma_rsp_ready)dma_rsp_valid<=0;
   if(dma_accept)begin dma_rsp_valid<=1;dma_rdata<=host_in ? 8'h00:buffer;dma_error<=dma_write!=host_in;end
   // Backend: a response is always taken, and used only by the request
   // still waiting for it.
   if(media_valid && media_ready)begin mpend<=1;mlive<=1;mwait<=0;end
   if(mpend)mwait<=mwait+1'b1;
   if(mpend && media_rsp_valid)begin mpend<=0;mlive<=0;end
   if(mclk && bt!=7'd127)bt<=bt+7'd1;
   if(tc_valid)tc_seen<=1;
   if(exec)head_hold<={srt_hut[3:0],4'b0000};
   else if(head_hold==8'd0)head_on<=0;
   else if(ms_tick)head_hold<=head_hold-8'd1;
   if(ctl_reset)begin
    // RST and SRST reset the microsequencer. They keep SRT, HUT and HLT
    // (A/B p.12) and the PCNs, which only RECALIBRATE clears (A/B p.24);
    // the heads stay where they are. Polling restarts after the reset.
    st<=S_IDLE;res_int<=0;res_sis<=0;busy<=0;stepping<=0;go<=0;check<=0;att<=0;rchg<=0;rchg_int<=0;
    tc_seen<=0;mlive<=0;poll_wait<=1;poll_count<=0;head_on<=0;head_hold<=0;
   end else begin
    // ------------------------------------------------ polling (A/B p.12)
    // A reset forces Not Ready; the first poll finds every drive Ready and
    // raises one interrupt. Each unit's change is a cause for SENSE
    // INTERRUPT STATUS (IC 11, A/B p.24 Table 31). Drives are polled between
    // commands.
    if(poll_wait && mclk)poll_count<=poll_count+12'd1;
    if(poll_wait && poll_count==12'd4095 && mclk && st==S_IDLE)begin poll_wait<=0;rchg<=4'b1111;rchg_int<=1;end
    // ------------------------------------------- seek engines (A/B p.24)
    for(su=0;su<4;su=su+1)begin
     if(stepping[su])begin
      if(go[su])begin
       go[su]<=0;
       if(recal[su])begin
        // RECALIBRATE steps out while TRACK 00 is inactive.
        if(e_pdv[su] && d_inst[e_pdi[su]] && head_pos[e_pdi[su]]==8'd0)seek_end(2'(su),8'h20);
        else begin step_head(2'(su),1'b1);steps[su]<=steps[su]+7'd1;end
       end else begin
        // SEEK steps in when PCN < NCN, out when PCN > NCN.
        if(pcn[su]==ncn[su])seek_end(2'(su),8'h20);
        else begin step_head(2'(su),pcn[su]>ncn[su]);pcn[su]<=pcn[su]>ncn[su] ? pcn[su]-8'd1:pcn[su]+8'd1;end
       end
      end else if(check[su])begin
       // After each step pulse: done when NCN = PCN, or for RECALIBRATE when
       // TRACK 00 is active; the B gives up after 77 pulses with SE and EC
       // (A/B p.2, p.19, p.24).
       check[su]<=0;
       if(recal[su])begin
        if(e_pdv[su] && d_inst[e_pdi[su]] && head_pos[e_pdi[su]]==8'd0)seek_end(2'(su),8'h20);
        else if(steps[su]==7'd77)seek_end(2'(su),8'h70);
       end else if(pcn[su]==ncn[su])seek_end(2'(su),8'h20);
      end else if(ms_tick)begin
       if(cdown[su]==5'd1)go[su]<=1;
       cdown[su]<=cdown[su]-5'd1;
      end
     end
    end
    // --------------------------------------------------- the sequencer
    case(st)
     S_IDLE:if(wr5)begin
      opcode<=io_wdata[7:5];cls<=dcls;param_count<=0;param_need<=parameters(dcls);
      // Invalid (result 80h, no interrupt, A/B p.25): a command not
      // defined; any command but SENSE INTERRUPT STATUS after a seek or
      // recalibrate interrupt (A/B p.25); a command other than SEEK,
      // RECALIBRATE or SENSE INTERRUPT STATUS while a drive is being stepped
      // (A/B p.8 Table 2, p.24).
      if(dcls==C_NONE || (dcls!=C_SIS && att!=0) ||
         (stepping!=0 && dcls!=C_SEEK && dcls!=C_RECAL && dcls!=C_SIS))begin
       res[0]<=8'h80;res_n<=3'd1;res_i<=0;res_int<=0;res_sis<=0;st<=S_RESULT;
      end else if(dcls==C_SIS)st<=S_DISP;
      else st<=S_CMD;
      // Once SENSE INTERRUPT STATUS has reset the interrupt of the poll, the
      // Ready line changes not yet read are kept only until another command.
      if(dcls!=C_SIS && !poll_wait && !rchg_int)rchg<=0;
     end
     S_CMD:if(wr5)begin
      p[param_count[2:0]]<=io_wdata;param_count<=param_count+4'd1;
      if(param_count+4'd1==param_need)st<=S_DISP;
     end
     S_DISP:begin
      case(cls)
       C_SPEC:begin srt_hut<=p[0];hlt_nd<=p[1];st<=S_IDLE;end
       C_SIS:begin
        // ST0 and PCN of a unit with an interrupt cause, a seek end before a
        // Ready line change and the lowest unit first. A seek end clears the
        // unit's busy bit (A/B p.24). Issuing the command resets the
        // interrupt of the poll (A/B p.24, p.26).
        res_i<=0;res_int<=0;rchg_int<=0;st<=S_RESULT;
        if(att!=0)begin
         res[0]<=att_st0[sis_unit];res[1]<=pcn[sis_unit];res_n<=3'd2;res_sis<=1;
         att[sis_unit]<=0;busy[sis_unit]<=0;
        end else if(rchg!=0)begin
         res[0]<={6'b110000,rchg_unit};res[1]<=pcn[rchg_unit];res_n<=3'd2;res_sis<=1;
         rchg[rchg_unit]<=0;
        end else begin res[0]<=8'h80;res_n<=3'd1;res_sis<=0;end
       end
       C_SDS:begin
        // ST3 (A/B p.10 Table 6): no fault bit, write protect in bits 6 and
        // 3, always ready, TRACK 00, head and unit.
        cmd_unit<=p_unit;
        res[0]<={1'b0,pv_wp(p_unit),1'b1,pv_t0(p_unit),pv_wp(p_unit),p[0][2:0]};
        res_n<=3'd1;res_i<=0;res_int<=0;res_sis<=0;st<=S_RESULT;
       end
       C_SEEK,C_RECAL:begin
        // The drive busy bit stays set until SENSE INTERRUPT STATUS (A/B
        // p.24). RECALIBRATE clears the PCN at once.
        cmd_unit<=p_unit;
        busy[p_unit]<=1;stepping[p_unit]<=1;go[p_unit]<=1;check[p_unit]<=0;first[p_unit]<=1;
        att[p_unit]<=0;recal[p_unit]<=cls==C_RECAL;e_hs[p_unit]<=p[0][2];steps[p_unit]<=0;
        e_pdv[p_unit]<=pv_valid(p_unit);e_pdi[p_unit]<=pv_index(p_unit);
        if(cls==C_RECAL)pcn[p_unit]<=0;else ncn[p_unit]<=p[1];
        if(pv_valid(p_unit))motion_started[pv_index(p_unit)]<=1;
        st<=S_IDLE;
       end
       default:begin
        cmd_unit<=p_unit;cu<=p_unit;chs<=p[0][2];pdv<=pv_valid(p_unit);pdi<=pv_index(p_unit);
        if(cls==C_FMT)begin in_<=p[1];sc_left<=p[2];fill<=p[4];ic<=0;ih<=0;ir<=0;end
        // READ ID has no ID bytes: its ID register starts as PCN, the head, 1, 2.
        else if(cls==C_RID)begin ic<=pcn[p_unit];ih<={7'b0,p[0][2]};ir<=8'd1;in_<=8'd2;end
        else begin ic<=p[1];ih<=p[2];ir<=p[3];in_<=p[4];eot<=p[5];stp<=p[7];end
        f_st1<=0;f_st2<=0;tc_seen<=0;drain<=0;cm<=0;skip<=0;s_ne<=0;s_gt<=0;s_lt<=0;fill_phase<=0;end_wait<=0;
        fidx<=0;off<=0;ps<=8'd1;count<=0;bt<=0;lstep<=0;head_wait<={hlt_nd[7:1],1'b0};
        st<=HEAD_LOAD!=0 && !head_on ? S_HEAD:S_PREP;
       end
      endcase
     end
     // The head is loaded and settles before the first ID is looked for (A/B
     // p.20-22).
     S_HEAD:if(head_wait==8'd0)begin head_on<=1;bt<=0;st<=S_PREP;end
      else if(ms_tick)head_wait<=head_wait-8'd1;
     S_PREP:if(lstep==2'd0)lstep<=2'd1;else begin
      lstep<=2'd0;
      // Write protect: NW for WRITE DATA, WRITE DELETED DATA and FORMAT
      // (A/B p.9 Table 4).
      if((c_write || cls==C_FMT) && pdv && d_wp[pdi])fail(8'h02,8'h00);
      else if(cls==C_FMT)begin
       // FORMAT starts at the index hole: it needs a turning disk (A/B p.22).
       if(!(pdv && d_index[pdi]))search_fails(8'h01,8'h00);
       else if(sc_left==8'd0)result7({5'b0,chs,cu},8'h00,8'h00,ic,ih,ir,in_);
       else st<=S_SLOT;
      end else if(!readable)search_fails(8'h01,8'h00);
      // READ ID: the first ID field read (A/B p.22), taken as sector 1.
      else if(cls==C_RID)result7({5'b0,chs,cu},8'h00,8'h00,track_c,{7'b0,chs},8'd1,8'd2);
      else if(cls==C_RTRK)st<=S_LBA;
      else st<=S_SEARCH;
     end
     S_SEARCH:if(lstep==2'd0)lstep<=2'd1;else begin
      lstep<=2'd0;
      // C, H, R and N are compared with each ID field (A/B p.14 Table 11,
      // p.21). A track holds the head's cylinder, the side, sectors 1 to
      // the medium's count and N = 2. No match: ND, with WC when C differs
      // and BC when the medium's C is FFh (A/B p.9 Tables 4 and 5).
      if(!readable)search_fails(8'h01,8'h00);
      else if(ic!=track_c || ih!={7'b0,chs} || !sector_on_track || in_!=8'd2)
       search_fails(8'h04,{3'b000,ic!=track_c,2'b00,ic!=track_c && track_c==8'hff,1'b0});
      else st<=S_LBA;
     end
     S_LBA:begin
      // Image address, one adder per clock.
      lstep<=lstep+2'd1;
      case(lstep)
       2'd0:begin
        track_index<=d_ss[pdi] ? track_c:{track_c[6:0],chs};
        // READ A TRACK sets ND when an ID differs from the ID register and
        // goes on (A/B p.22).
        if(cls==C_RTRK && (ic!=track_c || ih!={7'b0,chs} || ir!=ps || in_!=8'd2))f_st1<=f_st1 | 8'h04;
       end
       2'd1:case(spt)
        5'd8:lba_base<={1'b0,track_index,3'b000};
        5'd15:lba_base<={track_index,4'b0000}-{4'b0,track_index};
        5'd18:lba_base<={track_index,4'b0000}+{3'b0,track_index,1'b0};
        default:lba_base<={1'b0,track_index,3'b000}+{4'b0,track_index};
       endcase
       default:begin
        lba<=lba_base+{4'b0,(cls==C_RTRK ? ps:ir)-8'd1};
        off<=0;cm<=0;skip<=0;s_ne<=0;s_gt<=0;s_lt<=0;end_wait<=0;
        st<=c_read || c_scan ? S_FETCH:S_SLOT;
       end
      endcase
     end
     S_FETCH,S_WREQ:if(media_valid && media_ready)st<=S_MWAIT;
     S_MWAIT:begin
      if(mlive && media_rsp_valid)begin
       if(c_read || c_scan)begin
        if(media_error!=0 && cls!=C_RTRK)fail(media_error[0] ? 8'h04:8'h20,media_error[2] ? 8'h20:8'h00);
        else begin
         // READ A TRACK goes on after CRC errors and flags them (A/B p.22).
         if(media_error!=0)begin f_st1<=f_st1 | (media_error[0] ? 8'h04:8'h20);f_st2<=f_st2 | (media_error[2] ? 8'h20:8'h00);end
         buffer<=media_rdata;st<=S_SLOT;
         if(off==9'd0 && cls!=C_RTRK && media_deleted!=(cls==C_RDEL))begin
          // READ DATA on a deleted data mark, READ DELETED DATA on a normal
          // one, SCAN on a deleted one: with SK the sector is skipped (SCAN
          // sets CM), without SK the sector is read, CM is set and the
          // command ends after it (A/B p.21, p.22, p.23).
          if(sk)begin skip<=1;st<=S_SECEND;if(c_scan)f_st2<=f_st2 | 8'h40;end
          else cm<=1;
         end
        end
       end else begin
        if(media_error!=0)fail(media_error[0] ? 8'h04:8'h20,media_error[2] ? 8'h20:8'h00);
        else if(off==9'd511)begin end_wait<=0;st<=S_SECEND;end
        else begin off<=off+9'd1;st<=S_SLOT;end
       end
      end else if(mlive && 32'(mwait)>=MEDIA_TIMEOUT_CLOCKS-1)begin mlive<=0;fail(8'h10,8'h00);end
     end
     S_SLOT:if(due)begin
      bt<=0;
      if(cls==C_FMT)begin
       if(fill_phase)st<=S_WREQ;
       else if(tc_seen)result7({5'b0,chs,cu},8'h00,8'h00,ic,ih,ir+8'd1,in_);
       else st<=S_OFFER;
      end else if(c_scan && tc_seen)
       // TC ends a scan after the byte being compared (A/B p.23).
       finish(2'b00,f_st1,f_st2);
      else if(c_write)begin
       // After TC the rest of the sector is written with zeros (A/B p.21).
       if(tc_seen || drain)begin drain<=1;fill<=8'h00;st<=S_WREQ;end
       else st<=S_OFFER;
      end else if(tc_seen || drain)begin
       // After TC the FDC stops transferring but goes on reading the
       // current sector and checks its CRC at the end (A/B p.21): every
       // remaining byte is still read from the medium, without a transfer.
       drain<=1;
       if(off==9'd511)begin end_wait<=0;st<=S_SECEND;end else begin off<=off+9'd1;st<=S_FETCH;end
      end else st<=S_OFFER;
     end
     S_OFFER:begin
      if(serve)begin
       if(cls==C_FMT)begin
        // FORMAT: C, H, R and N of each sector from the host (A/B p.22).
        case(fidx)
         2'd0:ic<=host_byte;
         2'd1:ih<=host_byte;
         2'd2:ir<=host_byte;
         default:in_<=host_byte;
        endcase
        fidx<=fidx+2'd1;st<=fidx==2'd3 ? S_FMTCHK:S_SLOT;
       end else if(c_write)begin fill<=host_byte;st<=S_WREQ;end
       else begin
        if(c_scan && buffer!=8'hff && host_byte!=8'hff)begin
         // FF from either side always meets the condition (A/B p.23).
         if(buffer!=host_byte)s_ne<=1;
         if(buffer>host_byte)s_gt<=1;
         if(buffer<host_byte)s_lt<=1;
        end
        if(off==9'd511)begin end_wait<=0;st<=S_SECEND;end else begin off<=off+9'd1;st<=S_FETCH;end
       end
      end else if(overrun)fail(8'h10,8'h00);
     end
     S_FMTCHK:begin
      // An ID the sector image cannot hold (another cylinder or head, a
      // sector beyond the medium, N other than 2, FM, between two tracks of
      // a half-density medium, side 1 of a single-sided one) ends FORMAT
      // with no data: an image limit, not chip behaviour.
      if(!(mf && track_valid && side_valid && ic==track_c && ih=={7'b0,chs} && sector_on_track && in_==8'd2 && p[1]==8'd2))
       fail(8'h04,8'h00);
      else begin fill_phase<=1;fill<=p[4];lstep<=0;st<=S_LBA;end
     end
     S_SECEND:if(end_wait || skip)begin
      // End of a sector, decided after its CRC bytes (one byte time), when
      // a TC sent with the last byte has arrived.
      end_wait<=0;skip<=0;cm<=0;s_ne<=0;s_gt<=0;s_lt<=0;
      if(cls==C_FMT)begin
       // FORMAT ends after SC sectors (the index hole, A/B p.22) or TC.
       sc_left<=sc_left-8'd1;
       if(tc_seen || sc_left==8'd1)result7({5'b0,chs,cu},8'h00,8'h00,ic,ih,ir+8'd1,in_);
       else begin fill_phase<=0;fidx<=0;off<=0;st<=S_SLOT;end
      end else if(cls==C_RTRK)begin
       // READ A TRACK reads the sectors in their order after the index and
       // ends when EOT sectors have been read (A/B p.22).
       count<=count+8'd1;
       if(tc_seen || rt_last)finish(f_st1!=0 || f_st2!=0 ? 2'b01:2'b00,f_st1,f_st2);
       else begin ir<=ir+8'd1;ps<=ps=={3'b0,spt} ? 8'd1:ps+8'd1;lstep<=0;st<=S_LBA;end
      end else if(cm && !c_scan)fail(f_st1,f_st2 | 8'h40);
      else if(tc_seen && !skip)finish(2'b00,f_st1,f_st2);
      else if(c_scan && !skip && ((cls==C_SEQ && !s_ne) || (cls==C_SLE && !s_gt) || (cls==C_SHE && !s_lt)))
       // Scan satisfied: SH when equal (A/B p.23 Table 30).
       finish(2'b00,f_st1,f_st2 | (s_ne ? 8'h00:8'h08));
      else if(ir==eot || (c_scan && cm))begin
       // MT goes on with sector 1 of side 1 (A/B p.20). A deleted sector
       // without SK ends a scan as its last sector (A/B p.23).
       if(mt && !chs && !(c_scan && cm))begin chs<=1;ih<={ih[7:1],!ih[0]};ir<=8'd1;lstep<=0;st<=S_SEARCH;end
       // A scan not satisfied by EOT: SN. A transfer that goes on past the
       // last sector without TC: end of cylinder (A/B p.9 Table 4, p.7).
       else if(c_scan)finish(2'b00,f_st1,f_st2 | 8'h04 | (cm ? 8'h40:8'h00));
       else finish(2'b01,f_st1 | 8'h80,f_st2);
      end else begin ir<=ir+(c_scan ? stp:8'd1);lstep<=0;st<=S_SEARCH;end
     end else if(due)begin end_wait<=1;bt<=0;end
     S_NOMARK:begin
      if(32'(nm_wait)>=MISSING_MARK_CLOCKS-1)fail(nm_st1,nm_st2);else nm_wait<=nm_wait+1'b1;
     end
     S_RESULT:if(rd5)begin
      // Reading the first result byte clears the interrupt (A/B p.7).
      res_int<=0;
      if(res_i+3'd1==res_n)begin st<=S_IDLE;res_i<=0;res_sis<=0;end else res_i<=res_i+3'd1;
     end
     default:st<=S_IDLE;
    endcase
   end
  end
 end
 // ------------------------------------------------------- host registers
 always @(posedge clk)begin
  if(host_reset)begin
   // RST: held in soft reset until the first access, 250 kbit/s (A/B p.11,
   // p.12).
   mode_r<=HELD;oper<=0;cr<=2'b10;
   if(cold_reset)begin io_rsp_valid<=0;io_rdata<=0;io_error<=0;io_rdata_driven<=0;end
   else if(io_rsp_valid && io_rsp_ready)io_rsp_valid<=0;
  end else begin
   if(io_rsp_valid && io_rsp_ready)io_rsp_valid<=0;
   if(accept)begin
    io_rsp_valid<=1;io_rdata<=0;io_error<=0;io_rdata_driven<=0;
    case(io_address)
     3'd2:if(io_write)begin
      // Writing the operations register after RST or in Base mode selects
      // PC AT mode (A/B p.11).
      oper<=io_wdata;if(mode_r==HELD || mode_r==BASE)mode_r<=AT;
     end else io_error<=1;
     3'd4:begin
      io_rdata_driven<=8'hff;
      // A0 = 0 with WR is illegal (A/B p.2, p.10 Table 7).
      if(io_write)io_error<=1;else io_rdata<=msr;
      if(mode_r==HELD)mode_r<=BASE;
     end
     3'd5:begin
      io_rdata_driven<=8'hff;
      if(io_write)io_error<=!ctl_reset && !(st==S_IDLE || st==S_CMD || pio_serve);
      else begin io_rdata<=data_out;io_error<=!(st==S_RESULT || pio_serve);end
      // The first chip access after RST starts Base mode (A/B p.11).
      if(mode_r==HELD)mode_r<=BASE;
     end
     3'd7:begin
      if(io_write)cr<=io_wdata[1:0];
      else begin io_rdata<={dchg_enable && dchg_low,7'b0};io_rdata_driven<={dchg_enable,7'b0};end
      if(mode_r==HELD)mode_r<=BASE;
      // A control register read during a soft reset with both motor enables
      // off: Special mode with MSEL 1, PC AT mode with MSEL 0 (A/B p.11).
      else if(!io_write && (mode_r==SPECIAL || mode_r==AT) && !oper[2] && !oper[4] && !oper[5])mode_r<=oper[7] ? SPECIAL:AT;
     end
     default:io_error<=1;
    endcase
   end
  end
 end
 /* verilator lint_off UNUSEDSIGNAL */
 // GPL and the end of each DMA cycle are not used.
 wire unused=dma_complete || p[6]!=0;
 /* verilator lint_on UNUSEDSIGNAL */
endmodule
