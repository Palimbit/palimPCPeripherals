// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// Two palim_pic8259_core with CASCADE=1 wired as on the IBM PC AT: master with
// SP=1, slave with SP=0, slave INT on master IR2, master CAS0-2 to the slave.
// irq[7:0] are the master inputs (irq[2] is not used: IR2 is the slave),
// irq[15:8] the slave inputs. Each chip has its own bus port; the test is the
// board: it sends every INTA pulse to both and takes the vector from the chip
// whose response has rsp_drive set.
module pic_pair_lab(
 input wire clk,bus_reset,system_reset,input wire [15:0] irq,input wire inta_end,
 input wire m_valid,output wire m_ready,input wire m_write,m_address,m_inta,input wire [7:0] m_wdata,
 output wire m_rsp_valid,input wire m_rsp_ready,output wire [7:0] m_rdata,output wire m_error,m_rsp_inta,m_rsp_drive,
 output wire [7:0] m_irr,m_isr,m_imr,output wire m_initialized,output wire [1:0] m_ack_phase,
 input wire s_valid,output wire s_ready,input wire s_write,s_address,s_inta,input wire [7:0] s_wdata,
 output wire s_rsp_valid,input wire s_rsp_ready,output wire [7:0] s_rdata,output wire s_error,s_rsp_inta,s_rsp_drive,
 output wire [7:0] s_irr,s_isr,s_imr,output wire s_initialized,output wire [1:0] s_ack_phase,
 output wire cpu_int,s_int,output wire [2:0] cas,output wire cas_drive
);
 /* verilator lint_off UNUSEDSIGNAL */
 wire [31:0] m_operations,m_acknowledges,s_operations,s_acknowledges;wire [2:0] s_cas_out;wire s_cas_drive;
 /* verilator lint_on UNUSEDSIGNAL */
 palim_pic8259_core #(.CASCADE(1)) master_pic(.clk(clk),.bus_reset(bus_reset),.system_reset(system_reset),
  .irq({irq[7:3],s_int,irq[1:0]}),.valid(m_valid),.ready(m_ready),.write(m_write),.address(m_address),
  .inta(m_inta),.wdata(m_wdata),.rsp_valid(m_rsp_valid),.rsp_ready(m_rsp_ready),.rdata(m_rdata),
  .error(m_error),.rsp_inta(m_rsp_inta),.inta_end(inta_end),.interrupt_request(cpu_int),.irr(m_irr),
  .isr(m_isr),.imr(m_imr),.initialized(m_initialized),.ack_phase(m_ack_phase),.operations(m_operations),
  .acknowledges(m_acknowledges),.sp(1'b1),.cas_in(3'd0),.cas_out(cas),.cas_drive(cas_drive),
  .rsp_drive(m_rsp_drive));
 palim_pic8259_core #(.CASCADE(1)) slave_pic(.clk(clk),.bus_reset(bus_reset),.system_reset(system_reset),
  .irq(irq[15:8]),.valid(s_valid),.ready(s_ready),.write(s_write),.address(s_address),
  .inta(s_inta),.wdata(s_wdata),.rsp_valid(s_rsp_valid),.rsp_ready(s_rsp_ready),.rdata(s_rdata),
  .error(s_error),.rsp_inta(s_rsp_inta),.inta_end(inta_end),.interrupt_request(s_int),.irr(s_irr),
  .isr(s_isr),.imr(s_imr),.initialized(s_initialized),.ack_phase(s_ack_phase),.operations(s_operations),
  .acknowledges(s_acknowledges),.sp(1'b0),.cas_in(cas),.cas_out(s_cas_out),.cas_drive(s_cas_drive),
  .rsp_drive(s_rsp_drive));
endmodule
