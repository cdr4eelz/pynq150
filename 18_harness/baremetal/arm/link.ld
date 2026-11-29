/* Bare-metal Cortex-A9 core 0 app, loaded into PS DDR (initialised by ps7_init) at 0x00100000.
   DDR 0x00000000..0x0FFFFFFF is ARM-private here; the PL/MIPS window is 0x10000000..0x1FFFFFFF.
   0x00F00000 holds the log/status block that run_baremetal.tcl reads over JTAG. */
ENTRY(_vector_table)
MEMORY { DDR : ORIGIN = 0x00100000, LENGTH = 0x00200000 }
SECTIONS {
  .text : ALIGN(32) { KEEP(*(.vectors)) *(.text .text.*) *(.rodata .rodata.*) } > DDR
  .data : { *(.data .data.*) } > DDR
  .bss  (NOLOAD) : { __bss_start = .; *(.bss .bss.*) *(COMMON) . = ALIGN(8); __bss_end = .; } > DDR
  . = ALIGN(16);
  . = . + 0x10000;
  __stack_top = .;
}
