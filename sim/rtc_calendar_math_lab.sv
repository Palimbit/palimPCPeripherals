// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
module rtc_calendar_math_lab(input wire clk,bus_reset,seed_valid,
 input wire [5:0] seed_address,input wire [7:0] seed_data,
 output wire seed_ready,equivalent);
 wire old_ready;
 palim_rtc146818 candidate(.clk(clk),.bus_reset(bus_reset),.system_reset(1'b0),.tick32768(1'b0),
  .power_good(1'b1),.seed_preserve_calendar(1'b0),.seed_valid(seed_valid),.seed_ready(seed_ready),
  .seed_address(seed_address),.seed_data(seed_data),.valid(1'b0),.write(1'b0),.address(1'b0),.wdata(8'd0),.rsp_ready(1'b0));
 previous_shared_rtc previous(.clk(clk),.bus_reset(bus_reset),.system_reset(1'b0),.tick32768(1'b0),
  .power_good(1'b1),.seed_preserve_calendar(1'b0),.seed_valid(seed_valid),.seed_ready(old_ready),
  .seed_address(seed_address),.seed_data(seed_data),.valid(1'b0),.write(1'b0),.address(1'b0),.wdata(8'd0),.rsp_ready(1'b0));
 wire [55:0] candidate_next={candidate.second_encoded,candidate.minute_encoded,candidate.hour_raw,
  candidate.weekday_encoded,candidate.day_encoded,candidate.month_encoded,candidate.year_encoded};
 wire [55:0] previous_next={previous.encoded(previous.sec,previous.reg_b[2]),previous.encoded(previous.minute,previous.reg_b[2]),previous.hour_raw,
  previous.encoded(previous.dow,previous.reg_b[2]),previous.encoded(previous.day,previous.reg_b[2]),
  previous.encoded(previous.month,previous.reg_b[2]),previous.encoded(previous.year,previous.reg_b[2])};
 assign equivalent=candidate_next==previous_next && candidate.fall_back==previous.fall_back &&
  candidate.alarm_match==previous.alarm_match && seed_ready==old_ready &&
  (!candidate.next_month_ten || candidate.next_day_small || candidate.hour>=2)==(previous.month!=10 || previous.day<25 || previous.hour>=2);
endmodule
