// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// NEC uPD765A floppy controller working on sector images, modelled by
// function; one controller for drives A and B. Drive A: 40x1x8/9/10 or
// 40x2x8/9, or 80x2x9 with A_CYLINDERS=80; optional drive B: 80x2x9 or
// 40x2x9. 512-byte sectors, 250 kbit/s. No flux or data separator model.
// palim_fdc765 exposes fast, no_drive and b_40_cylinders and ties every
// other extension input of palim_fdc765_core (below) to its neutral value.
module palim_fdc765 #(parameter integer MEDIA_TIMEOUT_CLOCKS=262144,parameter ENABLE_B=0,
 // Cylinders of drive A: 40 for a 5.25 inch drive, 80 for a 3.5 inch 720 KiB one.
 parameter integer A_CYLINDERS=40)(
 input wire clk,cold_reset,system_reset,
 input wire io_valid,output wire io_ready,input wire io_write,input wire [2:0] io_address,input wire [7:0] io_wdata,
 output wire io_rsp_valid,input wire io_rsp_ready,output wire [7:0] io_rdata,output wire io_error,
 input wire drive_ready,media_present,write_protected,
 input wire drive_b_ready,media_b_present,write_b_protected,a_8spt,a_10spt,a_single_sided,
 output wire irq6,drq2,dma_active,input wire tc,dma_complete,
 input wire dma_valid,output wire dma_ready,input wire dma_write,input wire [7:0] dma_wdata,
 output wire dma_rsp_valid,input wire dma_rsp_ready,output wire [7:0] dma_rdata,output wire dma_error,
 output wire media_valid,input wire media_ready,output wire media_write,
 output wire [1:0] media_unit,output wire [10:0] media_lba,output wire [8:0] media_offset,output wire [7:0] media_wdata,output wire media_mark_deleted,
 input wire media_rsp_valid,output wire media_rsp_ready,input wire [7:0] media_rdata,input wire [2:0] media_error,input wire media_deleted,
 output wire [5:0] dor,output wire [7:0] msr,output wire [31:0] io_operations,dma_bytes,media_operations,
 output wire [3:0] state_probe,
 // Drive motion, for a drive sound model. Leave unconnected when not used.
 output wire motion_us_tick,output wire [1:0] motion_active,
 output wire [3:0] motion_srt,output wire [1:0] motion_started,
 // 1 removes mechanical delays: a SEEK or RECALIBRATE ends at the next
 // controller microsecond, with no step time, and each data byte is offered
 // as soon as the previous one is done, with no byte time. Commands,
 // results, status bits, interrupts and DMA requests come in the same order
 // with the same values. 0 is the chip's timing.
 input wire fast,
 // Index 0 is drive A, 1 is drive B. 1: no drive on the cable for that unit,
 // so its TRACK 00 line never becomes active. RECALIBRATE then gives up after
 // 77 step pulses with SE and EC (ST0 70h plus the unit) and SENSE DRIVE
 // STATUS shows TRACK 0 clear. 0, also when the input is left unconnected,
 // is a fitted drive.
 input wire [1:0] no_drive,
 // Drive B: 0 (also when left unconnected) an 80-cylinder 720 KiB drive,
 // 1 a 40-cylinder 360 KiB drive (40x2x9). The sectors of a track and the
 // image layout are the same; only the last cylinder changes.
 input wire b_40_cylinders
);
 /* verilator lint_off UNUSEDSIGNAL */ wire [11:0] lba;wire [1:0] stepped; /* verilator lint_on UNUSEDSIGNAL */
 assign media_lba=lba[10:0];
 palim_fdc765_core #(.MEDIA_TIMEOUT_CLOCKS(MEDIA_TIMEOUT_CLOCKS),.ENABLE_B(ENABLE_B),.A_CYLINDERS(A_CYLINDERS),
  // RECALIBRATE gives up after 77 step pulses (uPD765A data sheet, p.474).
  // Only a drive with more cylinders than that can need them all.
  .RECAL_STEPS(A_CYLINDERS>77 || ENABLE_B!=0 ? 77:0)) fdc(
  .clk(clk),.cold_reset(cold_reset),.system_reset(system_reset),
  .io_valid(io_valid),.io_ready(io_ready),.io_write(io_write),.io_address(io_address),.io_wdata(io_wdata),
  .io_rsp_valid(io_rsp_valid),.io_rsp_ready(io_rsp_ready),.io_rdata(io_rdata),.io_error(io_error),
  .drive_ready(drive_ready),.media_present(media_present),.write_protected(write_protected),
  .drive_b_ready(drive_b_ready),.media_b_present(media_b_present),.write_b_protected(write_b_protected),
  .a_8spt(a_8spt),.a_10spt(a_10spt),.a_single_sided(a_single_sided),
  .irq6(irq6),.drq2(drq2),.dma_active(dma_active),.tc(tc),.dma_complete(dma_complete),
  .dma_valid(dma_valid),.dma_ready(dma_ready),.dma_write(dma_write),.dma_wdata(dma_wdata),
  .dma_rsp_valid(dma_rsp_valid),.dma_rsp_ready(dma_rsp_ready),.dma_rdata(dma_rdata),.dma_error(dma_error),
  .media_valid(media_valid),.media_ready(media_ready),.media_write(media_write),
  .media_unit(media_unit),.media_lba(lba),.media_offset(media_offset),.media_wdata(media_wdata),.media_mark_deleted(media_mark_deleted),
  .media_rsp_valid(media_rsp_valid),.media_rsp_ready(media_rsp_ready),.media_rdata(media_rdata),.media_error(media_error),.media_deleted(media_deleted),
  .dor(dor),.msr(msr),.io_operations(io_operations),.dma_bytes(dma_bytes),.media_operations(media_operations),.state_probe(state_probe),
  .motion_us_tick(motion_us_tick),.motion_active(motion_active),.motion_srt(motion_srt),.motion_started(motion_started),.motion_stepped(stepped),.fast(fast),
  // Extension inputs at their neutral values: 250 kbit/s timebase, DOR only
  // from io_address 2, drive selection from the DOR, fixed geometry. A
  // missing drive is a TRACK 00 line that never becomes active.
  .timer_tick(1'b1),.timebase(6'd47),.select_from_command(1'b0),.ext_dor_load(1'b0),.ext_dor(6'd0),
  .ext_geometry(1'b0),.ext_last_cylinder_a(8'd0),.ext_last_cylinder_b(8'd0),.ext_spt_a(5'd0),.ext_spt_b(5'd0),
  .ext_single_sided(2'b0),.ext_double_step(2'b0),.ext_no_marks(2'b0),.ext_no_track0(no_drive),.b_40_cylinders(b_40_cylinders)
 );
endmodule

// The controller itself. Extensions, all neutral in palim_fdc765:
// - timebase: clocks per controller microsecond minus one. Every internal
//   timer (step rate, reset and READY polling, byte slot and overrun) counts
//   it, as the chip's timers follow its clock. 47 is 250 kbit/s at 48 MHz.
// - select_from_command: the drive is selected by the command's unit bits,
//   not by the DOR drive and motor bits.
// - ext_dor_load/ext_dor: load the DOR without an io access.
// - ext_geometry and ext_*: per-drive geometry and medium state for A and B.
//   ext_no_track0 acts with or without ext_geometry.
// - RECAL_STEPS: 0 lets the head follow the PCN; a RECALIBRATE
//   on a unit whose TRACK 00 never becomes active gives up after 77 steps.
//   Otherwise the head position is tracked and RECALIBRATE gives up after
//   this many steps, for drive B and, if A_CYLINDERS is larger, for drive A.
//   The head is then that many cylinders nearer to track 0 and the PCN is 0.
// - ST3_TS_IS_WP: ST3 bit 3 repeats the write-protect status.
// - MISSING_MARK_CLOCKS: how long an unreadable medium takes to fail.
// - timer_tick and TICK_TIMERS: with TICK_TIMERS=0 timer_tick must be 1 and
//   the timers count clocks. With TICK_TIMERS=1 timer_tick is the
//   chip clock (32 times the data rate) as a clock enable: the controller
//   microsecond is timebase+1 ticks and the byte slot 32*(timebase+1) ticks.
/* verilator lint_off DECLFILENAME */
module palim_fdc765_core #(parameter integer MEDIA_TIMEOUT_CLOCKS=262144,parameter ENABLE_B=0,
 parameter integer A_CYLINDERS=40,parameter integer RECAL_STEPS=0,parameter ST3_TS_IS_WP=0,
 parameter integer MISSING_MARK_CLOCKS=1,parameter TICK_TIMERS=0)(
 input wire clk,cold_reset,system_reset,
 input wire io_valid,output wire io_ready,input wire io_write,input wire [2:0] io_address,input wire [7:0] io_wdata,
 output reg io_rsp_valid,input wire io_rsp_ready,output reg [7:0] io_rdata,output reg io_error,
 input wire drive_ready,media_present,write_protected,
 input wire drive_b_ready,media_b_present,write_b_protected,a_8spt,a_10spt,a_single_sided,
 output wire irq6,drq2,dma_active,input wire tc,dma_complete,
 input wire dma_valid,output wire dma_ready,input wire dma_write,input wire [7:0] dma_wdata,
 output reg dma_rsp_valid,input wire dma_rsp_ready,output reg [7:0] dma_rdata,output reg dma_error,
 output wire media_valid,input wire media_ready,output wire media_write,
 output wire [1:0] media_unit,output wire [11:0] media_lba,output wire [8:0] media_offset,output wire [7:0] media_wdata,output wire media_mark_deleted,
 input wire media_rsp_valid,output wire media_rsp_ready,input wire [7:0] media_rdata,input wire [2:0] media_error,input wire media_deleted,
 output reg [5:0] dor,output wire [7:0] msr,output reg [31:0] io_operations,dma_bytes,media_operations,
 output wire [3:0] state_probe,
 output wire motion_us_tick,output wire [1:0] motion_active,
 output wire [3:0] motion_srt,output reg [1:0] motion_started,
 // One clock when a SEEK or RECALIBRATE issues at least one step pulse.
 output reg [1:0] motion_stepped,
 input wire timer_tick,input wire [5:0] timebase,input wire select_from_command,input wire ext_dor_load,input wire [5:0] ext_dor,
 input wire ext_geometry,input wire [7:0] ext_last_cylinder_a,ext_last_cylinder_b,input wire [4:0] ext_spt_a,ext_spt_b,
 // Index 0 is drive A, 1 is drive B. double_step: the medium has half the
 // drive's track density. no_marks: no address mark readable at the current
 // rate. no_track0: TRACK 00 never becomes active (no drive connected).
 input wire [1:0] ext_single_sided,ext_double_step,ext_no_marks,ext_no_track0,
 // Without ext_geometry, drive B has 40 cylinders instead of 80.
 input wire b_40_cylinders,
 // 1 removes mechanical delays: no step time and no byte time (see
 // palim_fdc765). The READY polling, the overrun limit, the backend
 // time-out and the missing address mark time are kept.
 input wire fast
);
 localparam [3:0] IDLE=0,ARGS=1,DISPATCH=2,MREQ=3,MWAIT=4,BYTE=5,DWAIT=6,RESULT=7,FID=8,FIDWAIT=9,FILLREQ=10,FILLWAIT=11,DRAIN=12,MISSING=13;
 reg [3:0] state;reg [7:0] command,args[0:6],results[0:6];reg [3:0] arg_count,arg_need;
 // RESULT has at most seven bytes. SCAN uses only the predicate STP == 2;
 // every other raw STP byte steps by one sector.
 reg [2:0] result_count,result_index;reg scan_step_two;
 reg [7:0] cylinder,head,sector,size_code,eot,pcn,target,seek_st0;
 reg [1:0] unit;
 wire [4:0] op=command[4:0];
 /* verilator lint_off UNUSEDSIGNAL */ reg [7:0] srt_hut;reg nd,irq_pending,result_irq,seek_active,seek_pending; /* verilator lint_on UNUSEDSIGNAL */
 reg [7:0] pcn_b,target_b,seek_st0_b;reg seek_active_b,seek_pending_b;reg [21:0] seek_delay_b;
 // SEEK and RECALIBRATE refused because the unit is not fitted: a status and
 // the HD bit of the command for each, apart from those of the fitted drives.
 reg [3:1] refused_pending,refused_head;
 wire [1:0] active_unit=state==DISPATCH ? args[0][1:0]:unit;
 wire unit_ready=active_unit==0 ? drive_ready:(ENABLE_B && active_unit==1 && drive_b_ready);
 wire unit_present=active_unit==0 ? media_present:(ENABLE_B && active_unit==1 && media_b_present);
 wire unit_protected=active_unit==0 ? write_protected:write_b_protected;
 wire [7:0] current_pcn=active_unit==1 && ENABLE_B ? pcn_b:pcn;
 // Head position. With RECAL_STEPS=0 the head is where the PCN says. Else
 // the offset holds how far the head is from the PCN after a RECALIBRATE
 // that ran out of steps: 2 at most from cylinder 79, more only if further
 // seeks and failing RECALIBRATEs follow. It saturates at 7.
 localparam TRACK_HEAD=RECAL_STEPS!=0,TRACK_A=TRACK_HEAD && A_CYLINDERS>RECAL_STEPS;
 localparam [7:0] RECAL_LIMIT=TRACK_HEAD ? 8'(RECAL_STEPS):8'd77;
 reg [2:0] offset_a,offset_b,offset_next_a,offset_next_b;
 wire [7:0] current_offset=active_unit==1 && ENABLE_B ? (TRACK_HEAD ? {5'b0,offset_b}:8'd0):(TRACK_A ? {5'b0,offset_a}:8'd0);
 wire [7:0] current_position=current_pcn+current_offset;
 wire unit_double_step=ext_geometry && (active_unit==1 ? ext_double_step[1]:ext_double_step[0]);
 wire unit_no_marks=active_unit==1 ? ext_no_marks[1]:ext_no_marks[0];
 wire unit_no_track0=active_unit==1 ? ext_no_track0[1]:ext_no_track0[0];
 // Cylinder recorded in the IDs under the head; a half-density medium has
 // tracks only at even head positions.
 wire [7:0] id_cylinder=unit_double_step ? {1'b0,current_position[7:1]}:current_position;
 wire id_valid=!unit_double_step || !current_position[0];
 wire recal_fail=(TRACK_HEAD && current_position>RECAL_LIMIT) || unit_no_track0;
 wire [7:0] recal_distance=recal_fail ? RECAL_LIMIT:current_position;
 wire [7:0] recal_excess=current_position-recal_distance;
 wire [2:0] recal_left=unit_no_track0 ? 3'd0:recal_excess[7:3]!=0 ? 3'd7:recal_excess[2:0];
 // byte_limit is one byte time less one clock; the overrun counter reaches it
 // one byte after the slot opens. byte_period, from a load to the slot, is
 // the same counting clocks (the load takes a clock). Counting ticks, the
 // first tick after a load or after the slot opens comes up to one tick
 // later, so the slot needs one more tick and the overrun does not.
 localparam [10:0] BYTE_EXTRA=TICK_TIMERS ? 11'd1:11'd0;
 wire [10:0] byte_limit={timebase,5'b11111};
 wire [10:0] byte_period=byte_limit+BYTE_EXTRA;
 // SEEK/RECALIBRATE dispatches one command at a time. Select the drive before
 // computing its delay, rather than synthesizing a multiplier for each drive.
 // Drive A keeps the low 21 bits and drive B the low 22, for any raw input byte.
 // The top bit is only set by seeks longer than any supported drive needs.
 /* verilator lint_off UNUSEDSIGNAL */ wire [22:0] command_seek_delay; /* verilator lint_on UNUSEDSIGNAL */
 // The command registers the number of steps; the product is loaded one clock
 // later (seek_load). A microsecond that ends in the clock of the load is
 // counted in the next one (seek_late), so the seek lasts the same.
 reg [7:0] seek_steps;reg seek_load,seek_load_b,seek_late,seek_late_b;
 wire [7:0] command_steps=op==7 ? recal_distance:args[1]>current_pcn ? args[1]-current_pcn:current_pcn-args[1];
 palim_fdc765_seek_delay seek_calculation(.from_cylinder(seek_steps),.to_cylinder(8'd0),
  .rate(srt_hut[7:4]),.recalibrate(1'b1),.delay_us(command_seek_delay));
 localparam [7:0] A_LAST_CYLINDER=8'(A_CYLINDERS-1);
 wire [7:0] b_last_cylinder=ext_geometry ? ext_last_cylinder_b:b_40_cylinders ? 8'd39:8'd79;
 wire [7:0] last_cylinder=active_unit==1 && ENABLE_B ? b_last_cylinder:ext_geometry ? ext_last_cylinder_a:A_LAST_CYLINDER;
 wire unit_10spt=active_unit==0 && a_10spt && !a_8spt;
 wire [7:0] sectors_per_track=active_unit==0 && a_8spt ? 8'd8:unit_10spt ? 8'd10:8'd9;
 wire [7:0] spt=ext_geometry ? {3'b0,active_unit==1 ? ext_spt_b:ext_spt_a}:sectors_per_track;
 wire unit_single_sided=ext_geometry ? (active_unit==1 ? ext_single_sided[1]:ext_single_sided[0]):active_unit==0 && a_single_sided;
 wire media_head_valid=!unit_single_sided || head==0;
 // Unit-level READY inputs abstract the two supported physical drives.
 // Reuse the reset countdown for the 2.048 ms per drive polling interval at 4 MHz.
 reg ready_poll_started;reg [1:0] ready_sample,ready_pending;
 wire [1:0] ready_levels={ENABLE_B && drive_b_ready,drive_ready};
 reg [3:0] reset_pending;reg [10:0] reset_delay;
 reg [5:0] divider;wire us_tick=timer_tick && divider==timebase;reg [20:0] seek_delay;
 assign motion_us_tick=us_tick;assign motion_active={seek_active_b,seek_active};assign motion_srt=srt_hut[7:4];
 reg [8:0] offset;reg [7:0] buffer,fmt_c,fmt_r;
 // Sectors left to format. SC never exceeds the sectors per track, so the
 // fifth bit is only used by 15 and 18 sector media.
 reg [4:0] fmt_left;
 // FORMAT writes the side selected by HD in the command. A sector image
 // holds only IDs whose H is that side and whose N is 2.
 // Keep the comparisons of the whole bytes so rejecting a raw ID never
 // truncates it into a valid one. CHRN command/result bytes retain their
 // full width.
 reg fmt_head_valid,fmt_size_valid;
 reg [1:0] fmt_index;reg [10:0] byte_timer,overrun_timer;
 reg terminal_seen,byte_done,draining,control_mark;
 reg media_pending,media_canceled;reg [$clog2(MEDIA_TIMEOUT_CLOCKS)-1:0] media_wait;
 localparam integer MISSING_BITS=$clog2(MISSING_MARK_CLOCKS+1);
 reg [MISSING_BITS-1:0] missing_wait;
 // SCAN, over the bytes of the sector compared so far: bit 0, a disk byte was
 // lower than the host's; bit 1, a disk byte was higher. FFh on either side is
 // a mask byte that always meets the condition (uPD765A data sheet, p.472).
 reg [1:0] scan_relation;
 wire reading=op==6 || op==12 || op==2;
 wire writing=op==5 || op==9;
 wire scanning=op==17 || op==25 || op==29;
 wire execution=state>=MREQ && state<=DWAIT || state==FID || state==FIDWAIT || state==FILLREQ || state==FILLWAIT || state==DRAIN || state==MISSING;
 // The byte time is over; always over when fast.
 wire byte_due=byte_timer==0 || fast;
 wire slot=(state==BYTE || state==FID) && byte_due;
 wire selected_drive=select_from_command || (dor[1:0]==active_unit && (active_unit==0 ? dor[4]:dor[5]));
 wire disk_ok=selected_drive && unit_ready && unit_present;
 wire reset_write=io_valid && io_ready && io_write && io_address==2 && !io_wdata[2] || ext_dor_load && !ext_dor[2];
 assign state_probe=state;
 assign irq6=dor[3] && (irq_pending || seek_pending || seek_pending_b || refused_pending!=0 || (nd && slot));
 assign drq2=dor[3] && !nd && slot;
 assign dma_active=execution && !nd;
 assign io_ready=!io_rsp_valid && !cold_reset && !system_reset;
 wire io_accept=io_valid && io_ready;
 wire cpu_byte=io_accept && io_address==5 && nd && slot && (io_write==!reading);
 assign dma_ready=!dma_rsp_valid && !cold_reset && !system_reset && dor[2] && slot && !nd;
 wire dma_accept=dma_valid && dma_ready;
 wire [7:0] scan_host=dma_accept ? dma_wdata:io_wdata;
 wire scan_masked=buffer==8'hff || scan_host==8'hff;
 wire sector_exists=sector>=1 && sector<=spt;
 assign media_valid=sector_exists && (state==MREQ || (state==FILLREQ && byte_due)) && !media_pending && media_head_valid && dor[2] && !cold_reset && !system_reset && !reset_write;
 assign media_write=writing || state==FILLREQ;
 // Raw single-sided images contain one track per cylinder, not padding.
 wire [11:0] track=unit_single_sided ? 12'(cylinder):12'(cylinder)*12'd2+12'(head);
 // Sparse 8/9/10-sector product; low 11 bits match raw CHRN arithmetic.
 wire [11:0] lba_fixed=(track<<3)+(unit_10spt ? (track<<1):sectors_per_track==9 ? track:12'd0)+12'(sector)-12'd1;
 wire [11:0] lba_ext=12'(track*12'(spt))+12'(sector)-12'd1;
 assign media_lba=ext_geometry ? lba_ext:lba_fixed;
 assign media_unit=unit;
 assign media_offset=offset;
 assign media_wdata=state==FILLREQ ? (draining ? 8'b0:args[4]):buffer;
 assign media_mark_deleted=op==9;
 assign media_rsp_ready=media_pending && !cold_reset;
 // A drive's busy bit is set by its SEEK or RECALIBRATE and cleared by the
 // SENSE INTERRUPT STATUS that reports its end (uPD765A data sheet, p.473).
 wire [3:0] drive_busy={refused_pending,1'b0} | {2'b0,seek_active_b || seek_pending_b,seek_active || seek_pending};
 assign msr={!dor[2] ? 1'b0:(state==IDLE || state==ARGS || state==RESULT || (nd && slot)),
              (state==RESULT || (nd && state==BYTE && reading)),(nd && execution),
              (state!=IDLE),drive_busy};
 wire track0=current_position==0 && !unit_no_track0;
 wire st3_two_side=ST3_TS_IS_WP ? unit_protected:1'b0;
 // The command ends after the sector whose number is EOT (uPD765A data sheet,
 // p.467), so an EOT lower than R is never reached and the transfer goes on
 // until TC or a missing sector. With STP=2, SCAN also ends on the sector
 // before EOT, where the next step would pass it.
 wire last_sector=sector==eot || (scanning && scan_step_two && sector+8'd1==eot);
 task automatic result7(input [7:0] st0,st1,st2,input [7:0] c,h,r,n);
  begin
   results[0]<=st0;results[1]<=st1;results[2]<=st2;results[3]<=c;results[4]<=h;results[5]<=r;results[6]<=n;
   result_count<=7;result_index<=0;state<=RESULT;irq_pending<=1;result_irq<=1;terminal_seen<=0;draining<=0;
  end
 endtask
 task automatic failure(input [7:0] st1,st2);
  result7(8'h40 | {5'b0,head[0],unit},st1,st2,cylinder,head,sector,size_code);
 endtask
 task automatic normal_done(input [7:0] st2);
  begin
   if(sector!=eot)result7({5'b0,head[0],unit},0,st2,cylinder,head,sector+1'b1,size_code);
   else if(command[7])result7({5'b0,head[0],unit},0,st2,head[0] ? cylinder+1'b1:cylinder,{7'b0,!head[0]},1,size_code);
   else result7({5'b0,head[0],unit},0,st2,cylinder+1'b1,head,1,size_code);
  end
 endtask
 task automatic next_sector;
  begin
   offset<=0;byte_done<=0;control_mark<=0;scan_relation<=0;
   if(!last_sector)begin
    // EOT is a command limit, not an assertion of the image's geometry.
    // TC may stop successfully before it; a later missing ID must not alias
    // the following head's LBA or consume another write/DMA byte.
    if({1'b0,sector}+(scanning && scan_step_two ? 9'd2:9'd1)>{1'b0,spt})
     result7(8'h40 | {5'b0,head[0],unit},8'h04,0,cylinder,head,sector+(scanning && scan_step_two ? 8'd2:8'd1),size_code);
    else begin sector<=sector+(scanning && scan_step_two ? 8'd2:8'd1);state<=writing ? BYTE:MREQ;end
   end
   else if(command[7] && !head[0])begin
    // Without TC, MT attempts side1. Report missing data before another DMA
    // byte or backend request can alias the next cylinder of a one-side image.
    if(unit_single_sided)result7(8'h40 | {5'b0,1'b1,unit},8'h04,0,cylinder,1,1,size_code);
    else begin head<=1;sector<=1;state<=writing ? BYTE:MREQ;end
   end
   else failure(8'h80,scanning ? 8'h04:8'b0);
  end
 endtask
 task automatic advance_byte;
  begin
   byte_done<=0;byte_timer<=byte_period;overrun_timer<=0;
   if(offset==511)begin
    if(control_mark)failure(0,8'h40);
    else if(terminal_seen || tc)normal_done(scanning && scan_relation==0 ? 8'h08:8'b0);
    else if(scanning && (scan_relation==0 || (op==25 && !scan_relation[1]) || (op==29 && !scan_relation[0])))normal_done(scan_relation==0 ? 8'h08:8'b0);
    else next_sector();
   end else begin
    offset<=offset+1'b1;
    if(terminal_seen || tc)begin draining<=1;state<=writing ? FILLREQ:MREQ;end
    else state<=writing ? BYTE:MREQ;
   end
  end
 endtask
 // A DOR load from io_address 2 or from ext_dor. Bit 2 low is a reset; it
 // clears the PCNs and the head positions with them.
 task automatic load_dor(input [5:0] value);
  begin
   dor<=value;
   if(!value[2])begin
    state<=IDLE;irq_pending<=0;seek_active<=0;seek_pending<=0;reset_pending<=0;reset_delay<=0;ready_poll_started<=0;ready_pending<=0;ready_sample<=0;pcn<=0;pcn_b<=0;seek_active_b<=0;seek_pending_b<=0;refused_pending<=0;terminal_seen<=0;media_canceled<=media_pending && !media_rsp_valid;
    offset_a<=0;offset_b<=0;
   end
   else if(!dor[2])reset_delay<=1024;
  end
 endtask
 integer j;reg [1:0] pending_unit,refused_unit;
 always @*begin
  pending_unit=0;for(integer k=3;k>=0;k=k-1)if(reset_pending[k])pending_unit=2'(k);
  refused_unit=refused_pending[1] ? 2'd1:refused_pending[2] ? 2'd2:2'd3;
 end
 always @(posedge clk)begin
  motion_started<=0;motion_stepped<=0;
  if(cold_reset)begin
   io_rsp_valid<=0;io_rdata<=0;io_error<=0;dma_rsp_valid<=0;dma_rdata<=0;dma_error<=0;
   io_operations<=0;dma_bytes<=0;media_operations<=0;dor<=0;state<=IDLE;
   command<=0;arg_count<=0;arg_need<=0;result_count<=0;result_index<=0;scan_step_two<=0;
   cylinder<=0;head<=0;sector<=1;size_code<=2;eot<=9;pcn<=0;target<=0;seek_st0<=0;unit<=0;
   pcn_b<=0;target_b<=0;seek_st0_b<=0;seek_active_b<=0;seek_pending_b<=0;seek_delay_b<=0;refused_pending<=0;refused_head<=0;
   srt_hut<=0;nd<=0;irq_pending<=0;result_irq<=0;seek_active<=0;seek_pending<=0;seek_delay<=0;
   seek_steps<=0;seek_load<=0;seek_load_b<=0;seek_late<=0;seek_late_b<=0;
   reset_pending<=0;reset_delay<=0;ready_poll_started<=0;ready_sample<=0;ready_pending<=0;divider<=0;offset<=0;buffer<=0;fmt_index<=0;fmt_left<=0;
   fmt_c<=0;fmt_head_valid<=1;fmt_r<=1;fmt_size_valid<=1;byte_timer<=0;overrun_timer<=0;
   terminal_seen<=0;byte_done<=0;draining<=0;control_mark<=0;scan_relation<=0;
   media_pending<=0;media_canceled<=0;media_wait<=0;
   offset_a<=0;offset_b<=0;offset_next_a<=0;offset_next_b<=0;missing_wait<=0;
   for(j=0;j<7;j=j+1)args[j]<=0;for(j=0;j<7;j=j+1)results[j]<=0;
  end else begin
   if(timer_tick)divider<=us_tick ? 0:divider+1'b1;
   if(io_rsp_valid && io_rsp_ready)io_rsp_valid<=0;
   if(dma_rsp_valid && dma_rsp_ready)dma_rsp_valid<=0;
   if(byte_timer!=0 && timer_tick)byte_timer<=byte_timer-1'b1;
   if(tc && execution)terminal_seen<=1;
   if(dma_complete && execution)byte_done<=1;
   if(seek_load)begin seek_load<=0;seek_delay<=command_seek_delay[20:0];end
   if(seek_load_b)begin seek_load_b<=0;seek_delay_b<=command_seek_delay[21:0];end
   if(seek_late)begin seek_late<=0;seek_delay<=seek_delay-1'b1;end
   if(seek_late_b)begin seek_late_b<=0;seek_delay_b<=seek_delay_b-1'b1;end
   if(us_tick)begin
    if(reset_delay!=0)begin
     reset_delay<=reset_delay-1'b1;
     if(reset_delay==1 && !ready_poll_started)begin
      // Keep the reset-completion report; do not synthesize
      // another READY edge from initial levels observed at reset release.
      if(drive_ready)begin reset_pending<=15;irq_pending<=1;end
      ready_poll_started<=1;ready_sample<=ready_levels;
     end
    end else if(dor[2] && ready_poll_started && state==IDLE)begin
     // Poll between commands, including asynchronous seeks. A transfer or a
     // retained result cannot be overwritten by a READY attention.
     reset_delay<=2047;
     ready_pending<=ready_pending | (ready_sample ^ ready_levels);
     if(ready_sample!=ready_levels)irq_pending<=1;
     ready_sample<=ready_levels;
    end
    if(seek_active)begin
     if(seek_load && seek_steps!=0 && !fast)seek_late<=1;
     else if(!seek_load && seek_delay!=0 && !fast)seek_delay<=seek_delay-1'b1;
     else begin seek_active<=0;pcn<=target;seek_pending<=1;irq_pending<=1;if(TRACK_A)offset_a<=offset_next_a;end
    end
   end
   if(us_tick && ENABLE_B && seek_active_b)begin
    if(seek_load_b && seek_steps!=0 && !fast)seek_late_b<=1;
    else if(!seek_load_b && seek_delay_b!=0 && !fast)seek_delay_b<=seek_delay_b-1'b1;
    else begin seek_active_b<=0;pcn_b<=target_b;seek_pending_b<=1;irq_pending<=1;if(TRACK_HEAD)offset_b<=offset_next_b;end
   end
   if(slot && !dma_accept && !cpu_byte)begin
    if(!timer_tick)begin end
    else if(overrun_timer==byte_limit)failure(8'h10,0);else overrun_timer<=overrun_timer+1'b1;
   end else overrun_timer<=0;
   if(media_valid && media_ready)begin media_pending<=1;media_canceled<=0;media_wait<=0;media_operations<=media_operations+1'b1;state<=state==FILLREQ ? FILLWAIT:MWAIT;end
   if(media_pending)begin
    media_wait<=media_wait+1'b1;
    if(32'(media_wait)==MEDIA_TIMEOUT_CLOCKS-1 && !media_canceled)begin media_canceled<=1;failure(8'h10,0);end
   end
   if(media_pending && media_rsp_valid)begin
    media_pending<=0;media_canceled<=0;
    if(!media_canceled && dor[2] && !system_reset && !reset_write)begin
     if(media_error!=0)failure(media_error[0] ? 8'h04:8'h20,media_error[2] ? 8'h20:8'b0);
     else if(state==MWAIT)begin
      if(writing)state<=DWAIT;
      else begin
       buffer<=media_rdata;
       if(offset==0 && !scanning && media_deleted!=(op==12))begin
        if(command[5])next_sector();else begin control_mark<=1;state<=draining ? DRAIN:BYTE;end
       end else state<=draining ? DRAIN:BYTE;
      end
     end else if(state==FILLWAIT)begin
      if(offset==511)begin
       if(draining)normal_done(0);
       else if(fmt_left==1)result7({5'b0,head[0],unit},0,0,cylinder,head,sector,size_code);
       else if(terminal_seen)failure(8'h10,0);
       else begin fmt_left<=fmt_left-1'b1;fmt_index<=0;offset<=0;state<=FID;end
      end else begin offset<=offset+1'b1;byte_timer<=byte_period;state<=FILLREQ;end
     end
    end
   end
   if(dma_accept || cpu_byte)begin
    if(dma_accept)begin dma_rsp_valid<=1;dma_rdata<=reading ? buffer:8'b0;dma_error<=dma_write==reading;dma_bytes<=dma_bytes+1'b1;end
    if((dma_accept && dma_write==reading))failure(8'h10,0);
    else if(state==FID)begin
     case(fmt_index)
      0:fmt_c<=dma_accept ? dma_wdata:io_wdata;
      1:fmt_head_valid<=(dma_accept ? dma_wdata:io_wdata)=={7'b0,head[0]};
      2:fmt_r<=dma_accept ? dma_wdata:io_wdata;
      3:fmt_size_valid<=(dma_accept ? dma_wdata:io_wdata)==2;
     endcase
     state<=FIDWAIT;if(cpu_byte)byte_done<=1;
    end else begin
     if(writing)begin buffer<=dma_accept ? dma_wdata:io_wdata;state<=MREQ;end
     else begin
      if(scanning && !scan_masked)scan_relation<=scan_relation | {buffer>scan_host,buffer<scan_host};
      state<=DWAIT;
     end
     if(cpu_byte)byte_done<=1;
    end
   end
   // EOT is a command limit; reject a missing physical sector only when reached.
   if(state==MREQ && !sector_exists && !media_pending)failure(8'h04,0);
   // Also cover a media-geometry change before a queued backend request.
   // Never issue a new request for an absent side, even outside DISPATCH.
   if((state==MREQ || state==FILLREQ) && !media_pending && !media_head_valid)failure(8'h04,0);
   if(state==DWAIT && byte_done)advance_byte();
   if(state==DRAIN && byte_due)advance_byte();
   // No address mark found: the chip gives up after the index hole has
   // passed twice. Missing address mark in ST1.
   if(state==MISSING)begin
    if(32'(missing_wait)==MISSING_MARK_CLOCKS-1)failure(8'h01,0);else missing_wait<=missing_wait+1'b1;
   end
   if(state==FIDWAIT && byte_done)begin
    byte_done<=0;byte_timer<=byte_period;
    if(fmt_index==3)begin
     if(fmt_c!=id_cylinder || !id_valid || !fmt_head_valid || fmt_r==0 || fmt_r>spt || !fmt_size_valid)failure(8'h04,0);
     else begin cylinder<=fmt_c;sector<=fmt_r;size_code<=2;offset<=0;state<=FILLREQ;end
    end else if(terminal_seen)failure(8'h10,0);
    else begin fmt_index<=fmt_index+1'b1;state<=FID;end
   end
   if(state==DISPATCH)begin
    unit<=args[0][1:0];
    if(op==3)begin srt_hut<=args[0];nd<=args[1][0];state<=IDLE;end
    else if(op==8)begin
     result_index<=0;state<=RESULT;irq_pending<=0;result_irq<=0;
     if(seek_pending)begin results[0]<=seek_st0;results[1]<=pcn;result_count<=2;seek_pending<=0;end
     else if(ENABLE_B && seek_pending_b)begin results[0]<=seek_st0_b;results[1]<=pcn_b;result_count<=2;seek_pending_b<=0;end
     else if(refused_pending!=0)begin results[0]<=8'h68 | {5'b0,refused_head[refused_unit],refused_unit};results[1]<=pcn;result_count<=2;refused_pending[refused_unit]<=0;end
     else if(ready_pending[0])begin results[0]<=ready_sample[0] ? 8'hc0:8'hc8;results[1]<=pcn;result_count<=2;ready_pending[0]<=0;end
     else if(ENABLE_B && ready_pending[1])begin results[0]<=ready_sample[1] ? 8'hc1:8'hc9;results[1]<=pcn_b;result_count<=2;ready_pending[1]<=0;end
     else if(reset_pending!=0)begin results[0]<=8'hc0 | {6'b0,pending_unit};results[1]<=0;result_count<=2;reset_pending[pending_unit]<=0;end
     else begin results[0]<=8'h80;result_count<=1;end
    end else if(op==4)begin
     results[0]<={1'b0,unit_protected,unit_ready,track0,st3_two_side,args[0][2:0]};result_count<=1;result_index<=0;state<=RESULT;result_irq<=0;
    end else if(op==7 || op==15)begin
     // A RECALIBRATE that runs out of steps ends with SE and EC.
     if(ENABLE_B && args[0][1:0]==1)begin
      target_b<=op==7 ? 0:args[1];seek_st0_b<=(op==7 && recal_fail ? 8'h70:8'h20) | {5'b0,args[0][2:0]};
      if(!unit_ready || (op==15 && args[1]>b_last_cylinder))begin seek_st0_b<=8'h68 | {5'b0,args[0][2:0]};seek_pending_b<=1;irq_pending<=1;end
      else begin motion_started[1]<=1;motion_stepped[1]<=command_steps!=0;seek_active_b<=1;seek_steps<=command_steps;seek_load_b<=1;offset_next_b<=op==7 ? recal_left:offset_b;end
     end else if(args[0][1:0]!=0)begin refused_pending[args[0][1:0]]<=1;refused_head[args[0][1:0]]<=args[0][2];irq_pending<=1;
     end else begin
      target<=op==7 ? 0:args[1];seek_st0<=(op==7 && recal_fail ? 8'h70:8'h20) | {5'b0,args[0][2:0]};
      if(!unit_ready || (!ext_geometry && (op==15 && args[1]>A_LAST_CYLINDER)) || (ext_geometry && op==15 && args[1]>ext_last_cylinder_a))begin seek_st0<=8'h68 | {5'b0,args[0][2:0]};seek_pending<=1;irq_pending<=1;end
      else begin motion_started[0]<=1;motion_stepped[0]<=command_steps!=0;seek_active<=1;seek_steps<=command_steps;seek_load<=1;offset_next_a<=op==7 ? recal_left:offset_a;end
     end
     state<=IDLE;
    end else begin
     cylinder<=op==10 ? id_cylinder:args[1];head<=op==10 || op==13 ? {7'b0,args[0][2]}:args[2];sector<=op==10 ? 1:args[3];size_code<=op==10 || op==13 ? 2:args[4];eot<=args[5];
     offset<=0;terminal_seen<=0;byte_done<=0;draining<=0;control_mark<=0;scan_relation<=0;byte_timer<=byte_period;missing_wait<=0;
     if(!unit_ready)result7(8'h48 | {5'b0,args[0][2:0]},0,0,args[1],args[2],args[3],args[4]);
     else if(!disk_ok || (!command[6] && !ext_geometry))result7(8'h40 | {5'b0,args[0][2:0]},8'h04,0,args[1],args[2],args[3],args[4]);
     else if((writing || op==13) && unit_protected)result7(8'h40 | {5'b0,args[0][2:0]},8'h02,0,args[1],args[2],args[3],args[4]);
     // An FM command on an MFM medium, a medium written at another rate, a
     // head between the tracks of a half-density medium or side 1 of a
     // one-sided medium: no address mark. FORMAT writes without looking.
     else if(ext_geometry && op!=13 && (unit_no_marks || !command[6] || !id_valid || (unit_single_sided && args[0][2])))state<=MISSING;
     // HD in the command selects the side, for every command. Side 1 of a
     // single-sided medium has no sectors.
     else if(unit_single_sided && args[0][2])
      result7(8'h40 | {5'b0,args[0][2:0]},8'h04,0,id_cylinder,1,1,2);
     else if(op==10)result7({5'b0,args[0][2:0]},0,0,id_cylinder,{7'b0,args[0][2]},1,2);
     else if(op==13)begin
      if(args[1]!=2 || args[2]==0 || args[2]>spt)failure(8'h04,0);
      else begin fmt_left<=args[2][4:0];fmt_index<=0;state<=FID;end
     // READ A TRACK counts sectors up to EOT instead (p.471); one that starts
     // past EOT is still refused.
     // H is compared with the ID field (uPD765A data sheet, p.471). The IDs
     // of a sector image carry their own side, so another H is not found.
     end else if(args[1]!=id_cylinder || args[1]>last_cylinder || args[2]!={7'b0,args[0][2]} || args[3]==0 || args[3]>spt || args[4]!=2 || (op==2 && args[5]<args[3]))
      result7(8'h40 | {5'b0,args[0][2:0]},8'h04,args[1]!=id_cylinder ? 8'h10:8'b0,args[1],args[2],args[3],args[4]);
     else state<=writing ? BYTE:MREQ;
    end
   end
   if(io_accept)begin
    io_rsp_valid<=1;io_rdata<=0;io_error<=0;io_operations<=io_operations+1'b1;
    if(io_write)begin
     if(io_address==2)load_dor(io_wdata[5:0]);
     else if(io_address!=5)io_error<=1;
     else if(!dor[2])begin end
     else if(state==IDLE)begin
      command<=io_wdata;arg_count<=0;result_index<=0;
      case(io_wdata[4:0])
       3:begin arg_need<=2;state<=ARGS;end
       4,7,10:begin arg_need<=1;state<=ARGS;end
       8:state<=DISPATCH;
       15:begin arg_need<=2;state<=ARGS;end
       13:begin arg_need<=5;state<=ARGS;end
       2,5,6,9,12,17,25,29:begin arg_need<=8;state<=ARGS;end
       default:begin results[0]<=8'h80;result_count<=1;state<=RESULT;result_irq<=0;end
      endcase
     end else if(state==ARGS)begin
      if(arg_count==7)scan_step_two<=io_wdata==2;else args[arg_count[2:0]]<=io_wdata;
      arg_count<=arg_count+1'b1;if(arg_count+1'b1==arg_need)state<=DISPATCH;
     end
     else if(!cpu_byte)io_error<=1;
    end else if(io_address==4)io_rdata<=msr;
    else if(io_address==5 && state==RESULT)begin
     io_rdata<=results[result_index[2:0]];if(result_irq)irq_pending<=0;
     if(result_index+1'b1==result_count)begin state<=IDLE;result_index<=0;end else result_index<=result_index+1'b1;
    end else if(cpu_byte)io_rdata<=buffer;
    else begin io_rdata<=8'hff;io_error<=1;end
   end
   if(ext_dor_load)load_dor(ext_dor);
   if(system_reset)begin
    dor<=0;state<=IDLE;irq_pending<=0;seek_active<=0;seek_pending<=0;reset_pending<=0;reset_delay<=0;ready_poll_started<=0;ready_pending<=0;ready_sample<=0;pcn<=0;pcn_b<=0;seek_active_b<=0;seek_pending_b<=0;refused_pending<=0;terminal_seen<=0;media_canceled<=media_pending && !media_rsp_valid;
    offset_a<=0;offset_b<=0;
   end
  end
 end
endmodule
/* verilator lint_on DECLFILENAME */
