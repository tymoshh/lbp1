/* Host microbench / regression test for patch 47 lift86, item 2:
 * interpreted SPU plugin code must stay as fast with PS3_FMOD_LIFT=1 as with
 * it off in the steady state. Regression (before the fix): a stale/overwritten
 * plugin instance kept the page-granular gate invalidation armed, so every LS
 * store into a shared page bumped g_spu_lifted_gen, defeated the negative
 * rejoin cache and forced a lookup (and usually a full-segment rehash) per
 * interpreted step: measured ~3 us/step here vs ~10-15 ns/step after.
 *
 * Synthetic plugins are registered at the observed owner-run LS bases
 * (65/72/79/70/85/86) with a stale image-70 instance whose bytes were changed
 * (dropped by the fix on first lookup) and a synthetic interpreted loop whose
 * stores land in its old executable range. Asserts zero g_spu_lifted_gen bumps
 * and at most a tiny fraction of rejoin lookups per step in the measured run,
 * and reports ns/step (compared relative to the lift-OFF baseline by the
 * caller; no absolute wall-clock assertion here).
 * Not a test of game data: all code bytes are synthetic patterns. */
#include "spu_context.h"
#include "spu_interp.h"
#include "spu_helpers.h"
#include "spu_fmod_lift.h"
#include "spu_workload.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <stdint.h>

uint8_t* vm_base; uint32_t ppu_vm_size;
void spu_thread_publish_ctx(uint32_t tid, void* c){(void)tid;(void)c;}
void ppu_resv_break_store(uint64_t ea){(void)ea;}
void ps3_ww_report_inline(uint32_t a,uint64_t v,int w){(void)a;(void)v;(void)w;}
unsigned long long ps3_ms_now(void){return 0;}
uint32_t g_ww_lo=0xFFFFFFFFu,g_ww_hi; int g_resv_store_active; uint32_t g_barrier_sync_watch;
uint32_t g_ydkj_real_spurs_ea,g_ydkj_real_taskset_ea,g_ydkj_real_taskid;
void spurs_ef_set_from_spu(uint32_t ea,uint16_t bits){(void)ea;(void)bits;}
void ydkj_wake_all_event_flags(void){}
void spurs_pm_build_context(spu_context* c,uint32_t a,uint32_t b,uint32_t d){(void)c;(void)a;(void)b;(void)d;}
uint32_t g_spu_image_src_ea,g_spu_image_ls_start,g_spu_image_span;

extern uint32_t g_spu_lifted_gen;
extern void spu_fmod_note_get(const spu_context*, uint32_t, uint32_t);
extern spu_lifted_fn __real_spu_lifted_lookup(const spu_context*, uint32_t);
static unsigned long long g_lookups;
spu_lifted_fn __wrap_spu_lifted_lookup(const spu_context* c, uint32_t a)
{
    g_lookups++;
    return __real_spu_lifted_lookup(c, a);
}
static double now_s(void){ struct timespec ts; clock_gettime(CLOCK_MONOTONIC_RAW,&ts); return ts.tv_sec+ts.tv_nsec*1e-9; }
static void dummy_fn(spu_context* c){(void)c;}
static void put32(uint8_t* p, uint32_t off, uint32_t v){p[off]=v>>24;p[off+1]=v>>16;p[off+2]=v>>8;p[off+3]=v;}
static uint32_t ai(int rt,int ra,int imm){ return (0x1cU<<24)|(((uint32_t)(imm&0x3FF))<<14)|((uint32_t)(ra&0x7f)<<7)|(uint32_t)(rt&0x7f); }
static uint32_t stqx(int rt,int ra,int rb){ return (0x144U<<21)|((uint32_t)(rb&0x7f)<<14)|((uint32_t)(ra&0x7f)<<7)|(uint32_t)(rt&0x7f); }
static uint32_t br_rel(uint32_t at,uint32_t tgt){ int32_t d=((int32_t)(tgt-at))/4; return (0x64U<<23)|(((uint32_t)d&0xffff)<<7); }

static uint8_t code[0x5000];
static spu_context ctx;
static int register_syn(int img, uint32_t base, uint32_t sz)
{
    for (uint32_t i=0;i<sz;i++) code[i]=(uint8_t)(i*37u + (uint32_t)img*11u + (i>>8));
    uint64_t sig=spu_fmod_signature_fp(code,sz), gate=spu_workload_fingerprint(code,sz);
    spu_fmod_register_plugin(img, 0x80, sz, sig, gate, "steady_syn");
    spu_fmod_begin_register(img);
    spu_fmod_register_function(0x80, dummy_fn);
    memcpy(ctx.ls + base + 0x80, code, sz);
    spu_fmod_note_get(&ctx, base + 0x80, sz);
    return spu_fmod_instance_count(&ctx);
}
static uint32_t lcg(uint32_t* s){ *s = *s*1664525u + 1013904223u; return *s; }

int main(int argc, char** argv)
{
    int stale = argc > 1 ? atoi(argv[1]) : 1;
    int lift = argc > 2 ? atoi(argv[2]) : 1;
    uint32_t pc0 = argc > 3 ? (uint32_t)strtoul(argv[3],0,0) : 0x2A900;
    uint32_t store_page = argc > 4 ? (uint32_t)strtoul(argv[4],0,0) : 0x2C7B0;
    long steps = argc > 5 ? atol(argv[5]) : 600000;
    uint64_t seed = argc > 6 ? strtoull(argv[6],0,0) : 12345;
    setenv("PS3_FMOD_LIFT", lift ? "1" : "0", 1);
    setenv("PS3_SPU_INTERP_FAST", "1", 1);
    vm_base = calloc(1,1<<20); ppu_vm_size=1<<20;
    if (!vm_base) return 2;
    spu_context_init(&ctx, 0);
    ctx.image_id = 4;
    ctx.status = SPU_STATUS_RUNNING;
    if (lift && stale) {
        register_syn(65, 0x252E0, 0x520);
        register_syn(72, 0x25330, 0x850);
        register_syn(79, 0x25360, 0x1090);
        register_syn(70, 0x2A500, 0x29E0);
        register_syn(85, 0x35B80, 0x3B00);
        register_syn(86, 0x25180, 0x1DD0);
        /* stale image-70 instance like the owner log: overwrite one byte inside
         * its code segment; the fix drops it on the first lookup below. */
        ctx.ls[0x2A500+0x80+0x1000] ^= 0xFF;
        spu_fmod_ls_dirty(&ctx, 0x2A500+0x80+0x1000, 1);
        (void)spu_lifted_lookup(&ctx, 0x2A8F0);
    }
    if (lift && !stale) {
        /* valid registration; caller picks a store address outside the segment */
        register_syn(70, 0x2A500, 0x29E0);
    }
    uint32_t w = 0;
    uint32_t rng = (uint32_t)seed;
    for (int i = 0; i < 3; i++) {          /* 3 stores + 4 adds + branch */
        int rr = 6 + (i % 4);
        put32(ctx.ls, pc0 + w, ai(rr, rr, (int)(lcg(&rng) & 7))); w += 4;
        put32(ctx.ls, pc0 + w, stqx(rr, 4, 5)); w += 4;
    }
    for (int i = 0; i < 4; i++) { put32(ctx.ls, pc0 + w, ai(3,3,1)); w += 4; }
    put32(ctx.ls, pc0 + w, br_rel(pc0 + w, pc0)); w += 4;
    ctx.gpr[4]._u32[0] = store_page;
    ctx.gpr[5]._u32[0] = 0;
    ctx.pc = pc0;
    int exc = 0;
    (void)spu_interp_run_until_budget(&ctx, pc0, 0, 2000, 0, &exc);
    ctx.status = SPU_STATUS_RUNNING; ctx.pc = pc0;
    g_lookups = 0;
    uint32_t gen0 = __atomic_load_n(&g_spu_lifted_gen, __ATOMIC_RELAXED);
    double t0 = now_s();
    exc = 0;
    (void)spu_interp_run_until_budget(&ctx, pc0, 0, (uint64_t)steps, 0, &exc);
    double t1 = now_s();
    uint32_t gen1 = __atomic_load_n(&g_spu_lifted_gen, __ATOMIC_RELAXED);
    double ns = (t1 - t0) * 1e9 / (double)steps;
    printf("METRIC stale=%d lift=%d pc=%05X store=%05X ns_step=%.2f bumps=%u "
           "lookups=%llu loop_insns=%u\n",
           stale, lift, pc0, store_page, ns, gen1 - gen0,
           g_lookups, w / 4);
    if (lift && stale) {
        int fail = 0;
        if (gen1 != gen0) { printf("FAIL: %u generation bumps in steady state (want 0)\n", gen1 - gen0); fail = 1; }
        if (g_lookups > (unsigned long long)(steps / 1000 + 64)) {
            printf("FAIL: %llu rejoin lookups over %ld steps (want ~0)\n", g_lookups, steps); fail = 1;
        }
        /* ns/step is load-dependent (host contention can inflate both the
         * lift-OFF baseline and this run); the semantic regression guards are
         * the generation-bump and lookup counters above. The caller prints
         * ns/step relative to its own lift-OFF baseline run (informational,
         * no absolute wall-clock failure here). */
        return fail ? 1 : 0;
    }
    return 0;
}
