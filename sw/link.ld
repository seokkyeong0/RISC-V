/* Code runs from instruction memory (0x0, 16 KB). The data port cannot read it
   and nothing loads or clears SRAM, so constants and globals are rejected. */
ENTRY(_start)
SECTIONS
{
    . = 0x0;
    .text : { *(.text.start) *(.text*) }
    .rodata : { *(.rodata*) *(.srodata*) }
    .data : { *(.data*) *(.sdata*) *(.sbss*) *(.bss*) *(COMMON) }
    /DISCARD/ : { *(.comment) *(.note*) *(.riscv.attributes) *(.eh_frame*) }
}
ASSERT(SIZEOF(.text) <= 0x4000, "program does not fit in 16 KB")
ASSERT(SIZEOF(.rodata) == 0, "constants in .rodata are not readable by the core")
ASSERT(SIZEOF(.data) == 0, "global variables are not initialised on this SoC")
