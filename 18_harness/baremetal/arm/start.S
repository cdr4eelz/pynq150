/* start.S - reset entry for the JTAG-loaded app (xsct `dow` sets PC to _vector_table) and a tiny exception
   table. Caches/MMU are off after rst -system; we enable the I-cache only (MMU off is fine for it). */
    .syntax unified
    .arm
    .section .vectors, "ax"
    .global _vector_table
_vector_table:
    b   _reset          @ 0x00 reset
    b   _exc_undef      @ 0x04
    b   _exc_svc        @ 0x08
    b   _exc_pabt       @ 0x0c
    b   _exc_dabt       @ 0x10
    b   _exc_dabt       @ 0x14 (reserved)
    b   _exc_irq        @ 0x18
    b   _exc_fiq        @ 0x1c
_exc_undef: mov r0, #1
            b   _exc
_exc_svc:   mov r0, #2
            b   _exc
_exc_pabt:  mov r0, #3
            b   _exc
_exc_dabt:  mov r0, #4
            b   _exc
_exc_irq:   mov r0, #5
            b   _exc
_exc_fiq:   mov r0, #6
_exc:       mov r1, lr
            ldr sp, =__stack_top
            bl  exception_report     @ never returns
1:          wfe
            b   1b

    .text
_reset:
    cpsid if, #0x13                  @ SVC, IRQ/FIQ masked
    ldr   r0, =_vector_table
    mcr   p15, 0, r0, c12, c0, 0     @ VBAR -> our table
    mov   r0, #0
    mcr   p15, 0, r0, c7, c5, 0      @ ICIALLU
    mcr   p15, 0, r0, c7, c5, 6      @ BPIALL
    dsb
    isb
    mrc   p15, 0, r0, c1, c0, 0
    orr   r0, r0, #(1 << 12)         @ SCTLR.I
    orr   r0, r0, #(1 << 11)         @ SCTLR.Z  (branch prediction)
    bic   r0, r0, #(1 << 13)         @ V=0: vectors at VBAR
    mcr   p15, 0, r0, c1, c0, 0
    isb
    ldr   sp, =__stack_top
    ldr   r0, =__bss_start
    ldr   r1, =__bss_end
    mov   r2, #0
1:  cmp   r0, r1
    strlo r2, [r0], #4
    blo   1b
    bl    main
2:  wfe
    b     2b
