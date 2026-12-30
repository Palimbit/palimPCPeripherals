// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// Hitachi HD146818 real-time clock, modelled by function, for the fixed
// 32.768 kHz time base of the Amstrad PC1512. TIME_BASE_SELECT=1 gives
// register A the time-base bits of the MC146818A data sheet (ADI1026R3, p.13
// tables 4 and 5), with the same crystal.
// Battery state is initialized at FPGA configuration, not by system reset.
module palim_rtc146818 #(
 // 0: a write of register A that selects another time base is refused with
 // error and leaves the register alone. 1: it is stored, as in the chip.
 parameter TIME_BASE_SELECT=0)(
 input wire clk,bus_reset,system_reset,tick32768,power_good,
 // Host loader policy, not a guest RTC register or historical jumper.
 input wire seed_preserve_calendar,
 output wire [7:0] drive_config,config_checksum,
 input wire seed_valid,output wire seed_ready,input wire [5:0] seed_address,input wire [7:0] seed_data,output reg [7:0] image_data,
 input wire valid,output wire ready,input wire write,address,input wire [7:0] wdata,
 output reg rsp_valid,input wire rsp_ready,output wire [7:0] rdata,output reg error,
 output wire [15:0] nv_config_pair,
 output wire irq,uip,sqw,output reg [31:0] operations,updates,
 output wire [5:0] index_probe,output wire [14:0] phase_probe
);
 reg [7:0] ram[0:63];reg [6:0] reg_a;reg [7:0] reg_b;
 // Guest NVR reads are synchronous, just like the registered bus response.
 // Keep the asynchronous host snapshot shadow in ram: it is pruned when the
 // enclosing core does not consume image_data, without changing this interface.
 (* ramstyle = "M9K, no_rw_check" *) reg [7:0] nvram[0:63];
 reg [7:0] nv_q,control_rdata;reg nv_response;
 reg [2:0] flags;reg vrt;reg [14:0] phase;reg autumn_done;
 reg [5:0] index;
 integer i;
 initial begin
  reg_a=7'h26;reg_b=8'h02;flags=0;vrt=1;phase=0;autumn_done=0;
  for(i=0;i<64;i=i+1)begin ram[i]=0;nvram[i]=0;end
  ram[6]=1;ram[7]=1;ram[8]=1;
 end
 // The divider has 22 stages; DV2-0 = 000, for 4.194304 MHz, uses them all,
 // 001, for 1.048576 MHz, bypasses the first two and 010 the first seven
 // (table 4). On a 32.768 kHz crystal the first two choices therefore run the
 // clock 128 and 32 times slow. 011, 100 and 101 are test patterns whose
 // effect the sheet does not give: the divider stops.
 wire first_stages=TIME_BASE_SELECT!=0 && reg_a[6:5]==0;
 wire divider_run=reg_a[6:4]==2 || first_stages;
 reg [6:0] stages;initial stages=0;
 wire stages_full=&stages[4:0] && (reg_a[4] || &stages[6:5]);
 wire chain_tick=tick32768 && divider_run && (!first_stages || stages_full);
 wire divider_reset=reg_a[6:5]==3;
 assign uip=divider_run && !reg_b[7] && phase>=15'd32695;
 assign irq=|(flags & reg_b[6:4]);
 assign ready=!rsp_valid && !seed_valid && !bus_reset && !system_reset;
 assign seed_ready=!rsp_valid && !valid && !bus_reset;
 wire accept=valid && ready;
 assign rdata=nv_response ? nv_q:control_rdata;
 assign nv_config_pair={ram[35],ram[20]};
 assign drive_config=ram[35];assign config_checksum=ram[63];
 always @(posedge clk)begin
  if(accept && write && address && index>=14)nvram[index]<=wdata;
  else if(seed_valid && seed_ready && seed_address>=14)nvram[seed_address]<=seed_data;
  if(accept && !write && address && index>=14)nv_q<=nvram[index];
 end
 // Static calendar selection prevents the guest port from retaining the NVR
 // snapshot shadow when the asynchronous snapshot output is unused.
 reg [7:0] calendar_read;
 always @* case(index)
  0:calendar_read=ram[0];1:calendar_read=ram[1];2:calendar_read=ram[2];
  3:calendar_read=ram[3];4:calendar_read=ram[4];5:calendar_read=ram[5];
  6:calendar_read=ram[6];7:calendar_read=ram[7];8:calendar_read=ram[8];9:calendar_read=ram[9];
  default:calendar_read=0;
 endcase
 assign index_probe=index;assign phase_probe=phase;
 // Non-destructive host snapshot, no guest C/D read side effects.
 always @* case(seed_address)
  10:image_data={1'b0,reg_a};11:image_data=reg_b;12:image_data=0;13:image_data={vrt && power_good,7'b0};
  default:image_data=ram[seed_address];
 endcase
 wire [3:0] rate=reg_a[3:0];
 wire [3:0] tap=rate==1 ? 4'd6:rate==2 ? 4'd7:rate-4'd2;
 // Select the next counter bit directly; avoid a variable mask/reduction.
 wire [14:0] phase_next=phase+15'd1;
 // Table 5: with the first stages in use, rates 1 and 2 are the next two taps
 // up, 32.768 and 16.384 kHz of a 4.194304 MHz crystal.
 wire periodic=first_stages && rate==1 ? 1'b1:first_stages && rate==2 ? phase[0]:rate!=0 && phase[tap] && !phase_next[tap];
 wire level=first_stages && rate==1 ? (reg_a[4] ? stages[4]:stages[6]):first_stages && rate==2 ? phase[0]:rate!=0 && phase[tap];
 assign sqw=divider_run && reg_b[3] && level;
 wire cancel_update=accept && write && address && index==11 && wdata[7];
 wire update_event=chain_tick && phase==15'h7fff && !reg_b[7] && !cancel_update;
 wire periodic_event=chain_tick && periodic;
 function automatic [7:0] number(input [7:0] v,input binary_mode);
  number=binary_mode ? v:8'(v[7:4]*8'd10+{4'b0,v[3:0]});
 endfunction
 function automatic [7:0] encoded(input [7:0] v,input binary_mode);
  reg [3:0] tens,units;
  begin
   // Select the decimal decade once and share the units subtractor.
   // Values >=90 keep decade nine.
   if(v>=80)tens=v>=90 ? 4'd9:4'd8;
   else if(v>=40)begin
    if(v>=60)tens=v>=70 ? 4'd7:4'd6;
    else tens=v>=50 ? 4'd5:4'd4;
   end else if(v>=20)tens=v>=30 ? 4'd3:4'd2;
   else tens=v>=10 ? 4'd1:4'd0;
   units=v[3:0]-4'(tens*4'd10);
   encoded=binary_mode ? v:{tens,units};
  end
 endfunction
 // Equivalent to encoded(number(raw,0)+increment,0) for every raw byte.
 // Decimal values >=90 deliberately keep decade nine, including invalid
 // BCD nibbles. No clocked state, early update or extra bus wait is added.
 function automatic [7:0] bcd_step(input [7:0] raw,input increment);
  reg [4:0] sum;
  reg decimal_carry;
  reg [3:0] high,units,weighted;
  begin
   decimal_carry=0;weighted=0;
   sum={1'b0,raw[3:0]}+{4'b0,increment};
   if(raw[7:4]>=4'd9)begin
    high=4'd9;weighted=4'(raw[7:4]*4'd10);
    units=sum[3:0]+weighted-4'd10;
   end else begin
    decimal_carry=sum>=5'd10;
    high=raw[7:4]+{3'b0,decimal_carry};
    units=sum[3:0]-(decimal_carry ? 4'd10:4'd0);
   end
   bcd_step={high,units};
  end
 endfunction
 // Raw equality aliases accept the invalid BCD values that number() decodes
 // to the same decimal value (e.g. 0x0c and 0x12 both decode as twelve).
 wire binary_mode=reg_b[2];
 wire second_carry=ram[0]==(binary_mode ? 8'd59:8'h59);
 wire minute_carry=second_carry && ram[2]==(binary_mode ? 8'd59:8'h59);
 wire month_two=ram[8]==2;
 wire month_four=ram[8]==4;
 wire month_ten=ram[8]==(binary_mode ? 8'd10:8'h10) || (!binary_mode && ram[8]==8'h0a);
 wire month_eleven=ram[8]==(binary_mode ? 8'd11:8'h11) || (!binary_mode && ram[8]==8'h0b);
 wire month_twelve=ram[8]==(binary_mode ? 8'd12:8'h12) || (!binary_mode && ram[8]==8'h0c);
 wire short_month=month_four || ram[8]==6 || ram[8]==9 || month_eleven;
 wire leap_year=!ram[9][0] && ram[9][1]==(binary_mode ? 1'b0:ram[9][4]);
 wire day28=ram[7]==(binary_mode ? 8'd28:8'h28);
 wire day29=ram[7]==(binary_mode ? 8'd29:8'h29);
 wire day30=ram[7]==(binary_mode ? 8'd30:8'h30) || (!binary_mode && ram[7]==8'h2a);
 wire day31=ram[7]==(binary_mode ? 8'd31:8'h31) || (!binary_mode && ram[7]==8'h2b);
 wire last_day=month_two ? (leap_year ? day29:day28):short_month ? day30:day31;
 wire day24_or_later=binary_mode ? ram[7]>=24:
  ram[7]>=8'h30 || (ram[7][7:4]==2 && ram[7][3:0]>=4) || (ram[7][7:4]==1 && ram[7][3:0]>=14);
 wire day25_or_later=binary_mode ? ram[7]>=25:
  ram[7]>=8'h30 || (ram[7][7:4]==2 && ram[7][3:0]>=5) || (ram[7][7:4]==1 && ram[7][3:0]>=15);
 reg [7:0] hour,hour_before,hour_raw,hour_value;
 reg fall_back;
 always @* begin
  hour=number({1'b0,ram[4][6:0]},binary_mode);
  if(!reg_b[1])begin if(hour==12)hour=0;if(ram[4][7])hour=hour+12;end
  hour_before=hour;fall_back=0;
  if(minute_carry)begin
   if(reg_b[0] && ram[6]==1 && day24_or_later && hour==1 && month_four)hour=3;
   else if(reg_b[0] && ram[6]==1 && day25_or_later && hour==1 && month_ten && !autumn_done)begin hour=1;fall_back=1;end
   else if(hour==23)hour=0;
   else hour=hour+1'b1;
  end
  hour_value=hour;
  if(!reg_b[1])hour_value=hour==0 || hour==12 ? 8'd12:hour>12 ? hour-8'd12:hour;
  hour_raw=encoded(hour_value,binary_mode);
  if(!reg_b[1])hour_raw[7]=hour>=12;
 end
 wire day_carry=minute_carry && hour_before==23;
 wire month_carry=day_carry && last_day;
 wire year_carry=month_carry && month_twelve;
 wire year_wrap=year_carry && ram[9]==(binary_mode ? 8'd99:8'h99);
 function automatic [7:0] byte_step(input [7:0] raw,input increment,input binary);
  byte_step=binary ? raw+{7'b0,increment}:bcd_step(raw,increment);
 endfunction
 wire [7:0] second_encoded=second_carry ? 8'd0:byte_step(ram[0],1'b1,binary_mode);
 wire [7:0] minute_encoded=minute_carry ? 8'd0:byte_step(ram[2],second_carry,binary_mode);
 wire [7:0] weekday_encoded=day_carry && ram[6]==7 ? 8'd1:byte_step(ram[6],day_carry,binary_mode);
 wire [7:0] day_encoded=month_carry ? 8'd1:byte_step(ram[7],day_carry,binary_mode);
 wire [7:0] month_encoded=year_carry ? 8'd1:byte_step(ram[8],month_carry,binary_mode);
 wire [7:0] year_encoded=year_wrap ? 8'd0:byte_step(ram[9],year_carry,binary_mode);
 // Canonicalized bytes preserve these comparisons even for raw values >=90:
 // all such values retain decade nine, above both comparison thresholds.
 wire next_month_ten=month_encoded==(binary_mode ? 8'd10:8'h10);
 wire next_day_small=day_encoded<(binary_mode ? 8'd25:8'h25);
 wire alarm_match=(ram[1][7:6]==3 || ram[1]==second_encoded) &&
  (ram[3][7:6]==3 || ram[3]==minute_encoded) && (ram[5][7:6]==3 || ram[5]==hour_raw);
 // Clear only the flags sampled by an accepted C read; coincident new events
 // remain pending behind that response, even when the response is stalled.
 wire clear_flags=accept && !write && address && index==12;
 wire [2:0] events={periodic_event,(update_event && alarm_match),update_event};
 always @(posedge clk)begin
  if(tick32768)begin
   if(chain_tick)phase<=phase_next;
   else if(divider_reset)phase<=15'h4000;
   stages<=first_stages && !stages_full ? stages+7'd1:7'd0;
  end
  flags<=(clear_flags ? 3'b0:flags)|events;
  if(!power_good)vrt<=0;
  if(update_event)begin
   ram[0]<=second_encoded;ram[2]<=minute_encoded;ram[4]<=hour_raw;
   ram[6]<=weekday_encoded;ram[7]<=day_encoded;ram[8]<=month_encoded;ram[9]<=year_encoded;
   if(fall_back)autumn_done<=1;else if(!next_month_ten || next_day_small || hour>=2)autumn_done<=0;
  end
  if(system_reset || bus_reset)begin reg_b<=reg_b & 8'h87;flags<=0;end
  if(bus_reset)begin index<=0;rsp_valid<=0;control_rdata<=0;nv_response<=0;error<=0;operations<=0;updates<=0;end
  else begin
   if(update_event)updates<=updates+1'b1;
   if(rsp_valid && rsp_ready)rsp_valid<=0;
   if(accept)begin
    operations<=operations+1'b1;rsp_valid<=1;control_rdata<=0;nv_response<=!write && address && index>=14;error<=0;
    if(!address)begin if(write)index<=wdata[5:0];else begin control_rdata<=8'hff;error<=1;end end
    else if(write)case(index)
     10:begin
      if(TIME_BASE_SELECT!=0 || wdata[6:4]==2 || wdata[6:5]==3)begin reg_a<=wdata[6:0];if(wdata[6:5]==3)phase<=15'h4000;end
      else error<=1; // Other time bases and test selectors do not match the 32.768 kHz crystal.
     end
     11:reg_b<=wdata[7] ? (wdata & 8'hef):wdata;
     12,13:begin end
     default:begin ram[index]<=index==0 ? {1'b0,wdata[6:0]}:wdata;if(index>=6 && index<=9)autumn_done<=0;end
    endcase
    else case(index)
     10:control_rdata<={uip,reg_a};
     11:control_rdata<=reg_b;
     12:control_rdata<={irq,flags,4'b0};
     13:begin control_rdata<={vrt && power_good,7'b0};if(power_good)vrt<=1;end
     default:control_rdata<=calendar_read;
    endcase
   end
   // Explicit host snapshot input. The core gates it off while CPU is running.
   if(seed_valid && seed_ready)case(seed_address)
    10:begin reg_a<=seed_data[6:0];phase<=0;end
    11:reg_b<=seed_data[7] ? (seed_data & 8'hef):seed_data;
    12:flags<=0;
    13:vrt<=seed_data[7] && power_good;
    default:begin ram[seed_address]<=seed_address==0 ? {1'b0,seed_data[6:0]}:seed_data;if(!seed_preserve_calendar)autumn_done<=0;end
   endcase
  end
 end
endmodule
