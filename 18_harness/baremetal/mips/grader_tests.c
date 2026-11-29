/* grader_tests.c - MIPS-side test image for the 18_harness ARM autograder (from 17_baremetal).
 *
 * Runs on the cs150 MIPS150 (mips1, no mul/div, big endian) on the PL. The ARM loads this image into DDR
 * at the FIXED region 0x10200000 (the same region every run), writes the test index into the DDR mailbox
 * AND into harness A2M[0], then writes the harness RESET.START register with the entry address: the
 * harness holds the CPU, drains + invalidates the I$/D$ tags, sets the CPU boot vector and releases it.
 * No gios and no host `jal` kick are involved.
 *
 * The CMD is read from the DDR mailbox (a cacheable line the previous run also read): if the cache was
 * not invalidated, the stale previous CMD comes back. The test compares it with A2M[0] (MMIO, never
 * cached) and reports 0xBADC0000 | ddr_cmd << 4 | a2m_cmd when they differ.
 *
 * DDR mailbox, CPU view (word index from 0x10210000), as in 17:
 *   0 CMD  1 STATUS (1 running, 2 done, last)  2 RESULT  3 CHECK  4 CYC  5 INST  6 PCTRL  7 MAGIC
 *   8..39 perf counters 0..31, 48/49 smoke extra stores
 * Harness MAILBOX M2A (MMIO 0x800000B0..BC): [0] CMD seen, [1] STATUS, [2] RESULT, [3] CHECK (STATUS last).
 */
typedef unsigned int u32;
#define R(a)      (*(volatile u32 *)(a))
/* Region (fixed, reused every run): +0x00000 code  +0x10000 mailbox  +0x20000 BUF_A  +0x30000 BUF_B (64 KiB each),
 * stack below +0xF000. */
#define ENTRY     0x10200000u
#define A2M0      0x800000A0u
#define M2A0      0x800000B0u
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

/* Entered from the harness START (CPU reset with the boot vector = ENTRY): set sp, call grader_main(ENTRY),
   then spin (the ARM restarts gios with START 0x40000000 when the table is done). */
__asm__(".section .text.start,\"ax\"\n.set noreorder\n.globl _start\n_start:\n"
        "  lui  $29, 0x1020\n  ori  $29, $29, 0xF000\n"
        "  lui  $4, 0x1020\n"
        "  jal  grader_main\n  nop\n"
        "1: j 1b\n  nop\n"
        ".set reorder\n.text\n");

__attribute__((noinline))
void grader_main(u32 entry)
{
    volatile u32 *m = (volatile u32 *)(entry + MB_OFF);
    volatile u32 *h = (volatile u32 *)M2A0;
    u32 cmd = m[0], acmd = R(A2M0);
    u32 res = 0x600D0000u | cmd, chk = 0;
    h[0] = cmd; h[1] = 1;
    m[1] = 1;                                   /* running */
    if (cmd != acmd) {                          /* stale D$ line: report and stop */
        res = 0xBADC0000u | ((cmd & 0xFFu) << 4) | (acmd & 0xFu);
        m[2] = res; h[2] = res; m[7] = 0x600DF00Du; m[1] = 2; h[1] = 2;
        return;
    }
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
    h[2] = res; h[3] = chk;
    h[1] = 2;
}
