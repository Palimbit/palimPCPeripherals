// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// Comparison of documented project snapshots, not an independent silicon oracle.
module rtc_profiles_lab #(parameter PROFILE1512=0)(
 input wire clk,bus_reset,system_reset,tick32768,power_good,
 input wire seed_preserve_calendar,
 input wire seed_valid,output wire seed_ready,input wire [5:0] seed_address,input wire [7:0] seed_data,output wire [7:0] image_data,
 input wire valid,output wire ready,input wire write,address,input wire [7:0] wdata,
 output wire rsp_valid,input wire rsp_ready,output wire [7:0] rdata,output wire error,
 output wire irq,uip,sqw,output wire [31:0] operations,updates,
 output wire [5:0] index_probe,output wire [14:0] phase_probe,output wire clock_tick,
 output wire [7:0] drive_config,config_checksum,output wire [15:0] nv_config_pair,
 output wire equivalent,profile1512
);
 wire effective_seed_policy=PROFILE1512 && seed_preserve_calendar;
 palim_rtc146818 candidate(.seed_preserve_calendar(effective_seed_policy),.*);
 palim_rtc_clock48 oscillator(.clk(clk),.tick32768(clock_tick));
 assign profile1512=PROFILE1512!=0;
 wire ref_seed_ready,ref_ready,ref_rsp_valid,ref_error,ref_irq,ref_uip,ref_sqw;
 wire [7:0] ref_image_data,ref_rdata,ref_drive_config,ref_config_checksum;
 wire [15:0] ref_nv_config_pair;
 wire [31:0] ref_operations,ref_updates;
 wire [5:0] ref_index_probe;wire [14:0] ref_phase_probe;
 wire [63:0] shadow_match;wire policy_match;
 generate if(PROFILE1512)begin: pc1512
  reference_pc1512_rtc146818 reference_rtc(
   .clk(clk),.bus_reset(bus_reset),.system_reset(system_reset),.tick32768(tick32768),.power_good(power_good),
   .seed_preserve_calendar(seed_preserve_calendar),.drive_config(ref_drive_config),.config_checksum(ref_config_checksum),
   .seed_valid(seed_valid),.seed_ready(ref_seed_ready),.seed_address(seed_address),.seed_data(seed_data),.image_data(ref_image_data),
   .valid(valid),.ready(ref_ready),.write(write),.address(address),.wdata(wdata),
   .rsp_valid(ref_rsp_valid),.rsp_ready(rsp_ready),.rdata(ref_rdata),.error(ref_error),
   .irq(ref_irq),.uip(ref_uip),.sqw(ref_sqw),.operations(ref_operations),.updates(ref_updates),
   .index_probe(ref_index_probe),.phase_probe(ref_phase_probe));
  assign ref_nv_config_pair={reference_rtc.ram[35],reference_rtc.ram[20]};
  assign policy_match=candidate.autumn_done==reference_rtc.autumn_done;
  for(genvar n=0;n<64;n=n+1)begin: bytes_match
   assign shadow_match[n]=candidate.ram[n]==reference_rtc.ram[n] && candidate.nvram[n]==reference_rtc.nvram[n];
  end
 end else begin: pc1640
  reference_pc1640_rtc146818 reference_rtc(
   .clk(clk),.bus_reset(bus_reset),.system_reset(system_reset),.tick32768(tick32768),.power_good(power_good),
   .nv_config_pair(ref_nv_config_pair),
   .seed_valid(seed_valid),.seed_ready(ref_seed_ready),.seed_address(seed_address),.seed_data(seed_data),.image_data(ref_image_data),
   .valid(valid),.ready(ref_ready),.write(write),.address(address),.wdata(wdata),
   .rsp_valid(ref_rsp_valid),.rsp_ready(rsp_ready),.rdata(ref_rdata),.error(ref_error),
   .irq(ref_irq),.uip(ref_uip),.sqw(ref_sqw),.operations(ref_operations),.updates(ref_updates),
   .index_probe(ref_index_probe),.phase_probe(ref_phase_probe));
  assign ref_drive_config=reference_rtc.ram[35];assign ref_config_checksum=reference_rtc.ram[63];
  assign policy_match=candidate.autumn_done==reference_rtc.autumn_done;
  for(genvar n=0;n<64;n=n+1)begin: bytes_match
   assign shadow_match[n]=candidate.ram[n]==reference_rtc.ram[n] && candidate.nvram[n]==reference_rtc.nvram[n];
  end
 end endgenerate
 assign equivalent=(&shadow_match) && policy_match &&
  {seed_ready,ready,rsp_valid,error,irq,uip,sqw,image_data,rdata,operations,updates,index_probe,phase_probe,drive_config,config_checksum,nv_config_pair}==
  {ref_seed_ready,ref_ready,ref_rsp_valid,ref_error,ref_irq,ref_uip,ref_sqw,ref_image_data,ref_rdata,ref_operations,ref_updates,ref_index_probe,ref_phase_probe,ref_drive_config,ref_config_checksum,ref_nv_config_pair};
endmodule
