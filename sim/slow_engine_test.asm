; SPDX-License-Identifier: GPL-3.0-or-later
; Copyright (c) 2026 rtzor (Palimbit). See LICENSE.
; Self-check of palim_slow_engine and slow_asm.py: STEP counts the checks,
; DONE is 55h after the last one and EEh after a wrong one.
.constants 0x000, 0x05f
.volatile 0x140, 0x17f
.equ DONE 0x140
.equ OUTSIDE 0x141   ; written by the bench
.at 0x60
.var STEP
.var V
.var W
.var N
.var B 4
.data 0x2f0, 9, 8, 7, 6
.data 0x3f1, 0x5a

 ld a,#0
 st STEP
; Arithmetic, Z and C.
 ld a,#200
 add a,#100
 jnc bad
 cmp #44
 jnz bad
 sub a,#45
 jc bad
 cmp #0xff
 jnz bad
 neg a,#1
 cmp #0xff
 jnz bad
 not a,#0x0f
 cmp #0xf0
 jnz bad
 inc a,#0xff
 jnz bad
 jnc bad
 dec a,#0
 jz bad
 jc bad
 inc STEP
; Logic, the operand as destination, flags only.
 ld a,#0x3c
 st V
 ld a,#0x0f
 and m,V
 ld a,#0x0c
 cmp V
 jnz bad
 ld a,#0x30
 or m,V
 ld a,#0xff
 xor m,V
 ld a,V
 cmp #0xc3
 jnz bad
 ld a,#0x3c
 and f,V
 jnz bad
 or a,V
 cmp #0xff
 jnz bad
 tst V
 jz bad
 ld a,#0x80           ; Z looks at every bit
 and f,#0xc0
 jz bad
 ld a,#0
 chk V
 jz bad
 cmp #0
 jnz bad
 ld a,#5
 add m,V
 ld a,V
 cmp #0xc8
 jnz bad
 inc STEP
; Compare: C with A not below.
 ld a,#7
 cmp #8
 jc bad
 cmp #7
 jnc bad
 jnz bad
 cmp #6
 jnc bad
 jz bad
 inc STEP
; Indexed operands in the four pages, X from the ALU.
 ld a,#B
 st N
 inc x,N
 ld a,#0x77
 st [0,x]
 ld a,B+1
 cmp #0x77
 jnz bad
 ld x,#0xf2
 ld a,[2,x]
 cmp #7
 jnz bad
 ld a,#0xf0
 add x,#1
 ld a,[3,x]
 cmp #0x5a
 jnz bad
 inc [2,x]
 ld a,[2,x]
 cmp #9
 jnz bad
 inc STEP
; Calls, a loop, jumps through X, flags and the choice input.
 ld a,#0
 st W
 ld a,#5
 st N
loop:
 call add_n
 dec N
 jnz loop
 ld a,W
 cmp #15
 jnz bad
 ld x,#<target_2
 jx target_1,target_2
back:
 cmp #22
 jnz bad
 jnf 3,bad            ; the bench gives flags 0101...: 3 set, 4 clear
 jf 4,bad
 jnf 13,bad
 ld x,#2
 jnf 15,bad           ; choice 04h
 ld x,#3
 jf 15,bad
 inc STEP
; A byte from outside is read each time.
 ld a,#1
 st OUTSIDE
wait:
 ld a,OUTSIDE
 cmp #0xa5
 jnz wait
; Equal ends of code, for --fold.
 ld a,#1
 call twin_a
 ld a,W
 cmp #3
 jnz bad
 ld a,#2
 call twin_b
 ld a,W
 cmp #4
 jnz bad
 call middle
 cmp #9
 jnz bad
 inc STEP
 ld a,#0x55
 st DONE
stop:
 jmp stop
bad:
 ld a,#0xee
 st DONE
 jmp stop
add_n:
 ld a,N
 add m,W
 ret
twin_a:
 inc a,#1
 st W
 inc W
 ld a,W
 ret
twin_b:
 ld a,#3
 st W
 inc W
 ld a,W
 ret
middle:               ; the jump goes to the last word, not to the equal end
 ld a,#9
 cmp #9
 jz middle_end
 ld a,W
middle_end:
 ret
.page 4
target_1:
 jmp back_1
target_2:
 jmp back_2
back_1:
 ld a,#11
 jmp back
back_2:
 ld a,#22
 jmp back
