// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
module cpu_keyboard_lab #(parameter integer REPEAT_DELAY_MS=1000)(
 output wire [31:0] repeat_delay_ms,
 input wire clk,cold_reset,system_reset,attached,
 input wire valid,output wire ready,input wire write,input wire [9:0] address,input wire [7:0] wdata,
 output wire rsp_valid,input wire rsp_ready,output wire [7:0] rdata,output wire error,
 input wire event_valid,output wire event_ready,input wire [6:0] event_code,input wire event_pressed,
 input wire [5:0] joystick,input wire [1:0] mouse_buttons,input wire external_clock,external_data,
 output wire clock_pin,data_pin,tx_clock_probe,tx_data_probe,irq1,ack,qualified_reset,
 output wire [31:0] transmitted,received,output wire [3:0] queued,output wire input_error
);
 assign repeat_delay_ms=REPEAT_DELAY_MS;
 wire key_valid,key_ready,clock_enable,txclk,txdata;wire [7:0] key_data,port_b;
 assign tx_clock_probe=txclk;assign tx_data_probe=txdata;
 assign clock_pin=clock_enable && txclk && external_clock;
 assign data_pin=!ack && txdata && external_data;
 palim_amstrad_xt_keyboard #(.REPEAT_DELAY_MS(REPEAT_DELAY_MS)) keyboard(.clk(clk),.cold_reset(cold_reset),.attached(attached),.clock_enable(clock_enable),.data_enable(!port_b[7]),.ack(ack),
  .event_valid(event_valid),.event_ready(event_ready),.event_code(event_code),.event_pressed(event_pressed),.joystick(joystick),.mouse_buttons(mouse_buttons),
  .clock_release(txclk),.data_release(txdata),.qualified_reset(qualified_reset),.transmitted(transmitted),.queued(queued),.input_error(input_error));
 palim_amstrad_xt_keyboard_rx rx(.clk(clk),.reset(cold_reset || system_reset || qualified_reset),.enabled(clock_enable && !port_b[7]),.clock_pin(clock_pin),.data_pin(data_pin),.valid(key_valid),.ready(key_ready),.data(key_data),.received(received));
 pc1512_system_control control_ports(.clk(clk),.cold_reset(cold_reset),.system_reset(system_reset),.valid(valid),.ready(ready),.write(write),.address(address),.wdata(wdata),
  .rsp_valid(rsp_valid),.rsp_ready(rsp_ready),.rdata(rdata),.error(error),.pit_out2(1'b0),.parity_error(1'b0),.io_check(1'b0),.ndp_irq(1'b0),
  .keyboard_reset(qualified_reset),.keyboard_valid(key_valid),.keyboard_data(key_data),.keyboard_ready(key_ready),.keyboard_clock(clock_enable),.keyboard_ack(ack),.irq1(irq1),
  .nmi(),.speaker(),.gate2(),.reset_request(),.port_b(port_b),.operations());
endmodule
