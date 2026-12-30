// SPDX-License-Identifier: GPL-3.0-or-later
// Frozen copy of rtl/chips/palim_wd37c65.sv at 757694d (sha256 0f52a089...27dd9),
// module renamed to palim_wd37c65_previous, core instance to palim_fdc765_core_previous. Reference for the cycle equivalence tests only; do not edit.
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// Western Digital WD37C65B floppy disk subsystem controller, working on sector
// images: the uPD765A command set of palim_fdc765_core_previous plus what the WD37C65B
// adds around it. Written from the WD37C65/A/B data sheet; see docs/wd37c65.md.
// Operations register (LDOR), control register (LDCR, data rate), the disk
// change bit read through LDCR, Base/Special/PC AT modes, two drives (DS1/DS2).
// No READY input: drives are always ready. No flux or data separator model.
module palim_wd37c65_previous #(parameter integer MEDIA_TIMEOUT_CLOCKS=262144,
 // How long a read finds no address mark before it fails: two index holes
 // at 300 rpm, at 48 MHz.
 parameter integer MISSING_MARK_CLOCKS=19200000)(
 // cold_reset: power-on. reset: the RST pin.
 input wire clk,cold_reset,reset,
 // io_address is the low three bits of the port: 2 is the operations
 // register (LDOR, write only), 4 and 5 the 765 status and data (CS with A0),
 // 7 the control register (LDCR): write sets the rate, read gives disk change.
 input wire io_valid,output wire io_ready,input wire io_write,input wire [2:0] io_address,input wire [7:0] io_wdata,
 output wire io_rsp_valid,input wire io_rsp_ready,output wire [7:0] io_rdata,output wire io_error,
 // Data bus bits this chip drives on a read. A read at 7 drives bit 7 only,
 // and only with dchg_enable; the board supplies the other bits.
 output wire [7:0] io_rdata_driven,
 // Board straps: DRV pin low (two-speed spindle drives), DCHGEN pin low.
 input wire two_speed_spindle,dchg_enable,
 // Drives: index 0 is DS1 (drive A), 1 is DS2 (drive B). drive_type and
 // media_type are packed, A in the low bits. Drive types: 0 360K, 1 1.2M,
 // 2 720K, 3 1.44M. Media: 0 160K, 1 180K, 2 320K, 3 360K, 4 720K, 5 1.2M,
 // 6 1.44M, 7 unformatted. disk_changed is the drive's DSKCHG line.
 input wire [1:0] drive_installed,input wire [3:0] drive_type,input wire [5:0] media_type,
 input wire [1:0] media_present,write_protected,disk_changed,
 output wire irq,drq,irq_enable,drq_enable,
 input wire tc,dma_complete,
 input wire dma_valid,output wire dma_ready,input wire dma_write,input wire [7:0] dma_wdata,
 output wire dma_rsp_valid,input wire dma_rsp_ready,output wire [7:0] dma_rdata,output wire dma_error,
 output wire media_valid,input wire media_ready,output wire media_write,
 output wire [1:0] media_unit,output wire [11:0] media_lba,output wire [8:0] media_offset,output wire [7:0] media_wdata,output wire media_mark_deleted,
 input wire media_rsp_valid,output wire media_rsp_ready,input wire [7:0] media_rdata,input wire [2:0] media_error,input wire media_deleted,
 // Drive interface, active high: DS1-DS4, MO1/MO2 (PC AT mode), RPM (PC AT
 // mode, CR0), one clock per SEEK/RECALIBRATE that steps a drive.
 output wire [3:0] drive_select,output wire [1:0] motor_on,output wire rpm,output wire [1:0] step_pulse,
 output wire [1:0] mode,output wire [1:0] control,output wire [7:0] operations,
 output wire [7:0] msr,output wire [3:0] state_probe,
 // Drive motion for a drive sound model. The tick is the controller's
 // timebase: one microsecond at 250 and 125 kbit/s, shorter at 300 and 500.
 output wire motion_us_tick,output wire [1:0] motion_active,output wire [3:0] motion_srt,output wire [1:0] motion_started
);
 localparam [1:0] HELD=0,BASE=1,SPECIAL=2,AT=3;
 localparam [1:0] R250=0,R300=1,R500=2,RNONE=3;
 reg [1:0] mode_r,cr;reg [7:0] oper;
 reg own_rsp_valid,own_error,dor_load;reg [7:0] own_rdata,own_driven;reg [5:0] dor_value;
 assign mode=mode_r;assign control=cr;assign operations=oper;
 wire host_reset=cold_reset || reset;
 wire dmaen=oper[3];
 wire command_select=mode_r==BASE || mode_r==SPECIAL;
 // Value of the core's DOR for each mode. Base mode has no operations
 // register: always out of reset, interrupt and DMA driven.
 function automatic [5:0] core_dor(input [1:0] m,input [5:0] v);
  case(m)
   BASE:core_dor=6'b111100;
   SPECIAL:core_dor={2'b11,v[3],v[2],2'b00};
   AT:core_dor=v[5:0];
   default:core_dor=6'd0;
  endcase
 endfunction
 // Control register (data sheet Table 1, 16 MHz clock). 01 is 300 kbit/s
 // from the 9.6 MHz clock, or 250 kbit/s with RPM for two-speed drives.
 wire [1:0] rate=cr==0 ? R500:cr==1 ? (two_speed_spindle ? R250:R300):cr==2 ? R250:RNONE;
 // MCLK is 8 times the MFM rate (16 times the FM rate): controller
 // microseconds at 48 MHz.
 wire [5:0] timebase=cr==0 ? 6'd23:cr==1 && !two_speed_spindle ? 6'd39:6'd47;
 wire spindle_slow=two_speed_spindle && mode_r==AT && cr[0];
 function automatic [1:0] medium_rate(input [1:0] dt,input [2:0] mt,input slow);
  case(dt)
   0:medium_rate=mt<=3 ? R250:RNONE;
   1:medium_rate=mt<=3 ? (slow ? R250:R300):mt==5 ? (slow ? RNONE:R500):RNONE;
   2:medium_rate=mt==4 ? R250:RNONE;
   default:medium_rate=mt==4 ? R250:mt==6 ? R500:RNONE;
  endcase
 endfunction
 function automatic [4:0] medium_spt(input [2:0] mt);
  case(mt)
   0,2:medium_spt=8;
   5:medium_spt=15;
   6:medium_spt=18;
   default:medium_spt=9;
  endcase
 endfunction
 wire [1:0] type_a=drive_type[1:0],type_b=drive_type[3:2];
 wire [2:0] medium_a=media_type[2:0],medium_b=media_type[5:3];
 wire [1:0] rate_a=medium_rate(type_a,medium_a,spindle_slow),rate_b=medium_rate(type_b,medium_b,spindle_slow);
 wire [1:0] no_marks={!drive_installed[1] || medium_b==7 || rate_b==RNONE || rate_b!=rate,
                      !drive_installed[0] || medium_a==7 || rate_a==RNONE || rate_a!=rate};
 wire [1:0] double_step={type_b==1 && medium_b<=3,type_a==1 && medium_a<=3};
 wire [1:0] single_sided={medium_b<=1,medium_a<=1};
 // Host interface. Status and data go to the 765 core, the rest is here.
 wire core_io_ready,core_rsp_valid,core_error;wire [7:0] core_rdata;
 wire to_core=io_address==4 || io_address==5;
 assign io_ready=core_io_ready && !own_rsp_valid;
 wire accept=io_valid && io_ready;
 assign io_rsp_valid=core_rsp_valid || own_rsp_valid;
 assign io_rdata=own_rsp_valid ? own_rdata:core_rdata;
 assign io_error=own_rsp_valid ? own_error:core_error;
 assign io_rdata_driven=own_rsp_valid ? own_driven:8'hff;
 // DMA and TC qualification. Base mode drives DMA and IRQ and qualifies TC
 // by DACK only in DMA transfers. Special and PC AT modes qualify DACK, DMA
 // and IRQ with DMAEN; PC AT mode also requires DACK for TC in non-DMA
 // transfers, so they always end without TC.
 wire core_dma_active,core_dma_ready;
 wire dma_gate=mode_r==BASE || ((mode_r==SPECIAL || mode_r==AT) && dmaen);
 wire tc_gate=mode_r==BASE || (mode_r==SPECIAL && (dmaen || !core_dma_active)) || (mode_r==AT && dmaen && core_dma_active);
 assign dma_ready=core_dma_ready && dma_gate;
 assign irq_enable=mode_r==BASE || (mode_r!=HELD && dmaen);
 assign drq_enable=irq_enable;
 // Drive select. PC AT mode: DSEL and MOEN from the operations register,
 // OR1 must be 0. Base and Special mode: the command's unit, decoded.
 assign drive_select=mode_r==AT ? {2'b0,!oper[1] && oper[0] && oper[5],!oper[1] && !oper[0] && oper[4]}:
                     command_select ? 4'b0001<<media_unit:4'b0;
 assign motor_on=mode_r==AT ? oper[5:4]:2'b0;
 assign rpm=mode_r==AT && cr[0];
 // DCHG is the selected drive's line, active low, with a pull-up; a 360K
 // drive has none. It goes to bit 7 as it is.
 wire dchg_low=(drive_select[0] && drive_installed[0] && type_a!=0 && disk_changed[0]) ||
               (drive_select[1] && drive_installed[1] && type_b!=0 && disk_changed[1]);
 always @(posedge clk)begin
  dor_load<=0;
  if(host_reset)begin
   // RST: Base mode pending, held in soft reset, 250 kbit/s.
   mode_r<=HELD;oper<=0;cr<=2'b10;own_rsp_valid<=0;own_error<=0;own_rdata<=0;own_driven<=0;dor_value<=0;
  end else begin
   if(own_rsp_valid && io_rsp_ready)own_rsp_valid<=0;
   if(accept)begin
    if(!to_core)begin own_rsp_valid<=1;own_rdata<=0;own_error<=0;own_driven<=0;end
    if(io_address==2 && io_write)begin
     // Writing the operations register after RST or in Base mode selects
     // PC AT mode.
     oper<=io_wdata;dor_load<=1;
     if(mode_r==HELD || mode_r==BASE)begin mode_r<=AT;dor_value<=core_dor(AT,io_wdata[5:0]);end
     else dor_value<=core_dor(mode_r,io_wdata[5:0]);
    end else if(io_address==7)begin
     if(io_write)cr<=io_wdata[1:0];
     else begin own_rdata<={!dchg_low && dchg_enable,7'b0};own_driven<={dchg_enable,7'b0};end
     if(mode_r==HELD)begin mode_r<=BASE;dor_load<=1;dor_value<=core_dor(BASE,oper[5:0]);end
     // A control register read during a soft reset with both motor enables
     // off switches between Special (MSEL 1) and PC AT (MSEL 0) mode.
     else if(!io_write && (mode_r==SPECIAL || mode_r==AT) && !oper[2] && !oper[4] && !oper[5])begin
      mode_r<=oper[7] ? SPECIAL:AT;dor_load<=1;dor_value<=core_dor(oper[7] ? SPECIAL:AT,oper[5:0]);
     end
    end else if(to_core)begin
     // The first access to the chip after RST enters Base mode.
     if(mode_r==HELD)begin mode_r<=BASE;dor_load<=1;dor_value<=core_dor(BASE,oper[5:0]);end
    end else own_error<=1;
   end
  end
 end
 /* verilator lint_off UNUSEDSIGNAL */ wire [5:0] core_dor_probe;wire [31:0] io_count,dma_count,media_count; /* verilator lint_on UNUSEDSIGNAL */
 palim_fdc765_core_previous #(.MEDIA_TIMEOUT_CLOCKS(MEDIA_TIMEOUT_CLOCKS),.ENABLE_B(1),.A_CYLINDERS(80),
  .RECAL_STEPS(77),.ST3_TS_IS_WP(1),.MISSING_MARK_CLOCKS(MISSING_MARK_CLOCKS)) fdc(
  .clk(clk),.cold_reset(cold_reset),.system_reset(reset),
  .io_valid(io_valid && to_core && !own_rsp_valid),.io_ready(core_io_ready),.io_write(io_write),.io_address(io_address),.io_wdata(io_wdata),
  .io_rsp_valid(core_rsp_valid),.io_rsp_ready(io_rsp_ready),.io_rdata(core_rdata),.io_error(core_error),
  // No READY input on the WD37C65: both drives are always ready.
  .drive_ready(1'b1),.media_present(media_present[0] && drive_installed[0]),.write_protected(write_protected[0] && drive_installed[0]),
  .drive_b_ready(1'b1),.media_b_present(media_present[1] && drive_installed[1]),.write_b_protected(write_protected[1] && drive_installed[1]),
  .a_8spt(1'b0),.a_10spt(1'b0),.a_single_sided(1'b0),
  .irq6(irq),.drq2(drq),.dma_active(core_dma_active),.tc(tc && tc_gate),.dma_complete(dma_complete),
  .dma_valid(dma_valid && dma_gate),.dma_ready(core_dma_ready),.dma_write(dma_write),.dma_wdata(dma_wdata),
  .dma_rsp_valid(dma_rsp_valid),.dma_rsp_ready(dma_rsp_ready),.dma_rdata(dma_rdata),.dma_error(dma_error),
  .media_valid(media_valid),.media_ready(media_ready),.media_write(media_write),
  .media_unit(media_unit),.media_lba(media_lba),.media_offset(media_offset),.media_wdata(media_wdata),.media_mark_deleted(media_mark_deleted),
  .media_rsp_valid(media_rsp_valid),.media_rsp_ready(media_rsp_ready),.media_rdata(media_rdata),.media_error(media_error),.media_deleted(media_deleted),
  .dor(core_dor_probe),.msr(msr),.io_operations(io_count),.dma_bytes(dma_count),.media_operations(media_count),.state_probe(state_probe),
  .motion_us_tick(motion_us_tick),.motion_active(motion_active),.motion_srt(motion_srt),.motion_started(motion_started),.motion_stepped(step_pulse),
  .timebase(timebase),.select_from_command(command_select),.ext_dor_load(dor_load),.ext_dor(dor_value),
  .ext_geometry(1'b1),.ext_last_cylinder_a(type_a==0 ? 8'd39:8'd79),.ext_last_cylinder_b(type_b==0 ? 8'd39:8'd79),
  .ext_spt_a(medium_spt(medium_a)),.ext_spt_b(medium_spt(medium_b)),
  .ext_single_sided(single_sided),.ext_double_step(double_step),.ext_no_marks(no_marks),.ext_no_track0(~drive_installed)
 );
endmodule
