// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
module cpu_rtc_lab(
 input wire clk,bus_reset,system_reset,tick32768,power_good,
 input wire seed_valid,output wire seed_ready,input wire [5:0] seed_address,input wire [7:0] seed_data,output wire [7:0] image_data,
 input wire valid,output wire ready,input wire write,address,input wire [7:0] wdata,
 output wire rsp_valid,input wire rsp_ready,output wire [7:0] rdata,output wire error,
 output wire irq,uip,sqw,output wire [31:0] operations,updates,
 output wire [5:0] index_probe,output wire [14:0] phase_probe,output wire clock_tick
);
 wire [15:0] nv_config_pair;
 wire [7:0] drive_config,config_checksum;
 wire seed_preserve_calendar=1'b0;
 palim_rtc146818 rtc(.*);
 palim_rtc_clock48 oscillator(.clk(clk),.tick32768(clock_tick));
endmodule
