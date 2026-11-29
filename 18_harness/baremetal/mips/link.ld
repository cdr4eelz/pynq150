ENTRY(_start)
SECTIONS {
  . = 0x10200000;   /* 18: fixed load + entry address (harness START), reused every run */
  .text : { *(.text.start) *(.text) *(.text.*) . = ALIGN(16); }
  /DISCARD/ : { *(.reginfo) *(.MIPS.abiflags) *(.gnu.attributes) *(.comment) *(.pdr) *(.data) *(.bss) *(.rodata*) *(.sdata*) *(.sbss*) *(.got*) }
}
