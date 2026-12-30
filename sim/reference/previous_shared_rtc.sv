// SPDX-License-Identifier: GPL-3.0-or-later
// Original functional HD146818 for the PC1512's fixed 32768Hz input.
// Battery state is initialized at FPGA configuration, not by system reset.
module previous_shared_rtc(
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
 wire divider_run=reg_a[6:4]==2;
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
 wire periodic=rate!=0 && phase[tap] && !phase_next[tap];
 assign sqw=divider_run && reg_b[3] && rate!=0 && phase[tap];
 wire cancel_update=accept && write && address && index==11 && wdata[7];
 wire update_event=tick32768 && divider_run && phase==15'h7fff && !reg_b[7] && !cancel_update;
 wire periodic_event=tick32768 && divider_run && periodic;
 function automatic [7:0] number(input [7:0] v,input binary_mode);
  number=binary_mode ? v:8'(v[7:4]*8'd10+{4'b0,v[3:0]});
 endfunction
 function automatic [7:0] encoded(input [7:0] v,input binary_mode);
  reg [3:0] tens,units;
  begin
   // Select the decimal decade once and share the units subtractor. Preserve
   // the original raw-byte behavior too: values >=90 retain decade nine.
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
 reg [7:0] sec,minute,hour,dow,day,month,year,days,hour_raw,hour_value;
 reg fall_back;
 always @* begin
  sec=number(ram[0],reg_b[2]);minute=number(ram[2],reg_b[2]);hour=number({1'b0,ram[4][6:0]},reg_b[2]);
  if(!reg_b[1])begin if(hour==12)hour=0;if(ram[4][7])hour=hour+12;end
  dow=number(ram[6],reg_b[2]);day=number(ram[7],reg_b[2]);month=number(ram[8],reg_b[2]);year=number(ram[9],reg_b[2]);
  case(month)
   4,6,9,11:days=30;
   2:days=year[1:0]==0 ? 8'd29:8'd28;
   default:days=31;
  endcase
  fall_back=0;
  if(sec==59)begin sec=0;
   if(minute==59)begin minute=0;
    if(reg_b[0] && dow==1 && day>=24 && hour==1 && month==4)hour=3;
    else if(reg_b[0] && dow==1 && day>=25 && hour==1 && month==10 && !autumn_done)begin hour=1;fall_back=1;end
    else if(hour==23)begin hour=0;dow=dow==7 ? 8'd1:dow+1'b1;
     if(day==days)begin day=1;if(month==12)begin month=1;year=year==99 ? 8'd0:year+1'b1;end else month=month+1'b1;end
     else day=day+1'b1;
    end else hour=hour+1'b1;
   end else minute=minute+1'b1;
  end else sec=sec+1'b1;
  hour_value=hour;
  if(!reg_b[1])hour_value=hour==0 || hour==12 ? 8'd12:hour>12 ? hour-8'd12:hour;
  hour_raw=encoded(hour_value,reg_b[2]);
  if(!reg_b[1])begin
   hour_raw[7]=hour>=12;
  end
 end
 wire alarm_match=(ram[1][7:6]==3 || ram[1]==encoded(sec,reg_b[2])) &&
  (ram[3][7:6]==3 || ram[3]==encoded(minute,reg_b[2])) && (ram[5][7:6]==3 || ram[5]==hour_raw);
 // Clear only the flags sampled by an accepted C read; coincident new events
 // remain pending behind that response, even when the response is stalled.
 wire clear_flags=accept && !write && address && index==12;
 wire [2:0] events={periodic_event,(update_event && alarm_match),update_event};
 always @(posedge clk)begin
  if(tick32768)begin
   if(divider_run)phase<=phase_next;
   else if(divider_reset)phase<=15'h4000;
  end
  flags<=(clear_flags ? 3'b0:flags)|events;
  if(!power_good)vrt<=0;
  if(update_event)begin
   ram[0]<=encoded(sec,reg_b[2]);ram[2]<=encoded(minute,reg_b[2]);ram[4]<=hour_raw;
   ram[6]<=encoded(dow,reg_b[2]);ram[7]<=encoded(day,reg_b[2]);ram[8]<=encoded(month,reg_b[2]);ram[9]<=encoded(year,reg_b[2]);
   if(fall_back)autumn_done<=1;else if(month!=10 || day<25 || hour>=2)autumn_done<=0;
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
      if(wdata[6:4]==2 || wdata[6:5]==3)begin reg_a<=wdata[6:0];if(wdata[6:5]==3)phase<=15'h4000;end
      else error<=1; // Other time bases/test selectors do not match this crystal contract.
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
