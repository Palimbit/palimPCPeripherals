// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// Fixed PC1512 system ports; this is not a programmable generic 8255.
module pc1512_system_control(
    input wire clk,cold_reset,system_reset,
    input wire valid,output wire ready,input wire write,input wire [9:0] address,input wire [7:0] wdata,
    output reg rsp_valid,input wire rsp_ready,output reg [7:0] rdata,output reg error,
    input wire pit_out2,parity_error,io_check,ndp_irq,
    input wire keyboard_reset,keyboard_valid,input wire [7:0] keyboard_data,output wire keyboard_ready,
    output wire keyboard_clock,keyboard_ack,irq1,nmi,speaker,gate2,
    output reg reset_request,output reg [7:0] port_b,
    output reg [31:0] operations
);
    reg [7:0] status1,status2,keycode;
    reg key_pending,parity_latched,external_latched,nmi_enable;
    assign ready=!rsp_valid && !cold_reset && !system_reset;
    wire accept=valid && ready;
    assign gate2=port_b[0];assign speaker=port_b[1] && pit_out2;
    assign keyboard_clock=port_b[6];assign keyboard_ready=port_b[6] && !port_b[7] && !key_pending && !cold_reset && !system_reset;
    assign keyboard_ack=key_pending;assign irq1=key_pending && !port_b[7];
    assign nmi=nmi_enable && (ndp_irq || (!port_b[4] && parity_latched) || (!port_b[5] && external_latched));
    always @(posedge clk)begin
        if(cold_reset)begin
            status1<=8'h2d;status2<=8'h0e;port_b<=0;keycode<=0;key_pending<=0;
            parity_latched<=0;external_latched<=0;nmi_enable<=0;reset_request<=0;
            rsp_valid<=0;rdata<=0;error<=0;operations<=0;
        end else begin
            reset_request<=0;
            if(port_b[4])parity_latched<=0;else if(parity_error)parity_latched<=1;
            if(port_b[5])external_latched<=0;else if(io_check)external_latched<=1;
            if(keyboard_valid && keyboard_ready)begin keycode<=keyboard_data;key_pending<=1;end
            if(keyboard_reset)begin key_pending<=0;keycode<=0;end
            if(system_reset)begin port_b<=0;key_pending<=0;parity_latched<=0;external_latched<=0;nmi_enable<=0;end
            // A system reset never discards an already accepted response.
            if(rsp_valid && rsp_ready)rsp_valid<=0;
            if(accept)begin
                rsp_valid<=1;error<=0;rdata<=0;operations<=operations+1'b1;
                if(write)case(address)
                    10'h060,10'h062,10'h063:begin end
                    10'h061:begin port_b<=wdata;if(wdata[7])key_pending<=0;end
                    10'h064:status1<=(wdata & 8'h72)|8'h0d;
                    10'h065:status2<=wdata;
                    10'h066:reset_request<=1;
                    10'h0a0:nmi_enable<=wdata[7];
                    default:error<=1;
                endcase
                else case(address)
                    10'h060:begin rdata<=port_b[7] ? status1:keycode;if(!port_b[7])key_pending<=0;end
                    10'h061:rdata<=port_b;
                    10'h062:rdata<={(!port_b[4] && parity_latched),(port_b[5] ? io_check:external_latched),pit_out2,1'b0,(port_b[2] ? status2[3:0]:status2[7:4])};
                    default:begin error<=1;rdata<=8'hff;end
                endcase
            end
        end
    end
endmodule
