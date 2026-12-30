// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
// Intel 8051 single-chip microcontroller: the MCS-51 instruction set, 128
// bytes of internal RAM, four 8-bit ports, timer/counters 0 and 1, the serial
// port in modes 1 and 3 and five interrupt sources on two priority levels.
// Written from Intel's "MCS 51 Microcontroller Family User's Manual" (272383-002).
//
// The program memory is outside: rom_addr is taken at a clock edge and
// rom_data is the byte at the address of the clock before. mc_en marks the
// machine cycles, one clock in every twelve oscillator periods. An
// instruction takes 1, 2 or 4 of them as in the manual; it reads its operands
// in its last machine cycle and the result that a port, a timer or a control
// register sees is written on the clock of the mc_en that ends it. The
// timers count, the pins INT0, INT1, T0 and T1 are sampled and the serial
// port moves once in each machine cycle, a few clocks after mc_en.
//
// Ports: pN_o is the latch, pN_i the level at the pins. A read of a port
// takes the pins, except in the read-modify-write instructions, which take
// the latch. P3 carries the alternate functions: RXD P3.0, TXD P3.1, INT0
// P3.2, INT1 P3.3, T0 P3.4, T1 P3.5, WR P3.6, RD P3.7. MOVX gives the address
// on bus_addr, the data to write on bus_wdata and holds bus_rd or bus_wr high
// through its second machine cycle; the byte read is taken from p0_i on the
// clock that ends it.
//
// docs/mcs51.md lists what is not built: serial modes 0 and 2, the idle and
// power-down modes, the address and data of MOVX on the pins of P0 and P2.
// The control is a microprogram; tools/mcs51_microcode.py holds its source.
`default_nettype none
module palim_mcs51(
 input wire clk,reset,mc_en,
 output wire [15:0] rom_addr,input wire [7:0] rom_data,
 input wire [7:0] p0_i,p1_i,p2_i,p3_i,
 output wire [7:0] p0_o,p1_o,p2_o,p3_o,
 output wire [15:0] bus_addr,output wire [7:0] bus_wdata,output wire bus_rd,bus_wr);

 // One block holds the internal RAM (000h-0FFh, indirect addresses), the
 // working cells and constants (100h-17Fh), the special function registers
 // (180h-1FFh) and, on its second port, eight bits of each microprogram word.
 (* ramstyle = "M9K, no_rw_check" *) reg [7:0] store[0:1023];
 (* romstyle = "M9K" *) reg [35:0] micro[0:511];
 integer n;
 initial begin
  for(n=0;n<1024;n=n+1)store[n]=8'h00;
  for(n=0;n<512;n=n+1)micro[n]=36'd0;
  // ---- tables made by tools/mcs51_microcode.py; do not edit them here
  micro[0]=36'h800000109;micro[1]=36'h010900004;micro[2]=36'h000000202;micro[3]=36'h0002B00C2;micro[4]=36'h010A00005;
  micro[5]=36'h010B00006;micro[6]=36'h0000F0007;micro[7]=36'h0018100FE;micro[8]=36'h119E00208;micro[9]=36'h121E00209;
  micro[10]=36'h1B9E0020A;micro[11]=36'h041E0020B;micro[12]=36'h049E0020C;micro[13]=36'h051E0020D;micro[14]=36'h018E0020E;
  micro[15]=36'h001280024;micro[16]=36'h009004210;micro[17]=36'h011004211;micro[18]=36'h018004212;micro[19]=36'h041004213;
  micro[20]=36'h049004214;micro[21]=36'h051004215;micro[22]=36'h000000216;micro[23]=36'h000000217;micro[24]=36'h049004218;
  micro[25]=36'h410004047;micro[26]=36'h05100421A;micro[27]=36'h0C5003D5E;micro[28]=36'h445000048;micro[29]=36'h445000049;
  micro[30]=36'h000004D5C;micro[31]=36'h0C100404A;micro[32]=36'h000000B1E;micro[33]=36'h000000B3A;micro[34]=36'h000000B3E;
  micro[35]=36'h06019014A;micro[36]=36'h018E00025;micro[37]=36'h000280026;micro[38]=36'h801000012;micro[39]=36'h805E00608;
  micro[40]=36'h000004027;micro[41]=36'h001000028;micro[42]=36'h000004610;micro[43]=36'h00100002A;micro[44]=36'h801004610;
  micro[45]=36'h801000012;micro[46]=36'h001000012;micro[47]=36'hC00000030;micro[48]=36'h802000012;micro[49]=36'h000004032;
  micro[50]=36'h805000012;micro[51]=36'h001000034;micro[52]=36'h000004035;micro[53]=36'h801000036;micro[54]=36'h002000012;
  micro[55]=36'h000004038;micro[56]=36'h805000039;micro[57]=36'h00000402E;micro[58]=36'h00000403B;micro[59]=36'h80500003C;
  micro[60]=36'h002000012;micro[61]=36'hC0000003E;micro[62]=36'h0028200FE;micro[63]=36'hC00004040;micro[64]=36'h802004610;
  micro[65]=36'h000004042;micro[66]=36'h805810043;micro[67]=36'h009810044;micro[68]=36'h00081002E;micro[69]=36'h011810034;
  micro[70]=36'h801004618;micro[71]=36'h041004247;micro[72]=36'h2B0000248;micro[73]=36'h230000249;micro[74]=36'h41000496E;
  micro[75]=36'h09B00004C;micro[76]=36'h800000F8A;micro[77]=36'h801000012;micro[78]=36'h00000096C;micro[79]=36'h00000096A;
  micro[80]=36'h2B100004F;micro[81]=36'h000004052;micro[82]=36'h805E00050;micro[83]=36'h001000054;micro[84]=36'h000004050;
  micro[85]=36'h09100404F;micro[86]=36'h000004057;micro[87]=36'h491000058;micro[88]=36'h01828098E;micro[89]=36'h00000005A;
  micro[90]=36'h00200005B;micro[91]=36'h0180000FE;micro[92]=36'h00200005D;micro[93]=36'h0000000FE;micro[94]=36'h00081005F;
  micro[95]=36'h009810060;micro[96]=36'h000810061;micro[97]=36'h001000062;micro[98]=36'h003004063;micro[99]=36'h000810064;
  micro[100]=36'h009810065;micro[101]=36'h000810066;micro[102]=36'h001000067;micro[103]=36'h004007D9A;micro[104]=36'hC02000069;
  micro[105]=36'h00228005E;micro[106]=36'h0010000FE;micro[107]=36'h00228005E;micro[108]=36'h00100006D;micro[109]=36'h0000000FE;
  micro[110]=36'h01181006F;micro[111]=36'h000004070;micro[112]=36'h001810071;micro[113]=36'h011810072;micro[114]=36'h000004073;
  micro[115]=36'h001003DBE;micro[116]=36'h099830075;micro[117]=36'h800830076;micro[118]=36'h0290000FE;micro[119]=36'h003280078;
  micro[120]=36'h004290079;micro[121]=36'h00082007A;micro[122]=36'h09983007B;micro[123]=36'h80083007C;micro[124]=36'h02900007D;
  micro[125]=36'h00000007E;micro[126]=36'h002E0007F;micro[127]=36'h000280080;micro[128]=36'h001290081;micro[129]=36'h0010000FE;
  micro[130]=36'h003280083;micro[131]=36'h004290084;micro[132]=36'h09B000085;micro[133]=36'h800000086;micro[134]=36'h02C00007D;
  micro[135]=36'h089820088;micro[136]=36'h000830089;micro[137]=36'h029830289;micro[138]=36'h00183008B;micro[139]=36'h00100008C;
  micro[140]=36'h01080008D;micro[141]=36'h00000008E;micro[142]=36'h006E0028E;micro[143]=36'h001A0008B;micro[144]=36'h001830091;
  micro[145]=36'h001000092;micro[146]=36'h010800093;micro[147]=36'h000E00094;micro[148]=36'h801000095;micro[149]=36'h0000000FE;
  micro[150]=36'h001A00091;micro[151]=36'h059E00297;micro[152]=36'h221E00298;micro[153]=36'h068E00299;micro[154]=36'h260E0029A;
  micro[155]=36'h46800009C;micro[156]=36'h46800009D;micro[157]=36'h468000099;micro[158]=36'h010E0029E;micro[159]=36'h0991000A0;
  micro[160]=36'h0001013CA;micro[161]=36'h0991100A2;micro[162]=36'h0001115CC;micro[163]=36'h0010000A4;micro[164]=36'h0000040A5;
  micro[165]=36'h4511300A6;micro[166]=36'h4410040A7;micro[167]=36'h0510040A8;micro[168]=36'h000E0000D;micro[169]=36'h0002B01CF;
  micro[170]=36'h4990000AC;micro[171]=36'h8810000AC;micro[172]=36'h0F02B00AD;micro[173]=36'h000E000AE;micro[174]=36'h8010000AF;
  micro[175]=36'h470E000B0;micro[176]=36'h000003BDC;micro[177]=36'h8011200B2;micro[178]=36'h3190000B3;micro[179]=36'h018F0017F;
  micro[180]=36'h0012A00B5;micro[181]=36'h0002B00B6;micro[182]=36'h000E001ED;micro[183]=36'h0002B00B8;micro[184]=36'h8012B00B9;
  micro[185]=36'h0A92B00BA;micro[186]=36'h0002A0BEE;micro[187]=36'h0B12B00BC;micro[188]=36'h0002B0BFA;micro[189]=36'h000E000BE;
  micro[190]=36'h409E000BF;micro[191]=36'h000E000C1;micro[192]=36'h801E000C1;micro[193]=36'h000E03BFC;micro[194]=36'h8010000C3;
  micro[195]=36'h018F000C4;micro[196]=36'h0002A00C5;micro[197]=36'h8010000C6;micro[198]=36'h33000017F;micro[199]=36'h0000002C7;
  micro[200]=36'h0000002C8;micro[201]=36'h0000002C9;micro[202]=36'h0000002CA;micro[203]=36'h0000002CB;micro[204]=36'h0000002CC;
  micro[205]=36'h0000002CD;micro[206]=36'h0000002CE;micro[207]=36'h0000002CF;micro[208]=36'h0000002D0;micro[209]=36'h0000002D1;
  micro[210]=36'h0000002D2;micro[211]=36'h0000002D3;micro[212]=36'h0000002D4;micro[213]=36'h0000002D5;micro[214]=36'h0000002D6;
  micro[215]=36'h0000002D7;micro[216]=36'h0000002D8;micro[217]=36'h0000002D9;micro[218]=36'h0000002DA;micro[219]=36'h0000002DB;
  micro[220]=36'h0000002DC;micro[221]=36'h0000002DD;micro[222]=36'h0000002DE;micro[223]=36'h0000002DF;micro[224]=36'h0000002E0;
  micro[225]=36'h0000002E1;micro[226]=36'h0000002E2;micro[227]=36'h0000002E3;micro[228]=36'h0000002E4;micro[229]=36'h0000002E5;
  micro[230]=36'h0000002E6;micro[231]=36'h0000002E7;micro[232]=36'h0000002E8;micro[233]=36'h0000002E9;micro[234]=36'h0000002EA;
  micro[235]=36'h0000002EB;micro[236]=36'h0000002EC;micro[237]=36'h0000002ED;micro[238]=36'h0000002EE;micro[239]=36'h0000002EF;
  micro[240]=36'h0000002F0;micro[241]=36'h0000002F1;micro[242]=36'h0000002F2;micro[243]=36'h0000002F3;micro[244]=36'h0000002F4;
  micro[245]=36'h0000002F5;micro[246]=36'h0000002F6;micro[247]=36'h0000002F7;micro[248]=36'h0000002F8;micro[249]=36'h0000002F9;
  micro[250]=36'h0000002FA;micro[251]=36'h0000002FB;micro[252]=36'h0000002FC;micro[253]=36'h0000002FD;micro[254]=36'h0000002FE;
  micro[255]=36'h0008A1B0A;micro[256]=36'h00000179E;micro[257]=36'hC0000005C;micro[258]=36'hC02000059;micro[259]=36'h801000099;
  micro[260]=36'h009E00304;micro[261]=36'h00200002A;micro[262]=36'h00000C02B;micro[263]=36'h00000C02B;micro[264]=36'h00000C010;
  micro[265]=36'h000E00119;micro[266]=36'h0008B1D0C;micro[267]=36'h0098A010A;micro[268]=36'h000001F0E;micro[269]=36'h0098B010C;
  micro[270]=36'h800E00400;micro[271]=36'h0008C211A;micro[272]=36'h00200017B;micro[273]=36'hC0000006B;micro[274]=36'hC00000068;
  micro[275]=36'h80100009A;micro[276]=36'h011E00314;micro[277]=36'h00200002A;micro[278]=36'h00000C02B;micro[279]=36'h00000C02B;
  micro[280]=36'h00000C011;micro[281]=36'h000F00129;micro[282]=36'h0008D232C;micro[283]=36'h0008C2B1C;micro[284]=36'h0898C0020;
  micro[285]=36'h0008C2D2A;micro[286]=36'h0008D232C;micro[287]=36'h00000011A;micro[288]=36'h00200017B;micro[289]=36'hC0000005C;
  micro[290]=36'h00081006E;micro[291]=36'h801E00097;micro[292]=36'hC02E00008;micro[293]=36'h002000028;micro[294]=36'h00000C029;
  micro[295]=36'h00000C029;micro[296]=36'h00000C027;micro[297]=36'h000D00139;micro[298]=36'h0018A011A;micro[299]=36'h00000011A;
  micro[300]=36'h0008C253C;micro[301]=36'h0008D2F2E;micro[302]=36'h0898D0021;micro[303]=36'h0018B012C;micro[304]=36'h00200017B;
  micro[305]=36'hC0000006B;micro[306]=36'h00081006E;micro[307]=36'h801E00098;micro[308]=36'hC02E00009;micro[309]=36'h002000028;
  micro[310]=36'h00000C029;micro[311]=36'h00000C029;micro[312]=36'h00000C027;micro[313]=36'h000820149;micro[314]=36'h0008C253C;
  micro[315]=36'h00000012C;micro[316]=36'h00019274A;micro[317]=36'h0898C0022;micro[318]=36'h00019274A;micro[319]=36'h00000013C;
  micro[320]=36'h000000D6C;micro[321]=36'hC0000005C;micro[322]=36'h002E0002C;micro[323]=36'h00200003F;micro[324]=36'hC02E0000C;
  micro[325]=36'h002000028;micro[326]=36'h00000C029;micro[327]=36'h00000C029;micro[328]=36'h00000C027;micro[329]=36'h000830159;
  micro[330]=36'h0001A294C;micro[331]=36'h801190023;micro[332]=36'h800E00400;micro[333]=36'h8011A314E;micro[334]=36'h0781A010E;
  micro[335]=36'h00000335A;micro[336]=36'h000000D6A;micro[337]=36'hC0000006B;micro[338]=36'h002E0002C;micro[339]=36'h00200003F;
  micro[340]=36'hC02E0000B;micro[341]=36'h002000028;micro[342]=36'h00000C029;micro[343]=36'h00000C029;micro[344]=36'h00000C027;
  micro[345]=36'h000880169;micro[346]=36'h800E00400;micro[347]=36'h01899010E;micro[348]=36'h410004047;micro[349]=36'h04900435D;
  micro[350]=36'h00000096A;micro[351]=36'h00000096C;micro[352]=36'h08100004E;micro[353]=36'hC0000005C;micro[354]=36'h002E0002C;
  micro[355]=36'h00200003F;micro[356]=36'hC02E0000D;micro[357]=36'h002000028;micro[358]=36'h00000C029;micro[359]=36'h00000C029;
  micro[360]=36'h00000C027;micro[361]=36'h000890179;micro[362]=36'hC0200004B;micro[363]=36'hC000000FE;micro[364]=36'hC000000FE;
  micro[365]=36'hC0200004B;micro[366]=36'h04128016A;micro[367]=36'hC000000FE;micro[368]=36'h08100004F;micro[369]=36'hC0000006B;
  micro[370]=36'h002000D7C;micro[371]=36'h801820074;micro[372]=36'hC02E0000E;micro[373]=36'h00200002F;micro[374]=36'hC0200C02E;
  micro[375]=36'hC0200C02E;micro[376]=36'hC02000012;micro[377]=36'h0008A0189;micro[378]=36'h00000037A;micro[379]=36'h002008046;
  micro[380]=36'h002008046;micro[381]=36'h00000037D;micro[382]=36'h28000037E;micro[383]=36'h20000037F;micro[384]=36'hC0200004B;
  micro[385]=36'hC0000005C;micro[386]=36'h002000D7A;micro[387]=36'h801000082;micro[388]=36'h801E017EC;micro[389]=36'h00200003A;
  micro[390]=36'h00000C033;micro[391]=36'h00000C033;micro[392]=36'h00200C02D;micro[393]=36'h0008B0199;micro[394]=36'h02C003F8C;
  micro[395]=36'h41000018A;micro[396]=36'h00000038C;micro[397]=36'h00028004D;micro[398]=36'hC0200004B;micro[399]=36'hC0000018D;
  micro[400]=36'hC0283003D;micro[401]=36'hC0000006B;micro[402]=36'h00200017B;micro[403]=36'h801000077;micro[404]=36'hC02E0000A;
  micro[405]=36'h002000028;micro[406]=36'h00000C029;micro[407]=36'h00000C029;micro[408]=36'h00000C027;micro[409]=36'h0008C01A9;
  micro[410]=36'h0000039AC;micro[411]=36'h000283F9C;micro[412]=36'h01828006A;micro[413]=36'h00100005D;micro[414]=36'h00000039E;
  micro[415]=36'h0000019AA;micro[416]=36'h002000D7C;micro[417]=36'hC0000005C;micro[418]=36'h00200017B;micro[419]=36'h000820087;
  micro[420]=36'h801F017CE;micro[421]=36'h0000000FE;micro[422]=36'h002000037;micro[423]=36'h002000037;micro[424]=36'h002000031;
  micro[425]=36'h0008D01B9;micro[426]=36'h0000003AA;micro[427]=36'h00000005E;micro[428]=36'h0000037AE;micro[429]=36'h00024006C;
  micro[430]=36'h0000035BA;micro[431]=36'h0000035BC;micro[432]=36'h002000D7A;micro[433]=36'hC0000006B;micro[434]=36'h00200017B;
  micro[435]=36'h000000D7E;micro[436]=36'hC02E00050;micro[437]=36'h002000051;micro[438]=36'hC0200C053;micro[439]=36'hC0200C053;
  micro[440]=36'hC0200C050;micro[441]=36'h0009801C9;micro[442]=36'h00020006C;micro[443]=36'h00021006C;micro[444]=36'h00022006C;
  micro[445]=36'h00023006C;micro[446]=36'h0000003BE;micro[447]=36'h0000003BF;micro[448]=36'h002000041;micro[449]=36'hC0000005C;
  micro[450]=36'h00200017B;micro[451]=36'h2000003C3;micro[452]=36'h80100009B;micro[453]=36'h002000028;micro[454]=36'h00000C029;
  micro[455]=36'h00000C029;micro[456]=36'h00000C027;micro[457]=36'h000A801D9;micro[458]=36'h0001100A1;micro[459]=36'h7990001CA;
  micro[460]=36'h018E003CC;micro[461]=36'h7990001CC;micro[462]=36'h0012A00A9;micro[463]=36'h0002A11DA;micro[464]=36'h000810045;
  micro[465]=36'hC0000006B;micro[466]=36'h00200017B;micro[467]=36'h2800003D3;micro[468]=36'h80110009F;micro[469]=36'h002000056;
  micro[470]=36'h80100C0A3;micro[471]=36'h80100C0A3;micro[472]=36'h00000C055;micro[473]=36'h000B801E9;micro[474]=36'h0002B00AB;
  micro[475]=36'h8012B00AA;micro[476]=36'h0002A11DA;micro[477]=36'h0000017DE;micro[478]=36'h0000000FE;micro[479]=36'h0000019EA;
  micro[480]=36'h00082008A;micro[481]=36'hC0000005C;micro[482]=36'h00000C08F;micro[483]=36'h00000C08F;micro[484]=36'h000E003E4;
  micro[485]=36'h002000028;micro[486]=36'h00000C029;micro[487]=36'h00000C029;micro[488]=36'h00000C027;micro[489]=36'h0008701F9;
  micro[490]=36'h0000003EA;micro[491]=36'h0002B00B1;micro[492]=36'h000F000B4;micro[493]=36'h099E000B7;micro[494]=36'h8012B00BB;
  micro[495]=36'h8012B01FB;micro[496]=36'h000820090;micro[497]=36'hC0000006B;micro[498]=36'h00000C096;micro[499]=36'h00000C096;
  micro[500]=36'h80100009E;micro[501]=36'h002E0002D;micro[502]=36'h80100C02E;micro[503]=36'h80100C02E;micro[504]=36'h801000012;
  micro[505]=36'h010800001;micro[506]=36'h000E000C0;micro[507]=36'h0312B00BD;micro[508]=36'h099E000B7;micro[509]=36'h0000017FE;
  micro[510]=36'h0000000FE;micro[511]=36'h000001802;
  store[256]=8'h01;store[257]=8'h02;store[258]=8'h04;store[259]=8'h08;store[260]=8'h10;store[261]=8'h20;store[262]=8'h40;store[263]=8'h80;
  store[271]=8'h07;store[272]=8'h06;store[273]=8'h60;store[274]=8'hFF;store[275]=8'h0F;store[288]=8'h03;store[289]=8'h0B;store[290]=8'h13;
  store[291]=8'h1B;store[292]=8'h23;store[513]=8'h08;store[516]=8'h08;store[517]=8'h08;store[519]=8'h08;store[520]=8'h08;store[521]=8'h08;
  store[522]=8'h08;store[523]=8'h08;store[524]=8'h08;store[525]=8'h08;store[526]=8'h08;store[527]=8'h08;store[528]=8'h08;store[529]=8'h08;
  store[530]=8'h08;store[531]=8'h08;store[532]=8'h08;store[533]=8'h08;store[536]=8'h08;store[538]=8'h08;store[547]=8'hC8;store[548]=8'h08;
  store[553]=8'h02;store[555]=8'h02;store[558]=8'h02;store[562]=8'h04;store[563]=8'h02;store[566]=8'h01;store[568]=8'h04;store[572]=8'h01;
  store[574]=8'h08;store[579]=8'h08;store[581]=8'h0A;store[583]=8'h08;store[587]=8'h05;store[595]=8'h02;store[597]=8'h08;store[600]=8'h08;
  store[602]=8'h05;store[603]=8'h06;store[604]=8'h05;store[605]=8'h07;store[607]=8'h08;store[609]=8'h02;store[610]=8'h08;store[612]=8'h08;
  store[614]=8'h02;store[615]=8'h08;store[617]=8'h08;store[618]=8'h05;store[619]=8'h08;store[620]=8'h05;store[621]=8'h06;store[622]=8'h0A;
  store[624]=8'h06;store[625]=8'h0A;store[627]=8'h05;store[628]=8'h05;store[630]=8'h06;store[631]=8'h08;store[632]=8'h08;store[634]=8'h05;
  store[636]=8'h06;store[638]=8'h08;store[640]=8'h05;store[641]=8'h06;store[642]=8'h08;store[643]=8'h08;store[644]=8'h05;store[646]=8'h06;
  store[647]=8'h08;store[649]=8'h08;store[650]=8'h02;store[651]=8'hB0;store[652]=8'h08;store[653]=8'h90;store[654]=8'h08;store[655]=8'h02;
  store[656]=8'h02;store[657]=8'hB0;store[658]=8'h08;store[661]=8'hA0;store[662]=8'h02;store[663]=8'h08;store[664]=8'h08;store[665]=8'h08;
  store[666]=8'h08;store[670]=8'h08;store[675]=8'h02;store[679]=8'h08;store[681]=8'h08;store[684]=8'h08;store[687]=8'h08;store[688]=8'hD0;
  store[691]=8'h08;store[692]=8'h08;store[693]=8'h08;store[697]=8'h08;store[702]=8'h08;store[705]=8'hD0;store[707]=8'h08;store[768]=8'h20;
  store[769]=8'h80;store[770]=8'h80;store[772]=8'h08;store[773]=8'h01;store[776]=8'h04;store[777]=8'h08;store[779]=8'h28;store[780]=8'h10;
  store[781]=8'h38;store[784]=8'hF1;store[785]=8'hC0;store[786]=8'h80;store[788]=8'h08;store[789]=8'h11;store[790]=8'h10;store[791]=8'h10;
  store[792]=8'h04;store[793]=8'h08;store[796]=8'h08;store[799]=8'h40;store[800]=8'hB1;store[801]=8'h80;store[802]=8'h80;store[805]=8'h01;
  store[808]=8'h04;store[809]=8'h08;store[810]=8'h48;store[811]=8'h40;store[814]=8'h08;store[815]=8'h58;store[816]=8'hB1;store[817]=8'hC0;
  store[818]=8'h90;store[821]=8'h11;store[822]=8'h10;store[823]=8'h10;store[824]=8'h14;store[825]=8'h08;store[827]=8'h50;store[829]=8'h08;
  store[831]=8'h60;store[832]=8'h80;store[833]=8'h80;store[834]=8'h41;store[835]=8'hC1;store[837]=8'h41;store[838]=8'h40;store[839]=8'h40;
  store[840]=8'h44;store[841]=8'h08;store[846]=8'h08;store[848]=8'h80;store[849]=8'hC0;store[850]=8'h31;store[851]=8'hB1;store[853]=8'h31;
  store[854]=8'h30;store[855]=8'h30;store[856]=8'h34;store[857]=8'h08;store[859]=8'hE8;store[861]=8'h08;store[864]=8'h80;store[865]=8'h80;
  store[866]=8'h51;store[867]=8'hD1;store[869]=8'h51;store[870]=8'h50;store[871]=8'h50;store[872]=8'h54;store[873]=8'h08;store[878]=8'h08;
  store[880]=8'h80;store[881]=8'hC0;store[882]=8'hC1;store[883]=8'h80;store[885]=8'h81;store[888]=8'h04;store[889]=8'h08;store[891]=8'h03;
  store[892]=8'h03;store[896]=8'h80;store[897]=8'h80;store[898]=8'hC1;store[899]=8'h80;store[901]=8'h81;store[902]=8'h80;store[903]=8'h80;
  store[904]=8'h81;store[905]=8'h08;store[906]=8'h06;store[912]=8'h88;store[913]=8'hC0;store[914]=8'hE1;store[915]=8'h80;store[917]=8'h21;
  store[918]=8'h20;store[919]=8'h20;store[920]=8'h24;store[921]=8'h08;store[924]=8'h06;store[925]=8'h05;store[928]=8'hD1;store[929]=8'h80;
  store[930]=8'h41;store[931]=8'h80;store[934]=8'h81;store[935]=8'h81;store[936]=8'h81;store[937]=8'h08;store[939]=8'h70;store[944]=8'hD1;
  store[945]=8'hC0;store[946]=8'h21;store[948]=8'h80;store[949]=8'h81;store[950]=8'h80;store[951]=8'h80;store[952]=8'h80;store[953]=8'h08;
  store[959]=8'h80;store[960]=8'h81;store[961]=8'h80;store[962]=8'h11;store[965]=8'h71;store[966]=8'h70;store[967]=8'h70;store[968]=8'h74;
  store[969]=8'h08;store[972]=8'h08;store[974]=8'h08;store[976]=8'h80;store[977]=8'hC0;store[978]=8'h01;store[981]=8'hC1;store[984]=8'h84;
  store[985]=8'h08;store[990]=8'hF0;store[992]=8'h80;store[993]=8'h80;store[994]=8'h80;store[995]=8'h80;store[996]=8'h08;store[997]=8'h61;
  store[998]=8'h60;store[999]=8'h60;store[1000]=8'h64;store[1001]=8'h08;store[1005]=8'h08;store[1008]=8'h80;store[1009]=8'hC0;store[1010]=8'h80;
  store[1011]=8'h80;store[1013]=8'h01;store[1016]=8'h04;store[1017]=8'h08;store[1019]=8'h08;store[1020]=8'h08;store[1022]=8'hF0;
  // ---- end of the tables
 end
 reg [35:0] um;reg [7:0] ux,ram_q;
 wire [8:0] u_next=um[8:0];wire [4:0] u_cs=um[13:9];wire [1:0] u_asel=um[15:14];wire [7:0] u_c=um[23:16];
 wire [2:0] u_bus=um[26:24];wire [3:0] u_alu=um[30:27];wire [2:0] u_f=um[33:31];wire [1:0] u_t=um[35:34];
 wire [2:0] u_ad=ux[2:0];wire u_we=ux[3];wire [3:0] u_x=ux[7:4];
 localparam [3:0] SAMPLE=4'd1,T0INC=4'd2,T1INC=4'd3,TF0SET=4'd4,T1OVF=4'd5,TF1SET=4'd6,INTACK=4'd7,RETI=4'd8,
  BUSRD=4'd9,BUSWR=4'd10,XHLD=4'd11,TXBIT=4'd12,LOOP=4'd13,RXWR=4'd14,ARM3=4'd15;

 reg [15:0] pc;reg [7:0] ir,t,xh;reg [8:0] ad;reg [2:0] opx;
 reg first,armed,tick_pend,pc_moved,lp;reg [1:0] cyc;
 reg cy,ac,ov,par,z,k,h;reg [1:0] rs;
 reg [7:0] p0,p1,p2,p3,tmod;
 reg tf1,tr1,tf0,tr0,ie1,it1,ie0,it0,ea,smod,sm0,sm1,sm2,ren,tb8,rb8,ti,ri;
 reg [4:0] ien,ipr,snap;reg [2:0] idx;reg lvl,isv_hi,isv_lo;
 reg i0s,i1s,t0s,t0p,t1s,t1p,ovf0p,ovf1p,rd_bus,wr_bus;
 reg rd_psw,rd_tcon,rd_scon,rd_port;reg [1:0] rd_pn;
 reg bdiv,tx_req,tx_ev,txd,rx_prev,rx_first,rx_ev,rx_bit,rx_last,rb8v,s7,s8;reg [3:0] tx_div,tx_cnt,rx_div,rx_cnt;

 // Sequencing. A word with cs = 1 waits for the end of the machine cycle;
 // the first word of a two-cycle instruction is put off by one cycle.
 wire tick_word=u_cs==5'd1;
 wire skip=first&&u_x[3]&&!armed;
 wire tick_ok=(mc_en||tick_pend)&&!pc_moved;
 wire go=tick_word&&!skip&&tick_ok&&!reset;
 wire act=!reset&&!skip&&(!tick_word||tick_ok);
 wire fin=go&&cyc==2'd0;
 wire [3:0] strobe=first||!act ? 4'd0:u_x;
 wire int_take;

 // Timer/counter control (TMOD, TCON) and the events of the serial port
 wire t0m3=tmod[1:0]==2'd3;
 wire count0=tr0&&(!tmod[3]||p3_i[2])&&(!tmod[2]||t0p&&!t0s);
 wire count1=(tr1||t0m3)&&(!tmod[7]||p3_i[3])&&(!tmod[6]||t1p&&!t1s)&&tmod[5:4]!=2'd3;
 wire th0run=t0m3&&tr1;
 wire rare=ovf0p||ovf1p||th0run||tx_ev||rx_ev;
 wire rx_ok=!ri&&(!sm2||rb8v);
 reg cond;
 always @* case(u_cs)
  5'd4:cond=z; 5'd5:cond=k; 5'd6:cond=cy; 5'd7:cond=t[7]; 5'd8:cond=t[0]; 5'd9:cond=h||ac; 5'd10:cond=k||cy;
  5'd11:cond=armed; 5'd12:cond=cyc==2'd0; 5'd13:cond=count0; 5'd14:cond=count1; 5'd15:cond=rare;
  5'd16:cond=ovf0p; 5'd17:cond=ovf1p; 5'd18:cond=th0run; 5'd19:cond=tx_ev; 5'd20:cond=rx_ev;
  5'd21:cond=tmod[1]; 5'd22:cond=tmod[0]; 5'd23:cond=tmod[5]; 5'd24:cond=rx_last; 5'd25:cond=rx_ok;
  5'd26:cond=idx[0]; 5'd27:cond=idx[1]; 5'd28:cond=idx[2]; 5'd29:cond=lp; 5'd30:cond=ir[4]; 5'd31:cond=opx[2];
  default:cond=1'b0;
 endcase
 wire [8:0] dispatch={1'b1,ir[7:3],ir[3] ? 3'b000:ir[2:0]};
 wire [8:0] uaddr=reset ? 9'h000:skip ? 9'h0FE:go ? 9'h0FF:u_cs==5'd2 ? dispatch:
  u_next|{6'b0,u_cs==5'd3 ? opx:{2'b00,cond}};

 // Internal RAM address. Rn is in the bank that RS1, RS0 select; @Ri uses R0 or R1.
 wire [4:0] regaddr={rs,ir[2]&&ir[3],ir[1]&&ir[3],ir[0]};
 reg [8:0] ra;
 always @* case(u_asel)
  2'd0:ra={1'b1,u_c};
  2'd1:ra=ad;
  2'd2:ra={1'b1,u_c[7:3],ad[2:0]};
  default:ra={4'b0000,regaddr};
 endcase
 wire sfr=ra[8]&&ra[7];
 wire a_port=sfr&&!ra[6]&&ra[3:0]==4'h0;
 wire a_pcon=ra==9'h187,a_tcon=ra==9'h188,a_tmod=ra==9'h189,a_scon=ra==9'h198,a_sbuf=ra==9'h199;
 wire a_ie=ra==9'h1A8,a_ip=ra==9'h1B8,a_psw=ra==9'h1D0,a_acc=ra==9'h1E0;
 wire we=act&&u_we;
 // A write to SBUF loads the transmitter; a read takes the receive buffer.
 wire sbuf_tx=we&&a_sbuf&&strobe!=RXWR;
 wire [8:0] wa={ra[8],ra[7]&&!sbuf_tx,ra[6:0]};

 // The bus and the adder
 wire [7:0] ramx=rd_psw ? {cy,ac,ram_q[5:3],ov,ram_q[1],par}:
  rd_tcon ? {tf1,ram_q[6],tf0,ram_q[4],ie1,ram_q[2],ie0,ram_q[0]}:
  rd_scon ? {ram_q[7:3],rb8,ti,ri}:ram_q;
 wire [7:0] pins=rd_pn==2'd0 ? p0_i:rd_pn==2'd1 ? p1_i:rd_pn==2'd2 ? p2_i:p3_i;
 reg [7:0] bus;
 always @* case(u_bus)
  3'd1:bus=ramx;
  3'd2:bus=rom_data;
  3'd3:bus=pc[7:0];
  3'd4:bus=pc[15:8];
  3'd5:bus=rd_port ? pins:ramx;
  3'd6:bus=p0_i;
  default:bus=8'h00;
 endcase
 reg [1:0] psel,qsel;reg [2:0] csel;
 always @* case(u_alu)
  4'd0:{psel,qsel,csel}={2'd0,2'd0,3'd0};  // the bus
  4'd1:{psel,qsel,csel}={2'd0,2'd0,3'd1};  // bus + 1
  4'd2:{psel,qsel,csel}={2'd2,2'd0,3'd0};  // bus + not T
  4'd3:{psel,qsel,csel}={2'd1,2'd0,3'd0};  // T + bus
  4'd4:{psel,qsel,csel}={2'd1,2'd0,3'd2};  // T + bus + CY
  4'd5:{psel,qsel,csel}={2'd1,2'd0,3'd4};  // T + bus + K
  4'd6:{psel,qsel,csel}={2'd2,2'd0,3'd1};  // bus - T
  4'd7:{psel,qsel,csel}={2'd2,2'd0,3'd3};  // bus - T - CY
  4'd8:{psel,qsel,csel}={2'd0,2'd2,3'd0};  // T and bus
  4'd9:{psel,qsel,csel}={2'd1,2'd3,3'd0};  // T or bus
  4'd10:{psel,qsel,csel}={2'd3,2'd3,3'd0}; // T xor bus
  4'd11:{psel,qsel,csel}={2'd1,2'd0,3'd5}; // T + bus + T7
  4'd12:{psel,qsel,csel}={2'd0,2'd1,3'd2}; // T shifted right, CY in
  4'd13:{psel,qsel,csel}={2'd0,2'd1,3'd6}; // T rotated right
  4'd14:{psel,qsel,csel}={2'd0,2'd1,3'd4}; // T shifted right, K in
  default:{psel,qsel,csel}={2'd0,2'd1,3'd7}; // T shifted right, received bit in
 endcase
 reg cin;
 always @* case(csel)
  3'd0:cin=1'b0; 3'd1:cin=1'b1; 3'd2:cin=cy; 3'd3:cin=!cy; 3'd4:cin=k; 3'd5:cin=t[7]; 3'd6:cin=t[0];
  default:cin=rx_bit;
 endcase
 wire shr=qsel==2'd1;
 wire [7:0] p=psel==2'd0 ? 8'h00:psel==2'd1 ? t:psel==2'd2 ? ~t:t&~bus;
 wire [7:0] q=qsel==2'd0 ? bus:qsel==2'd1 ? {cin,t[7:1]}:qsel==2'd2 ? t&bus:bus&~t;
 wire [8:0] s9={1'b0,p}+{1'b0,q}+{8'b0,cin&&!shr};
 wire [7:0] sum=s9[7:0];
 wire c8=s9[8],cout=shr ? t[0]:c8;
 wire c4=sum[4]^p[4]^q[4],c5=sum[5]^p[5]^q[5],c7=sum[7]^p[7]^q[7];

 // Interrupts: IE0, TF0, IE1, TF1, RI or TI, in that order within a level.
 // The flags are those of the machine cycle before the last one of the
 // instruction; RETI and a write to IE or IP let one more instruction run.
 wire [4:0] req=snap&ien&{5{ea}},rh=req&ipr,rl=req&~ipr;
 wire take_hi=|rh&&!isv_hi,take_lo=|rl&&!isv_hi&&!isv_lo&&!(|rh);
 wire [3:0] rsel=take_hi ? rh[3:0]:rl[3:0];
 wire [2:0] pidx=rsel[0] ? 3'd0:rsel[1] ? 3'd1:rsel[2] ? 3'd2:rsel[3] ? 3'd3:3'd4;
 assign int_take=fin&&(take_hi||take_lo)&&strobe!=RETI&&!(we&&(a_ie||a_ip));

 // Serial port, modes 1 and 3: sixteen timer 1 overflows to a bit, or
 // thirty-two with SMOD clear.
 wire btick=strobe==T1OVF;
 wire tick16=btick&&(smod||bdiv);
 wire rxn=p3_i[0];
 wire rxmaj=s7&&s8||s7&&rxn||s8&&rxn;

 always @(posedge clk)begin
  um<=micro[uaddr];
  ux<=store[{1'b1,uaddr}];
 end
 always @(posedge clk)begin
  if(we)store[{1'b0,wa}]<=sum;
  ram_q<=store[{1'b0,wa}];
 end
 always @(posedge clk)begin
  first<=!reset&&!skip&&!go&&u_cs==5'd2;
  tick_pend<=!reset&&(mc_en||tick_pend)&&!go;
  rd_psw<=a_psw;rd_tcon<=a_tcon;rd_scon<=a_scon;rd_port<=a_port;rd_pn<=ra[5:4];
  pc_moved<=1'b0;
  if(act&&first)opx<=u_x[2:0];
  if(act&&(u_t==2'd3||u_ad==3'd1)||fin&&!int_take)begin pc<=pc+16'd1;pc_moved<=1'b1;end
  if(act&&u_ad==3'd5)begin pc[7:0]<=sum;pc_moved<=1'b1;end
  if(act&&u_ad==3'd6)begin pc[15:8]<=sum;pc_moved<=1'b1;end
  if(act&&u_ad==3'd7)begin pc[10:8]<=ir[7:5];pc_moved<=1'b1;end
  if(fin)ir<=int_take ? 8'h00:rom_data;
  if(act)case(u_t)
   2'd1:t<=sum;
   2'd2,2'd3:t<=bus;
   default:;
  endcase
  if(act)case(u_ad)
   3'd1:ad<={bus[7],bus};
   3'd2:ad<={1'b0,bus};
   // Bits 00h-7Fh are in RAM bytes 20h-2Fh; 80h-FFh are in the registers whose address ends in 0 or 8
   3'd3:ad<=bus[7] ? {1'b1,bus[7:3],3'b000}:{5'b00010,bus[6:3]};
   3'd4:ad<={4'b0000,regaddr};
   default:;
  endcase
  if(skip)begin armed<=1'b1;cyc<=2'd1;end
  else if(go)begin
   if(cyc!=2'd0)cyc<=cyc-2'd1;
   else begin armed<=int_take;cyc<={1'b0,int_take};end
  end else if(strobe==ARM3)begin armed<=1'b1;cyc<=2'd3;end
  if(strobe==LOOP)lp<=!lp;
  if(strobe==XHLD)xh<=bus;
  if(strobe==BUSRD)rd_bus<=1'b1;
  if(strobe==BUSWR)wr_bus<=1'b1;
  if(go)begin rd_bus<=1'b0;wr_bus<=1'b0;snap<={ri||ti,tf1,ie1,tf0,ie0};end
  if(int_take)begin idx<=pidx;lvl<=take_hi;end

  // PSW: CY, AC, OV from the adder, P the parity of the accumulator
  if(act&&u_f!=3'd0)begin z<=sum==8'h00;k<=cout;h<=c4;end
  if(act)case(u_f)
   3'd2:begin cy<=c8;ac<=c4;ov<=c7^c8;end
   3'd3:begin cy<=!c8;ac<=!c4;ov<=c7^c8;end
   3'd4:cy<=cout;
   3'd5:cy<=!cout;
   3'd6:ov<=cout;
   3'd7:cy<=cy||c8;
   default:;
  endcase
  if(we&&a_psw)begin cy<=sum[7];ac<=sum[6];rs<=sum[4:3];ov<=sum[2];end
  if(we&&a_acc)par<=^sum;
  if(we&&a_port)case(ra[5:4])
   2'd0:p0<=sum;
   2'd1:p1<=sum;
   2'd2:p2<=sum;
   default:p3<=sum;
  endcase
  if(we&&a_tmod)tmod<=sum;
  if(we&&a_ie)begin ea<=sum[7];ien<=sum[4:0];end
  if(we&&a_ip)ipr<=sum[4:0];
  if(we&&a_pcon)smod<=sum[7];

  // Timers: the overflow of the low byte waits for the high byte, the reload or the flag
  if(strobe==T0INC)ovf0p<=tmod[1:0]==2'd0 ? c5:c8;
  if(strobe==T1INC)ovf1p<=tmod[5:4]==2'd0 ? c5:c8;
  if(act&&u_cs==5'd16)ovf0p<=1'b0;
  if(act&&u_cs==5'd17)ovf1p<=1'b0;
  if(strobe==TF0SET)tf0<=1'b1;
  if(strobe==TF1SET||strobe==T1OVF&&!t0m3)tf1<=1'b1;
  // INT0 and INT1: the flag follows the level, or keeps a high-to-low transition
  if(strobe==SAMPLE)begin
   i0s<=p3_i[2];i1s<=p3_i[3];t0s<=p3_i[4];t0p<=t0s;t1s<=p3_i[5];t1p<=t1s;
   ie0<=it0 ? ie0||i0s&&!p3_i[2]:!p3_i[2];
   ie1<=it1 ? ie1||i1s&&!p3_i[3]:!p3_i[3];
  end
  if(strobe==INTACK)begin
   if(lvl)isv_hi<=1'b1;else isv_lo<=1'b1;
   case(idx)
    3'd0:if(it0)ie0<=1'b0;
    3'd1:tf0<=1'b0;
    3'd2:if(it1)ie1<=1'b0;
    3'd3:tf1<=1'b0;
    default:;
   endcase
  end
  if(strobe==RETI)begin if(isv_hi)isv_hi<=1'b0;else isv_lo<=1'b0;end
  if(we&&a_tcon){tf1,tr1,tf0,tr0,ie1,it1,ie0,it0}<=sum;

  // Serial transmitter: start bit at the next rollover of the divide-by-16
  // counter after the write to SBUF, TI at the start of the stop bit
  if(sbuf_tx)tx_req<=1'b1;
  if(btick)bdiv<=!bdiv;
  if(tick16)begin
   tx_div<=tx_div+4'd1;
   if(tx_div==4'd15)begin
    if(tx_cnt==4'd0)begin
     if(tx_req&&sm1)begin txd<=1'b0;tx_cnt<=sm0 ? 4'd10:4'd9;tx_req<=1'b0;end
    end else if(tx_cnt==4'd1)begin txd<=1'b1;ti<=1'b1;tx_cnt<=4'd0;end
    else if(tx_cnt==4'd2&&sm0)begin txd<=tb8;tx_cnt<=4'd1;end
    else begin tx_ev<=1'b1;tx_cnt<=tx_cnt-4'd1;end
   end
   // Receiver: a 1-to-0 transition restarts its divide-by-16 counter; each
   // bit is the majority of three samples in the middle of the bit time
   rx_prev<=rxn;
   if(rx_cnt==4'd0)begin
    if(ren&&sm1&&rx_prev&&!rxn)begin rx_div<=4'd0;rx_cnt<=sm0 ? 4'd10:4'd9;rx_first<=1'b1;end
   end else begin
    rx_div<=rx_div+4'd1;
    if(rx_div==4'd6)s7<=rxn;
    if(rx_div==4'd7)s8<=rxn;
    if(rx_div==4'd8)begin
     if(rx_first)begin rx_first<=1'b0;if(rxmaj)rx_cnt<=4'd0;end
     else begin
      rx_cnt<=rx_cnt-4'd1;
      if(rx_cnt==4'd2&&sm0)rb8v<=rxmaj;
      else begin
       rx_bit<=rxmaj;rx_ev<=1'b1;rx_last<=rx_cnt==4'd1;
       if(rx_cnt==4'd1&&!sm0)rb8v<=rxmaj;
      end
     end
    end
   end
  end
  if(strobe==TXBIT)begin txd<=t[0];tx_ev<=1'b0;end
  if(act&&u_cs==5'd20)rx_ev<=1'b0;
  if(strobe==RXWR)begin ri<=1'b1;rb8<=rb8v;end
  if(we&&a_scon){sm0,sm1,sm2,ren,tb8,rb8,ti,ri}<=sum;

  if(reset)begin
   pc<=16'h0000;ir<=8'h00;armed<=1'b0;cyc<=2'd0;lp<=1'b0;rd_bus<=1'b0;wr_bus<=1'b0;snap<=5'd0;
   p0<=8'hFF;p1<=8'hFF;p2<=8'hFF;p3<=8'hFF;isv_hi<=1'b0;isv_lo<=1'b0;ovf0p<=1'b0;ovf1p<=1'b0;
   i0s<=1'b1;i1s<=1'b1;t0s<=1'b1;t0p<=1'b1;t1s<=1'b1;t1p<=1'b1;
   bdiv<=1'b0;tx_req<=1'b0;tx_ev<=1'b0;txd<=1'b1;tx_div<=4'd0;tx_cnt<=4'd0;
   rx_prev<=1'b1;rx_first<=1'b0;rx_ev<=1'b0;rx_div<=4'd0;rx_cnt<=4'd0;
  end
 end

 assign rom_addr=pc;
 assign p0_o=p0,p1_o=p1,p2_o=p2;
 assign p3_o={p3[7]&&!rd_bus,p3[6]&&!wr_bus,p3[5:2],p3[1]&&txd,p3[0]};
 assign bus_addr={xh,ad[7:0]},bus_wdata=t,bus_rd=rd_bus,bus_wr=wr_bus;
endmodule
`default_nettype wire
