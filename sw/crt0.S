    .section .text.start
    .globl _start
_start:
    lui  sp, 0x20001        # top of the first 4 KB of data memory
    jal  ra, main
    ebreak                  # a0 = signature
