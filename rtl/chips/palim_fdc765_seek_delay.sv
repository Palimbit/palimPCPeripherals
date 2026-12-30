// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// Seek time of the floppy controller in microseconds: steps x (16 - SRT) x
// 2 ms, the uPD765A step rate at 250 kbit/s. RECALIBRATE steps from the
// current cylinder to 0. Stateless. The DSP hints keep both products,
// including the constant *125, in multipliers.
module palim_fdc765_seek_delay(
 input wire [7:0] from_cylinder,to_cylinder,
 input wire [3:0] rate,input wire recalibrate,output wire [22:0] delay_us
);
 function automatic [22:0] seek_delay_us(input [7:0] from,target,input [3:0] step_rate,input recal);
  reg [7:0] distance;
  // Icarus Verilog does not parse attributes on function variables.
`ifndef __ICARUS__
  (* multstyle = "dsp" *)
`endif
  reg [11:0] steps;
`ifndef __ICARUS__
  (* multstyle = "dsp" *)
`endif
  reg [18:0] scaled;
  begin
   distance=recal ? from:target>from ? target-from:from-target;
   steps=12'(distance)*(12'd16-{8'b0,step_rate});
   // 2000 = 125 * 16. Keep the constant product in a combinational DSP;
   // 4080 * 125 fits in 19 bits and the low four output bits are zero.
   scaled=steps*7'd125;
   seek_delay_us={scaled,4'b0};
  end
 endfunction
 assign delay_us=seek_delay_us(from_cylinder,to_cylinder,rate,recalibrate);
endmodule
