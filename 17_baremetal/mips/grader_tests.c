/* grader_tests.c - MIPS-side test image for the 17_baremetal ARM autograder prototype.
 *
 * Runs on the cs150 MIPS150 (mips1, no mul/div, big endian) on the PL.  The ARM loads this image into
 * DDR (CPU 0x10200000), writes the test index into the mailbox, releases the PL reset, and a host kick
 * ("jal 10200000" at the gios prompt, Pmod UART) enters _start().  _start() reads the test index,
 * runs it, dumps the perf counters into the mailbox and posts STATUS=2 last, so the ARM can
 * poll DDR (no PL register path from the ARM exists in the 15 bitstream: no M_AXI_GP0).
 *
 * Mailbox, CPU view (word index from entry+0x10000):
 *   0 CMD      ARM -> MIPS: test index
 *   1 STATUS   0 idle, 1 running (posted at entry), 2 done (posted last)
 *   2 RESULT   0x600D0000|idx pass code, 0xBAD00000|idx|detail fail code
 *   3 CHECK    checksum the test computed
 *   4 CYC      MIPS cycle counter (0x80000010) delta over the test body
 *   5 INST     MIPS instruction counter (0x80000014) delta
 *   6 PCTRL    PERF_CTRL readback after the freeze (bit1 = enable, expect 0)
 *   7 MAGIC    0x600DF00D, written just before STATUS=2
 *   8..39      perf counters 0..31 (PERF_SEL/PERF_DATA)
 *   48, 49     smoke test: two extra stores through the D$
 * No division, no multiplication, no string literals, no globals: the whole image is one text section.
 */
typedef unsigned int u32;
#define R(a)      (*(volatile u32 *)(a))
/* Per-run region, from the entry address the ARM tells the host to `jal`:
 *   entry+0x00000 code   entry+0x10000 mailbox   entry+0x20000 BUF_A (64 KiB)   entry+0x30000 BUF_B (64 KiB)
 * The MIPS caches keep their contents across a PL reset (tag BRAM is not cleared by rst), so every run
 * uses fresh, never-touched lines; the ARM picks a new region per run and the code finds its own base. */
#define MB_OFF    0x10000u
#define BUFA_OFF  0x20000u
#define BUFB_OFF  0x30000u
#define NWORDS    16384u
#define CNT_CYC   0x80000010u
#define CNT_INST  0x80000014u
#define HALTVAL   0x80000084u
#define PCTRL     0x800000C0u
#define PSEL      0x800000C4u
#define PDATA     0x800000C8u

static inline u32 xs(u32 x) { x ^= x << 13; x ^= x >> 17; x ^= x << 5; return x; }
static inline u32 rol1(u32 x) { return (x << 1) | (x >> 31); }

enum { T_SMOKE = 0, T_MEMWALK = 1, T_HANG = 2 };

/* gios runs `jal ADDR` as `jalr v0`, so v0 holds the entry address on entry. The one-instruction stub
   passes it as the argument and falls through into grader_main (the next function in .text), so the
   image has no absolute jump and works at any address the ARM loads it to. */
__asm__(".section .text.start,\"ax\"\n.set noreorder\n.globl _start\n_start:\n"
        "  move $4,$2\n"
        ".set reorder\n.text\n");

__attribute__((noinline))
void grader_main(u32 entry)
{
    volatile u32 *m = (volatile u32 *)(entry + MB_OFF);
    u32 cmd = m[0];
    u32 res = 0x600D0000u | cmd, chk = 0;
    m[1] = 1;                                   /* running */
    if (cmd == T_HANG) { for (;;) ; }

    R(PCTRL) = 7;                               /* clear + enable + freeze-on-halt */
    u32 c0 = R(CNT_CYC), i0 = R(CNT_INST);

    if (cmd == T_SMOKE) {
        u32 s = 0, i;
        for (i = 1; i <= 100; i++) s += i;      /* 5050 */
        chk = s ^ 0x1234u;                      /* 5050 ^ 0x1234 = 0x0000 0x...   ARM checks */
        m[48] = 0xA5A55A5Au; m[49] = chk;       /* two more stores through the D$ */
    } else if (cmd == T_MEMWALK) {
        volatile u32 *a = (volatile u32 *)(entry + BUFA_OFF), *b = (volatile u32 *)(entry + BUFB_OFF);
        u32 i, x = 0x2545F491u;
        for (i = 0; i < NWORDS; i++) { x = xs(x); a[i] = x; }
        x = 0x2545F491u;
        for (i = 0; i < NWORDS; i++) {          /* read back and verify, fold into a checksum */
            x = xs(x);
            u32 v = a[i];
            if (v != x) { res = 0xBAD00000u | cmd | (i << 4 & 0xFFF0u); break; }
            chk = rol1(chk) ^ v;
        }
        for (i = 0; i < NWORDS; i++) b[i] = a[i];
    } else {
        res = 0xBAD0FFFFu;                      /* unknown test index */
    }

    u32 c1 = R(CNT_CYC), i1 = R(CNT_INST);
    R(HALTVAL) = res;                           /* freezes the perf counters (foh) */
    m[6] = R(PCTRL);
    u32 k;
    for (k = 0; k < 32; k++) {
        R(PSEL) = k;
        __asm__ __volatile__("nop; nop; nop; nop; nop; nop");
        m[8 + k] = R(PDATA);
    }
    m[2] = res; m[3] = chk; m[4] = c1 - c0; m[5] = i1 - i0;
    m[7] = 0x600DF00Du;
    m[1] = 2;                                   /* done: last */
}
