/* main.c - 17_baremetal: bare-metal Cortex-A9 (PS7 core 0) command shell + autograder prototype for the
 * pynq150 PL (15_hp2_split / 16_wr_bursts bitstreams: MIPS150 + caches + GPU + HDMI, no M_AXI_GP0).
 *
 * Console: PS UART0 (MIO14/15 -> the PYNQ-Z2 onboard FT2232 USB-UART, 115200 8N1), separate from the PL
 * Pmod UART that the MIPS/gios uses. Everything printed is also appended to a log buffer in DDR
 * (LOG_BASE) so run_baremetal.tcl can read it over JTAG without a serial port.
 *
 * What the ARM can and cannot do with this bitstream (see README.md):
 *   can:    hold/release the PL reset (SLCR FPGA_RST_CTRL), write DDR the MIPS uses (HP0 side is the same
 *           DDR), read results the MIPS posts in DDR (mailbox + perf counter dump), checksum buffers.
 *   cannot: reach PL registers (no GP master) or type into the PL UART, so the MIPS entry needs a host
 *           "jal 10200000" at the gios prompt (kick.py). A later shell adds GP0 + a UART-inject register.
 */
#include <stdint.h>
#include "mips_image.h"              /* generated: mips_image[], MIPS_IMAGE_WORDS */

#define RD(a)       (*(volatile uint32_t *)(uintptr_t)(a))
#define WR(a, v)    (*(volatile uint32_t *)(uintptr_t)(a) = (v))

/* ---- PS peripherals ---- */
#define UART0       0xE0000000u
#define SLCR        0xF8000000u
#define SLCR_LOCK   (SLCR + 0x004)
#define SLCR_UNLOCK (SLCR + 0x008)
#define FPGA_RST    (SLCR + 0x240)
#define ARM_PLL     (SLCR + 0x100)
#define ARM_CLK     (SLCR + 0x120)
#define GT_LO       0xF8F00200u
#define GT_HI       0xF8F00204u
#define GT_CTRL     0xF8F00208u

/* ---- ARM <-> JTAG host log/status block (ARM-private DDR) ---- */
#define LOG_BASE    0x00F00000u
#define LOG_CAP     0xF000u
#define LOG_MAGIC   0x41524D47u      /* 'ARMG' */
#define AUTORUN_KEY 0xA0702010u      /* host writes this to LOG_BASE+0x14 before `con` to run `grade` at boot */

/* ---- MIPS side (CPU address view) ---- */
/* Each run gets a fresh 256 KiB region: the MIPS I$/D$ keep their contents across a PL reset (the tag RAM is
 * not cleared by rst), so reusing an address can hand the next test the previous run's lines. Layout from the
 * entry address g_base (the address the host `jal`s): +0 code, +0x10000 mailbox, +0x20000 BUF_A, +0x30000 BUF_B.
 * Regions sit in 0x10200000..0x103FFFFF, between display frame 0 (pixels end at 0x101D4C00) and frame 1. */
#define REGION_BASE 0x10200000u
#define REGION_SIZE 0x00040000u
#define NREGIONS    8u
#define MBOX        (g_base + 0x10000u)
#define BUF_A       (g_base + 0x20000u)
#define BUF_B       (g_base + 0x30000u)
#define NWORDS      16384u
#define PERF_ID     0x16FE0001u      /* 16_wr_bursts perf_counters ID (15_hp2_split was 0x15FE0001); the grader rejects a mismatched bitstream */
#define MIPS_HZ     50000000u

static uint32_t gt_hz;
static uint32_t g_base = REGION_BASE;       /* current run region (MIPS entry address) */
static uint32_t g_runs;                      /* regions used since the PL bitstream was loaded */
static uint32_t last_ctr[32];
static uint32_t last_mbox[8];
static int      have_ctr;

/* ===================== output ===================== */
static uint32_t log_len;
static void log_put(char c)
{
    if (log_len < LOG_CAP) {
        *(volatile uint8_t *)(uintptr_t)(LOG_BASE + 0x40 + log_len) = (uint8_t)c;
        log_len++;
        WR(LOG_BASE + 0x10, log_len);
    }
}
static void putc_(char c)
{
    if (c == '\n') { while (RD(UART0 + 0x2C) & 0x10) ; WR(UART0 + 0x30, '\r'); }
    while (RD(UART0 + 0x2C) & 0x10) ;           /* TXFULL */
    WR(UART0 + 0x30, (uint32_t)c);
    log_put(c);
}
static void puts_(const char *s) { while (*s) putc_(*s++); }
static void puthex(uint32_t v, int digits)
{
    for (int i = digits - 1; i >= 0; i--) putc_("0123456789abcdef"[(v >> (4 * i)) & 0xF]);
}
static void putdec(uint64_t v)
{
    char b[24]; int n = 0;
    if (!v) { putc_('0'); return; }
    while (v) { b[n++] = (char)('0' + (uint32_t)(v % 10)); v /= 10; }
    while (n) putc_(b[--n]);
}
static void putfix(uint64_t num, uint64_t den, int dec)   /* num/den with `dec` decimals */
{
    if (!den) { puts_("n/a"); return; }
    uint64_t sc = 1; for (int i = 0; i < dec; i++) sc *= 10;
    uint64_t q = (num * sc) / den;
    putdec(q / sc); putc_('.');
    uint64_t f = q % sc; uint64_t d = sc / 10;
    while (d) { putc_((char)('0' + (uint32_t)((f / d) % 10))); d /= 10; }
}

/* ===================== UART0 + timer ===================== */
static void uart_init(void)
{
    WR(UART0 + 0x00, 0x03);          /* reset TX/RX */
    WR(UART0 + 0x04, 0x20);          /* 8N1, normal */
    WR(UART0 + 0x18, 124);           /* UART_REF_CLK 100 MHz: 100e6 / (124 * 7) = 115207 */
    WR(UART0 + 0x34, 6);
    WR(UART0 + 0x00, 0x14);          /* TXEN | RXEN */
}
static int uart_rx_ready(void) { return !(RD(UART0 + 0x2C) & 0x02); }
static int uart_getc(void) { return uart_rx_ready() ? (int)(RD(UART0 + 0x30) & 0xFF) : -1; }

static uint64_t gt_now(void)
{
    uint32_t hi, lo, hi2;
    do { hi = RD(GT_HI); lo = RD(GT_LO); hi2 = RD(GT_HI); } while (hi != hi2);
    return ((uint64_t)hi << 32) | lo;
}
static void timer_init(void)
{
    uint32_t fdiv = (RD(ARM_PLL) >> 12) & 0x7F, div = (RD(ARM_CLK) >> 8) & 0x3F;
    uint32_t cpu_khz = div ? (50000u * fdiv) / div : 650000u;     /* PS_CLK 50 MHz on the PYNQ-Z2 */
    gt_hz = cpu_khz * 1000u / 2;                                   /* global timer = CPU_3x2x = cpu/2 */
    WR(GT_CTRL, 0); WR(GT_LO, 0); WR(GT_HI, 0); WR(GT_CTRL, 1);
}
static void delay_us(uint32_t us)
{
    uint64_t end = gt_now() + (uint64_t)gt_hz / 1000000u * us;
    while (gt_now() < end) ;
}

/* ===================== harness: feature table + driver table =====================
 * Follows course/harness.md. The ARM talks to the fabric only through features found in a discovery table
 * (type, version, base, size). The core below enumerates the table and binds each entry to a driver by
 * TYPE; unknown types are listed and ignored; a driver binds when the feature's MAJOR version matches
 * (extra minor versions only add registers). New feature = new driver_table[] row, no change to the shell.
 *
 * The 15_hp2_split bitstream has no harness RTL (no GP0). Until it does, harness_enumerate() builds a
 * VIRTUAL table whose features are served by "legacy" backends that use only what exists today: the SLCR
 * for PL reset, the DDR mailbox + counter dump the MIPS test image posts, and plain DDR writes for the
 * loader. Build with -DHARNESS_HW=1 (and HARNESS_BASE) to read a real table over M_AXI_GP0 instead;
 * the drivers' hw_* backends below are the register-level versions and are untested without RTL. */
#define HARNESS_MAGIC   0x48524E53u          /* 'HRNS' */
#define HARNESS_BASE    0x40000000u          /* proposed M_AXI_GP0 window; NEVER read without the RTL: no timeout, ARM hangs */
#define HARNESS_MAXFEAT 16
enum { FT_RESET = 1, FT_PERF = 2, FT_MAILBOX = 3, FT_MEMLOAD = 4 };
#define VER(maj, min)   (((uint32_t)(maj) << 16) | (min))

struct feature { uint32_t type, version, base, size; };

struct reset_ops   { void (*hold)(void); void (*release)(void); int (*held)(void); };
struct perf_ops    { int (*snapshot)(uint32_t out[32]); };
struct mailbox_ops { uint32_t (*rd)(uint32_t i); void (*wr)(uint32_t i, uint32_t v); void (*clear)(uint32_t cmd); };
struct memload_ops { int (*load)(uint32_t cpu_addr, const uint32_t *w, uint32_t n); uint32_t (*rd)(uint32_t cpu_addr); };

struct driver {
    uint32_t type; const char *name; uint16_t major;
    const void *ops;                         /* typed by `type` */
};
struct bound { struct feature f; const struct driver *drv; };
static struct bound hz[HARNESS_MAXFEAT];
static unsigned     hz_n;
static int          hz_virtual;

/* ---- legacy backends (no harness RTL): everything through SLCR + DDR ---- */
static void leg_reset_hold(void)    { WR(SLCR_UNLOCK, 0xDF0D); WR(FPGA_RST, 0xF); WR(SLCR_LOCK, 0x767B); }
static void leg_reset_release(void) { WR(SLCR_UNLOCK, 0xDF0D); WR(FPGA_RST, 0x0); WR(SLCR_LOCK, 0x767B); }
static int  leg_reset_held(void)    { return (RD(FPGA_RST) & 0x3) != 0; }

/* cs150 caches/RC and the ARM disagree on word order inside each 16-byte beat: CPU word at A is at ARM
   offset (A & ~0xF) | (0xC - (A & 0xC)). Physical = 0x10000000 | (A & 0x0FFFFFFF). */
static uintptr_t cpu2arm(uint32_t a)
{
    uint32_t p = 0x10000000u | (a & 0x0FFFFFFFu);
    return (uintptr_t)((p & ~0xFu) | (0xCu - (p & 0xCu)));
}
static uint32_t leg_mem_rd(uint32_t a)             { return *(volatile uint32_t *)cpu2arm(a); }
static void     leg_mem_wr(uint32_t a, uint32_t v) { *(volatile uint32_t *)cpu2arm(a) = v; }
static int leg_mem_load(uint32_t cpu_addr, const uint32_t *w, uint32_t n)
{
    for (uint32_t i = 0; i < n; i++) leg_mem_wr(cpu_addr + 4 * i, w[i]);
    for (uint32_t i = 0; i < n; i++) if (leg_mem_rd(cpu_addr + 4 * i) != w[i]) return -1;
    return 0;
}
static uint32_t leg_mbox_rd(uint32_t i)             { return leg_mem_rd(MBOX + 4 * i); }
static void     leg_mbox_wr(uint32_t i, uint32_t v) { leg_mem_wr(MBOX + 4 * i, v); }
static void     leg_mbox_clear(uint32_t cmd)
{
    for (uint32_t i = 0; i < 0x400 / 4; i++) leg_mem_wr(MBOX + 4 * i, 0);
    leg_mem_wr(MBOX, cmd);
}
static int leg_perf_snapshot(uint32_t out[32])       /* the MIPS test epilogue dumped them at mailbox words 8..39 */
{
    for (int i = 0; i < 32; i++) out[i] = leg_mem_rd(MBOX + 32 + 4 * i);
    return 0;
}

/* ---- hw backends: register layouts proposed in course/harness.md (untested, no RTL yet) ----
 * RESET   +0x00 CTRL  bit0 student-region reset (1 = held), +0x04 STATUS  bit0 held, bit1 adapter ready, bit2 sticky AXI err
 * PERF    +0x00 CTRL  (same bits as MMIO 0x800000C0), +0x04 SEL, +0x08 DATA
 * MAILBOX +0x00.. words 0..7 as in mips/grader_tests.c, +0x80 CLEAR (write 1)
 * MEMLOAD +0x00 ADDR (CPU address), +0x04 DATA (write: store word at ADDR, ADDR += 4), +0x08 RDATA (read)  (word order handled in RTL) */
static uint32_t hw_base(const struct feature *f);
static const struct feature *hw_f[8];
#define HWR(t, off)    RD(hw_base(hw_f[t]) + (off))
#define HWW(t, off, v) WR(hw_base(hw_f[t]) + (off), (v))
static uint32_t hw_base(const struct feature *f) { return HARNESS_BASE + f->base; }
static void hw_reset_hold(void)    { HWW(FT_RESET, 0, 1); }
static void hw_reset_release(void) { HWW(FT_RESET, 0, 0); }
static int  hw_reset_held(void)    { return HWR(FT_RESET, 4) & 1; }
static int hw_perf_snapshot(uint32_t out[32])
{
    for (uint32_t i = 0; i < 32; i++) { HWW(FT_PERF, 4, i); delay_us(1); out[i] = HWR(FT_PERF, 8); }
    return 0;
}
static uint32_t hw_mbox_rd(uint32_t i)             { return HWR(FT_MAILBOX, 4 * i); }
static void     hw_mbox_wr(uint32_t i, uint32_t v) { HWW(FT_MAILBOX, 4 * i, v); }
static void     hw_mbox_clear(uint32_t cmd)        { HWW(FT_MAILBOX, 0x80, 1); HWW(FT_MAILBOX, 0, cmd); }
static uint32_t hw_mem_rd(uint32_t a)              { HWW(FT_MEMLOAD, 0, a); return HWR(FT_MEMLOAD, 8); }
static int hw_mem_load(uint32_t a, const uint32_t *w, uint32_t n)
{
    HWW(FT_MEMLOAD, 0, a);
    for (uint32_t i = 0; i < n; i++) HWW(FT_MEMLOAD, 4, w[i]);
    for (uint32_t i = 0; i < n; i++) if (hw_mem_rd(a + 4 * i) != w[i]) return -1;
    return 0;
}

/* ---- driver table: one row per feature TYPE the console understands ---- */
static const struct reset_ops   reset_leg   = { leg_reset_hold, leg_reset_release, leg_reset_held };
static const struct reset_ops   reset_hw __attribute__((unused))    = { hw_reset_hold,  hw_reset_release,  hw_reset_held };
static const struct perf_ops    perf_leg    = { leg_perf_snapshot };
static const struct perf_ops    perf_hw __attribute__((unused))     = { hw_perf_snapshot };
static const struct mailbox_ops mbox_leg    = { leg_mbox_rd, leg_mbox_wr, leg_mbox_clear };
static const struct mailbox_ops mbox_hw __attribute__((unused))     = { hw_mbox_rd,  hw_mbox_wr,  hw_mbox_clear };
static const struct memload_ops mem_leg     = { leg_mem_load, leg_mem_rd };
static const struct memload_ops mem_hw __attribute__((unused))      = { hw_mem_load,  hw_mem_rd };
#if HARNESS_HW
#define OPS(n) &n##_hw
#else
#define OPS(n) &n##_leg
#endif
static const struct driver driver_table[] = {
    { FT_RESET,   "reset",   1, OPS(reset) },
    { FT_PERF,    "perf",    1, OPS(perf)  },
    { FT_MAILBOX, "mailbox", 1, OPS(mbox)  },
    { FT_MEMLOAD, "memload", 1, OPS(mem)   },
};
#define NDRIVERS (sizeof driver_table / sizeof driver_table[0])

static const struct driver *find_driver(const struct feature *f)
{
    for (unsigned i = 0; i < NDRIVERS; i++)
        if (driver_table[i].type == f->type && driver_table[i].major == (f->version >> 16)) return &driver_table[i];
    return 0;
}
static const void *feat_ops(uint32_t type)
{
    for (unsigned i = 0; i < hz_n; i++) if (hz[i].f.type == type && hz[i].drv) return hz[i].drv->ops;
    return 0;
}

/* Build the table. Real harness: header at HARNESS_BASE = { MAGIC, ID, VERSION, NFEAT, TABLE_OFF, DESC_SIZE },
 * descriptors of DESC_SIZE bytes { type, version, base, size } at TABLE_OFF. A larger DESC_SIZE than we know
 * is fine (extra words skipped). */
static void harness_enumerate(void)
{
    hz_n = 0;
#if HARNESS_HW
    hz_virtual = 0;
    if (RD(HARNESS_BASE) != HARNESS_MAGIC) { puts_("harness: bad magic\n"); return; }
    uint32_t nf = RD(HARNESS_BASE + 0x0C), toff = RD(HARNESS_BASE + 0x10), dsz = RD(HARNESS_BASE + 0x14);
    if (dsz < 16) dsz = 16;
    for (uint32_t i = 0; i < nf && hz_n < HARNESS_MAXFEAT; i++) {
        uint32_t d = HARNESS_BASE + toff + i * dsz;
        struct feature f = { RD(d), RD(d + 4), RD(d + 8), RD(d + 12) };
        hz[hz_n].f = f; hz[hz_n].drv = find_driver(&f);
        if (f.type < 8) hw_f[f.type] = &hz[hz_n].f;
        hz_n++;
    }
#else
    static const struct feature v[] = {      /* virtual table: the same shape the RTL would publish */
        { FT_RESET,   VER(1, 0), 0x1000, 0x1000 }, { FT_PERF,    VER(1, 0), 0x2000, 0x1000 },
        { FT_MAILBOX, VER(1, 0), 0x3000, 0x1000 }, { FT_MEMLOAD, VER(1, 0), 0x4000, 0x1000 },
    };
    hz_virtual = 1;
    for (unsigned i = 0; i < sizeof v / sizeof v[0]; i++) { hz[hz_n].f = v[i]; hz[hz_n].drv = find_driver(&v[i]); hz_n++; }
#endif
}
static void harness_print(void)
{
    puts_(hz_virtual ? "harness: VIRTUAL table (no harness RTL in this bitstream; legacy backends: SLCR + DDR mailbox)\n"
                     : "harness: table read from the fabric at 0x"); if (!hz_virtual) { puthex(HARNESS_BASE, 8); putc_('\n'); }
    for (unsigned i = 0; i < hz_n; i++) {
        puts_("  ["); putdec(i); puts_("] type "); putdec(hz[i].f.type); puts_(" v"); putdec(hz[i].f.version >> 16); putc_('.');
        putdec(hz[i].f.version & 0xFFFF); puts_(" base 0x"); puthex(hz[i].f.base, 5); puts_(" size 0x"); puthex(hz[i].f.size, 4);
        puts_(hz[i].drv ? "  driver: " : "  no driver, ignored"); if (hz[i].drv) puts_(hz[i].drv->name);
        putc_('\n');
    }
}
/* feature accessors used by the shell and the grader (the only way they touch the fabric) */
static int harness_need(void)
{
    static const uint32_t need[] = { FT_RESET, FT_PERF, FT_MAILBOX, FT_MEMLOAD };
    for (unsigned i = 0; i < 4; i++) if (!feat_ops(need[i])) { puts_("harness: missing feature type "); putdec(need[i]); putc_('\n'); return -1; }
    return 0;
}
static void h_reset(int hold)
{
    const struct reset_ops *r = feat_ops(FT_RESET);
    if (hold) r->hold(); else r->release();
}
static int      h_in_reset(void)                  { return ((const struct reset_ops *)feat_ops(FT_RESET))->held(); }
static uint32_t h_mbox_rd(uint32_t i)             { return ((const struct mailbox_ops *)feat_ops(FT_MAILBOX))->rd(i); }
static void     h_mbox_clear(uint32_t cmd)        { ((const struct mailbox_ops *)feat_ops(FT_MAILBOX))->clear(cmd); }
static uint32_t h_mem_rd(uint32_t a)              { return ((const struct memload_ops *)feat_ops(FT_MEMLOAD))->rd(a); }
static int      h_mem_load(uint32_t a, const uint32_t *w, uint32_t n) { return ((const struct memload_ops *)feat_ops(FT_MEMLOAD))->load(a, w, n); }
static int      h_perf_snapshot(uint32_t o[32])   { return ((const struct perf_ops *)feat_ops(FT_PERF))->snapshot(o); }

/* ---- course-image loader hook ----
 * A course image reaches memory through h_mem_load(). Today the only source is the plaintext image linked
 * into this ELF. `loadenc` runs the same path through decrypt_hook(), a PLACEHOLDER (identity copy, no
 * crypto, no authentication) so the shell, header format and flow can be settled first. See
 * course/autograder.md "Encrypted course code loader".
 *   container: u32 magic 'CCE1' | u32 version | u32 load_addr | u32 nwords | u32 key_id | payload...  */
#define CCE_MAGIC 0x43434531u
static int decrypt_hook(uint32_t key_id, const uint32_t *in, uint32_t *out, uint32_t nwords)
{
    (void)key_id;                                /* TODO: unwrap key (eFuse/BBRAM or per-term key), AES-GCM */
    for (uint32_t i = 0; i < nwords; i++) out[i] = in[i];
    return 0;
}

/* stage: reset the PL, load image, set CMD, leave the PL in reset (release=0) or release it */
static int stage_test(uint32_t cmd, int encrypted, int release)
{
    static uint32_t tmp[MIPS_IMAGE_WORDS];
    if (g_runs >= NREGIONS) {
        puts_("all fresh regions used; the MIPS caches are stale across PL resets: re-run run_baremetal.tcl (reloads the PL)\n");
        return -3;
    }
    g_base = REGION_BASE + g_runs++ * REGION_SIZE;
    h_reset(1); delay_us(2000);
    const uint32_t *src = mips_image;
    if (encrypted) {
        if (decrypt_hook(0, mips_image, tmp, MIPS_IMAGE_WORDS)) { puts_("decrypt failed\n"); return -2; }
        src = tmp;
    }
    if (h_mem_load(g_base, src, MIPS_IMAGE_WORDS)) { puts_("image readback MISMATCH\n"); return -1; }
    h_mbox_clear(cmd);
    if (release) h_reset(0);
    return 0;
}

/* ===================== test table + scoring ===================== */
struct test { const char *name; uint32_t idx; int expect_timeout; uint32_t timeout_ms; };
static const struct test tests[] = {
    { "smoke   (ALU + MMIO + mailbox)",        0, 0, 5000 },
    { "memwalk (256 KiB fill/verify/copy)",    1, 0, 10000 },
    { "hang    (infinite loop: watchdog)",     2, 1, 3000 },
    { "smoke   (after hang: PL reset recovery)", 0, 0, 5000 },
};
#define NTESTS (sizeof tests / sizeof tests[0])
#define KICK_TIMEOUT_MS 90000u

static const char *CN[32] = { "CYC", "GPU_BUSY", "GPU_WREQ", "GPU_WR", "GPU_ST_PIXF", "GPU_ST_CPU", "GPU_ST_GATE",
    "GPU_RD", "PIXF_RD", "CPU_RD", "CPU_WR", "RC_BACKLOG", "RC_FFULL", "AXI_WR", "AXI_RD", "WR_OS_SUM", "RD_OS_SUM",
    "WR_OS_MAX", "RD_OS_MAX", "FRAMES", "FRAME_LAST", "FRAME_MAX", "VSYNC", "MISSED", "GBUSY_LAST", "GBUSY_MAX",
    "WR_OS_SUM_HI", "RD_OS_SUM_HI", "AW_BURSTS", "PF_OS_MAX", "UF_EVENTS", "ID" };

static void read_results(void)
{
    for (uint32_t i = 0; i < 8; i++) last_mbox[i] = h_mbox_rd(i);
    h_perf_snapshot(last_ctr);
    have_ctr = 1;
}
static void print_counters(int all)
{
    if (!have_ctr) { puts_("no results yet\n"); return; }
    for (int i = 0; i < 32; i++) {
        if (!all && !(i == 0 || i == 9 || i == 10 || i == 11 || i == 13 || i == 14 || i == 28 || i == 31)) continue;
        puts_("  "); puts_(CN[i]); puts_(" = 0x"); puthex(last_ctr[i], 8); puts_(" ("); putdec(last_ctr[i]); puts_(")\n");
    }
    uint64_t wsum = ((uint64_t)last_ctr[26] << 32) | last_ctr[15], rsum = ((uint64_t)last_ctr[27] << 32) | last_ctr[16];
    puts_("  MIPS cycles "); putdec(last_mbox[4]); puts_(", instrs "); putdec(last_mbox[5]);
    puts_(" => "); putfix((uint64_t)last_mbox[4] * 1000, MIPS_HZ, 3); puts_(" ms at 50 MHz\n");
    puts_("  HP0 wr lat "); putfix(wsum, last_ctr[13], 1); puts_(" clk, rd lat "); putfix(rsum, last_ctr[14], 1);
    puts_(" clk, wr "); putfix((uint64_t)last_ctr[13] * 32 * MIPS_HZ, (uint64_t)last_ctr[0] * 1000000, 2);
    puts_(" MB/s, rd "); putfix((uint64_t)last_ctr[14] * 32 * MIPS_HZ, (uint64_t)last_ctr[0] * 1000000, 2); puts_(" MB/s\n");
    puts_("  RC writes per HP0 write burst (AXI_WR / AW_BURSTS) "); putfix(last_ctr[13], last_ctr[28], 2); puts_("\n");
}

static uint32_t xs(uint32_t x) { x ^= x << 13; x ^= x >> 17; x ^= x << 5; return x; }
static uint32_t rol1(uint32_t x) { return (x << 1) | (x >> 31); }

/* functional check of what the MIPS left behind; returns number of failed checks */
static int check_results(uint32_t idx)
{
    int bad = 0;
    if (last_mbox[7] != 0x600DF00Du) { puts_("  FAIL: mailbox MAGIC 0x"); puthex(last_mbox[7], 8); puts_("\n"); bad++; }
    if (last_mbox[2] != (0x600D0000u | idx)) { puts_("  FAIL: RESULT 0x"); puthex(last_mbox[2], 8); puts_("\n"); bad++; }
    if (last_ctr[31] != PERF_ID) { puts_("  FAIL: perf ID 0x"); puthex(last_ctr[31], 8); puts_(" != 0x"); puthex(PERF_ID, 8); puts_(" (wrong bitstream)\n"); bad++; }
    if (last_mbox[6] & 2) { puts_("  FAIL: counters not frozen by the HALT write\n"); bad++; }
    if (!last_ctr[0]) { puts_("  FAIL: CYC counter is 0\n"); bad++; }
    if (idx == 0) {
        if (last_mbox[3] != 0x018Eu) { puts_("  FAIL: smoke checksum 0x"); puthex(last_mbox[3], 8); puts_("\n"); bad++; }
        if (h_mem_rd(MBOX + 0xC0) != 0xA5A55A5Au) { puts_("  FAIL: D$ store at MBOX+0xC0 did not reach DDR\n"); bad++; }
    } else if (idx == 1) {
        uint32_t x = 0x2545F491u, chk = 0, ea = 0, eb = 0;
        for (uint32_t i = 0; i < NWORDS; i++) {
            x = xs(x); chk = rol1(chk) ^ x;
            if (h_mem_rd(BUF_A + 4 * i) != x) { if (!ea++) { puts_("  FAIL: BUF_A["); putdec(i); puts_("]\n"); } }
            if (h_mem_rd(BUF_B + 4 * i) != x) { if (!eb++) { puts_("  FAIL: BUF_B["); putdec(i); puts_("]\n"); } }
        }
        if (last_mbox[3] != chk) { puts_("  FAIL: MIPS checksum 0x"); puthex(last_mbox[3], 8); puts_(" != ARM 0x"); puthex(chk, 8); puts_("\n"); bad++; }
        if (ea || eb) { puts_("  FAIL: DDR contents differ: A "); putdec(ea); puts_(" words, B "); putdec(eb); puts_(" words\n"); bad++; }
        else puts_("  ARM verified 2 x 65536 words in DDR and the checksum\n");
        if (last_ctr[13] < 1024) { puts_("  FAIL: AXI_WR suspiciously low\n"); bad++; }
    }
    return bad;
}

/* wait for STATUS: 0 = timeout */
static int wait_status(uint32_t want, uint32_t ms)
{
    uint64_t end = gt_now() + (uint64_t)gt_hz / 1000u * ms;
    while (gt_now() < end) {
        if (h_mbox_rd(1) >= want) return 1;
        delay_us(500);
        if (uart_rx_ready()) { int c = uart_getc(); if (c == 3) { puts_("^C\n"); return 0; } }
    }
    return 0;
}

/* run one table entry on a freshly reset PL. returns 1 pass, 0 fail */
static int run_test(unsigned t, int encrypted)
{
    const struct test *T = &tests[t];
    puts_("\n[test "); putdec(t); puts_("] "); puts_(T->name); puts_("\n");
    int r = stage_test(T->idx, encrypted, 1);
    if (r) { puts_("  FAIL: stage "); putdec((uint64_t)(-r)); puts_("\n"); return 0; }
    puts_("  PL released. READY: waiting for host kick, `jal "); puthex(g_base, 8); puts_("` at the gios prompt on the Pmod UART (kick.py)\n");
    if (!wait_status(1, KICK_TIMEOUT_MS)) { puts_("  FAIL: NO_KICK (MIPS never posted STATUS=1)\n"); h_reset(1); return 0; }
    puts_("  MIPS running\n");
    if (!wait_status(2, T->timeout_ms)) {
        if (T->expect_timeout) { puts_("  PASS: TIMEOUT after "); putdec(T->timeout_ms); puts_(" ms as expected, PL reset next\n"); return 1; }
        puts_("  FAIL: TIMEOUT (STATUS stayed 1 for "); putdec(T->timeout_ms); puts_(" ms)\n"); return 0;
    }
    if (T->expect_timeout) { puts_("  FAIL: the hang test completed?\n"); return 0; }
    delay_us(2000);                              /* let the last write-through stores drain to DDR */
    read_results();
    int bad = check_results(T->idx);
    print_counters(0);
    puts_(bad ? "  FAIL\n" : "  PASS\n");
    return !bad;
}

static void grade(int encrypted)
{
    int pass = 0;
    puts_("\n=== AUTOGRADER PROTOTYPE (perf ID 0x"); puthex(PERF_ID, 8); puts_(") ===\n");
    for (unsigned t = 0; t < NTESTS; t++) pass += run_test(t, encrypted);
    h_reset(1);
    puts_("\n=== SCORECARD "); putdec((uint64_t)pass); puts_("/"); putdec(NTESTS); puts_(pass == (int)NTESTS ? " ALL PASS" : " FAILED");
    puts_(" ===\nPL left in reset (use `reset release` to run it)\n");
    WR(LOG_BASE + 0x08, (uint32_t)pass); WR(LOG_BASE + 0x0C, (uint32_t)(NTESTS - (unsigned)pass));
    WR(LOG_BASE + 0x04, 1);
}

/* ===================== shell ===================== */
static int streq(const char *a, const char *b) { while (*a && *a == *b) { a++; b++; } return *a == *b; }
static int parse_u(const char *s, uint32_t *v)
{
    uint32_t r = 0; int base = 10, n = 0;
    if (s[0] == '0' && (s[1] == 'x' || s[1] == 'X')) { base = 16; s += 2; }
    for (; *s; s++, n++) {
        int d = (*s >= '0' && *s <= '9') ? *s - '0' : (*s >= 'a' && *s <= 'f') ? *s - 'a' + 10 : (*s >= 'A' && *s <= 'F') ? *s - 'A' + 10 : 99;
        if (d >= base) { if (base == 10 && n == 0) return -1; return -1; }
        r = r * (uint32_t)base + (uint32_t)d;
    }
    *v = r; return n ? 0 : -1;
}
static void help(void)
{
    puts_("commands:\n"
          "  help | info | harness  (feature table + bound drivers)\n"
          "  reset [hold|release]   assert / release the PL reset (FCLK_RESET)\n"
          "  load  [N]              reset PL, load the MIPS image, CMD=N (default 0), leave PL held\n"
          "  loadenc [N]            same through the ENCRYPTED-image hook (placeholder: identity, no crypto)\n"
          "  start                  release the PL (then kick with the `jal` address `mbox`/`info` shows)\n"
          "  wait [sec]             wait for the MIPS to post done, then check + print counters\n"
          "  test N                 full cycle for table entry N (0..3)\n"
          "  grade [enc]            run the whole table and print a scorecard\n"
          "  mbox | counters [all]  mailbox words / last counter dump\n"
          "  mem ADDR [WORDS]       dump ARM-view DDR words (0x00100000..0x1FFFFFFF only)\n"
          "  cmem ADDR [WORDS]      dump MIPS-view words (word order fixed up)\n");
}
static void info(void)
{
    puts_("PS7 core 0, global timer "); putdec(gt_hz); puts_(" Hz\n");
    puts_("FPGA0_CLK_CTRL 0x"); puthex(RD(SLCR + 0x170), 8); puts_("  FPGA1_CLK_CTRL 0x"); puthex(RD(SLCR + 0x180), 8);
    puts_("  FPGA_RST_CTRL 0x"); puthex(RD(FPGA_RST), 8); puts_((RD(FPGA_RST) & 3) ? " (PL held in reset)\n" : " (PL running)\n");
    puts_("MIPS image "); putdec(MIPS_IMAGE_WORDS); puts_(" words, next region 0x"); puthex(REGION_BASE + g_runs * REGION_SIZE, 8); puts_(" ("); putdec(g_runs); puts_("/"); putdec(NREGIONS); puts_(" used), current entry/mailbox 0x"); puthex(g_base, 8); puts_("/0x"); puthex(MBOX, 8); puts_("\n");
}
static void dump(uint32_t a, uint32_t n, int cpuview)
{
    if (cpuview) a &= ~3u;
    if (n > 64) n = 64;
    for (uint32_t i = 0; i < n; i++) {
        uint32_t ad = a + 4 * i;
        if (ad < 0x00100000u || ad > 0x1FFFFFFCu) { puts_("address out of range\n"); return; }
        if (!(i & 3)) { if (i) putc_('\n'); puthex(ad, 8); putc_(':'); }
        putc_(' '); puthex(cpuview ? h_mem_rd(ad) : RD(ad), 8);
    }
    putc_('\n');
}
static void do_cmd(char *line)
{
    char *tok[4]; int nt = 0;
    for (char *p = line; *p && nt < 4; ) {
        while (*p == ' ') *p++ = 0;
        if (!*p) break;
        tok[nt++] = p;
        while (*p && *p != ' ') p++;
    }
    if (!nt) return;
    uint32_t a = 0, b = 0;
    if (streq(tok[0], "help") || streq(tok[0], "?")) help();
    else if (streq(tok[0], "info")) info();
    else if (streq(tok[0], "harness")) harness_print();
    else if (streq(tok[0], "reset")) {
        if (nt > 1 && streq(tok[1], "release")) h_reset(0);
        else h_reset(1);
        puts_(h_in_reset() ? "PL held in reset\n" : "PL released\n");
    } else if (streq(tok[0], "load") || streq(tok[0], "loadenc")) {
        if (nt > 1 && parse_u(tok[1], &a)) { puts_("bad N\n"); return; }
        int r = stage_test(a, tok[0][4] == 'e', 0);
        puts_(r ? "load FAILED\n" : "image loaded, CMD set, PL held in reset (`start` to release)\n");
    } else if (streq(tok[0], "start")) { h_reset(0); puts_("PL released; kick with `jal "); puthex(g_base, 8); puts_("` on the Pmod UART\n"); }
    else if (streq(tok[0], "wait")) {
        a = 30; if (nt > 1) parse_u(tok[1], &a);
        if (!wait_status(2, a * 1000)) { puts_("TIMEOUT, STATUS="); putdec(h_mbox_rd(1)); puts_("\n"); return; }
        delay_us(2000); read_results();
        puts_("done: RESULT 0x"); puthex(last_mbox[2], 8); puts_(" CHECK 0x"); puthex(last_mbox[3], 8); puts_("\n");
        print_counters(0);
    } else if (streq(tok[0], "test")) {
        if (nt < 2 || parse_u(tok[1], &a) || a >= NTESTS) { puts_("usage: test 0..3\n"); return; }
        puts_(run_test(a, 0) ? "RESULT PASS\n" : "RESULT FAIL\n");
    } else if (streq(tok[0], "grade")) grade(nt > 1 && streq(tok[1], "enc"));
    else if (streq(tok[0], "mbox")) {
        for (uint32_t i = 0; i < 8; i++) { puts_("  MBOX["); putdec(i); puts_("] = 0x"); puthex(h_mbox_rd(i), 8); putc_('\n'); }
    } else if (streq(tok[0], "counters")) print_counters(nt > 1);
    else if (streq(tok[0], "mem") || streq(tok[0], "cmem")) {
        if (nt < 2 || parse_u(tok[1], &a)) { puts_("usage: mem ADDR [WORDS]\n"); return; }
        b = 4; if (nt > 2) parse_u(tok[2], &b);
        dump(a, b, tok[0][0] == 'c');
    } else puts_("unknown command, try `help`\n");
}

void exception_report(uint32_t type, uint32_t lr)
{
    uart_init();
    puts_("\n!!! ARM exception "); putdec(type); puts_(" (1 undef, 2 svc, 3 pabt, 4 dabt, 5 irq, 6 fiq) at lr=0x"); puthex(lr, 8); puts_("\n");
    WR(LOG_BASE + 0x04, 0xEE00 | type);
    for (;;) ;
}

int main(void)
{
    WR(LOG_BASE + 0x00, LOG_MAGIC); WR(LOG_BASE + 0x04, 0); WR(LOG_BASE + 0x08, 0); WR(LOG_BASE + 0x0C, 0);
    WR(LOG_BASE + 0x10, 0);
    log_len = 0;
    uint32_t autorun = RD(LOG_BASE + 0x14);
    WR(LOG_BASE + 0x14, 0);
    uart_init(); timer_init();
    puts_("\n\npynq150 bare-metal ARM console (17_baremetal, build " __DATE__ " " __TIME__ ")\n");
    info();
    harness_enumerate(); harness_print();
    if (harness_need()) { puts_("cannot grade without the four base features\n"); WR(LOG_BASE + 0x04, 0xEE99); for (;;) ; }
    puts_("type `help`. PS UART0 = onboard USB-UART; the MIPS/gios UART is the Pmod adapter.\n");
    if (autorun == AUTORUN_KEY) { puts_("autorun requested by the JTAG host\n"); grade(0); }
    static char line[96]; uint32_t n = 0;
    puts_("\narm> ");
    for (;;) {
        int c = uart_getc();
        if (c < 0) continue;
        if (c == '\r' || c == '\n') { putc_('\n'); line[n] = 0; do_cmd(line); n = 0; puts_("arm> "); }
        else if ((c == 8 || c == 127) && n) { n--; puts_("\b \b"); }
        else if (c >= 32 && c < 127 && n < sizeof line - 1) { line[n++] = (char)c; putc_((char)c); }
    }
}
