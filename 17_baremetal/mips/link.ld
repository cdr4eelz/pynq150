ENTRY(_start)
SECTIONS {
  . = 0x10200000;   /* link base only; the code is position independent (branches + jal-to-next), the ARM loads it at any region */
  .text : { *(.text.start) *(.text) *(.text.*) . = ALIGN(16); }
  /DISCARD/ : { *(.reginfo) *(.MIPS.abiflags) *(.gnu.attributes) *(.comment) *(.pdr) *(.data) *(.bss) *(.rodata*) *(.sdata*) *(.sbss*) *(.got*) }
}
