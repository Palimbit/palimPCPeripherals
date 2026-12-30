// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// The 74LS612 memory mapper as the IBM PC AT uses it for the DMA page
// registers (IBM 5170 Technical Reference 6280070: I/O map p.1-37, port 80h
// p.1-39, page register addresses p.1-10, POST page register test p.5-41):
// sixteen 8-bit registers that the CPU writes and reads by the low four bits
// of the port, and a map port that gives the register selected by the board.
// The chip (TI SN74LS610-613, D2549, p.2-1021 to 2-1023) has sixteen 12-bit
// registers on D0-D11, selected by RS0-RS3 for the CPU and by MA0-MA3 for the
// map outputs MO0-MO11, which the 'LS612 does not latch. The AT uses eight
// bits of each. Only that use is modelled: pass mode (/MM high) and the output
// enable /ME are left out; see docs/dma8237.md.
// The CPU port answers every access, one response at a time; reads have no
// side effects. Reset clears the registers: an FPGA policy, the chip has no
// reset input.
module palim_ls612 #(
    // 1: the registers in one block RAM. map_data follows map_address one
    // clock later, reset does not clear the registers (configuration does)
    // and register_probe is 0.
    parameter integer COMPACT=0
)(
    input wire clk,reset,
    input wire io_valid,output wire io_ready,input wire io_write,
    input wire [3:0] io_address,input wire [7:0] io_wdata,
    output reg io_rsp_valid,input wire io_rsp_ready,output wire [7:0] io_rdata,
    input wire [3:0] map_address,output wire [7:0] map_data,
    output wire [127:0] register_probe
);
    integer k;
    assign io_ready=!io_rsp_valid && !reset;
    generate if(COMPACT!=0)begin:compact
    (* ramstyle="M9K" *) reg [7:0] registers[0:15];
    reg [7:0] cpu_data,mapped;reg read;
    initial for(k=0;k<16;k=k+1)registers[k]=0;
    wire accept=io_valid && io_ready;
    always @(posedge clk)begin
        if(accept && io_write)registers[io_address[3:0]]<=io_wdata;
        if(accept)begin cpu_data<=registers[io_address];read<=!io_write;end
        mapped<=registers[map_address];
        io_rsp_valid<=!reset && (accept || (io_rsp_valid && !io_rsp_ready));
    end
    assign io_rdata=cpu_data & {8{read}};assign map_data=mapped;assign register_probe=128'd0;
    end else begin:direct
    reg [7:0] registers[0:15],cpu_data;
    assign io_rdata=cpu_data;
    assign map_data=registers[map_address];
    genvar g;
    for(g=0;g<16;g=g+1)begin:probe
        assign register_probe[g*8 +:8]=registers[g];
    end
    always @(posedge clk)begin
        if(reset)begin
            io_rsp_valid<=0;cpu_data<=0;
            for(k=0;k<16;k=k+1)registers[k]<=0;
        end else begin
            if(io_rsp_valid && io_rsp_ready)io_rsp_valid<=0;
            if(io_valid && io_ready)begin
                io_rsp_valid<=1;cpu_data<=io_write ? 8'd0:registers[io_address];
                if(io_write)registers[io_address]<=io_wdata;
            end
        end
    end
    end endgenerate
endmodule
