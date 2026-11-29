# hx_prog.S (18_harness, sim/tb_harness.v): "cmdecho" test program, linked at 0x10200000.
# Reads CMD from the DDR mailbox at 0x10210000 (cacheable: a stale D$ line shows up as the old CMD),
# writes {0x600D, CMD} to M2A[0], A2M[1] to M2A[2], then STATUS = 2 to M2A[1], then spins.
        .set noreorder
        .set noat
        .text
        .globl _start
_start:
        lui   $8, 0x1021          # t0 = DDR mailbox
        lw    $9, 0($8)           # t1 = CMD (cached)
        nop
        lui   $10, 0x600D         # (word 3: patched by the tb to test I$ invalidate)
        or    $10, $10, $9
        lui   $11, 0x8000         # MMIO
        lw    $13, 0xA4($11)      # A2M[1]
        nop
        sw    $10, 0xB0($11)      # M2A[0] = result
        sw    $13, 0xB8($11)      # M2A[2] = A2M[1]
        ori   $12, $0, 2
        sw    $12, 0xB4($11)      # M2A[1] = STATUS done
spin:   j     spin
        nop
