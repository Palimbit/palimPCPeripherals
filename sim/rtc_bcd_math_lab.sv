// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
module rtc_bcd_math_lab(input wire [7:0] raw,input wire increment,output wire [7:0] result);
 palim_rtc146818 dut(.clk(1'b0),.bus_reset(1'b0),.system_reset(1'b0),.tick32768(1'b0),
  .power_good(1'b1),.seed_preserve_calendar(1'b0),.seed_valid(1'b0),.seed_address(6'd0),.seed_data(8'd0),
  .valid(1'b0),.write(1'b0),.address(1'b0),.wdata(8'd0),.rsp_ready(1'b0));
 assign result=dut.bcd_step(raw,increment);
endmodule
