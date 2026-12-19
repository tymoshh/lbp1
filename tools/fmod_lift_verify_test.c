/* Host regression test for the FMOD plugin self-check escape (patch 56
 * liftfreeze). No game data: every byte is synthetic.
 *
 * Root cause reproduced: with PS3_FMOD_LIFT_VERIFY=N, a plugin entry reached
 * by a plugin-internal computed jump (`bi $rX` switch table) after a helper
 * call has gpr[0] = an INNER return address inside the plugin's own
 * executable segment. verify_entry() used that gpr[0] as the reference
 * interpreter's stop address; the reference pass therefore ran past the
 * plugin's real return into caller code. The image-4 interpreter path does
 * not HLE the taskset syscall address 0xA70 (it only HLEs it for image 22 or
 * policy mode), so it executed the zero word at LS 0xA70 as `stop 0`, left
 * the real context STOPPED at pc=0xA74, the surrounding spu_drain_call fell
 * into spu_restart_dispatch -> longjmp case 2 -> spu_indirect_branch(0xA74)
 * -> "synthesised stop 0x0000 at LS 0x00A74" and the mixer task ended.
 * The shadow run followed the same path and matched, so no MISMATCH was
 * logged: verification "passed" with the real context dead.
 *
 * Modes:
 *   fence       inner-stop computed jump after a helper call (case A).
 *               Before fix: rc=1, pc=0xA74, synthesised stop.
 *               After fix: gate skips verify; lifted fn runs; rc=0.
 *   outer       ordinary outer plugin call (gpr[0] = caller return) still
 *               verifies normally (s_verified == 1), rc=0.
 *   ground      stop outside the plugin but not the real return (case C).
 *               Exercises the interpreter fence directly: before fix rc=1;
 *               after fix fence stops at the plugin boundary, kept interpreted
 *               result, rc=0, no synthesised stop.
 *   reverify    PS3_FMOD_LIFT_VERIFY=1 PS3_FMOD_LIFT_REVERIFY=2, 5 ordinary
 *               outer calls: checks the periodic re-check fires on calls 1/3/5
 *               (verified == 3).
 *   refund      PS3_FMOD_LIFT_VERIFY=1 PS3_FMOD_LIFT_REVERIFY=2, an inner loop
 *               block whose iteration count comes from r3:
 *                 call 0: r3=1       initial budget verify succeeds (verified=1)
 *                 call 1: r3=0       lifted
 *                 call 2: r3=262143  reverify slot; the reference interpreter
 *                                    exceeds FMOD_VERIFY_STEP_BUDGET ->
 *                                    inconclusive (verified=2)
 *                 call 3: r3=0       must NOT be verified: the reverify slot
 *                                    must not be re-armed (mutation restoring
 *                                    the unconditional refund verifies here:
 *                                    verified=3)
 *                 call 4: r3=0       next periodic reverify still fires
 *                                    (verified=3 with the fix)
 *   shadowrefund  PS3_FMOD_LIFT_VERIFY=1 PS3_FMOD_LIFT_REVERIFY=2, same calls
 *               as refund but the mid call's SHADOW lifted function issues 300
 *               channel reads (shadow channel log overflow -> shadow-only
 *               inconclusive). The reverify slot must not be refunded there
 *               either (covers the shadow-inconclusive refund guard).
 *   standalone  interpreted image-4 pc=0xA70 with syscallAddr LS[0x27C4]=0xA70
 *               and num=EXIT (r3=0): the interpreter must take the same
 *               standalone task-syscall HLE as spu_indirect_branch (halts via
 *               the HLE: rc=1 pc=0xA70) instead of executing the zero word at
 *               0xA70 as `stop 0` (rc=0 pc=0xA74). Run with the legacy and the
 *               fast interpreter (PS3_SPU_INTERP_FAST=0/1).
 */
#include "spu_context.h"
#include "spu_interp.h"
#include "spu_helpers.h"
#include "spu_fmod_lift.h"
#include "spu_workload.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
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
extern int spu_run_with_halt(void (*)(spu_context*), spu_context*);
extern u128 spu_rdch(spu_context* ctx, uint32_t channel);

#define PLUGIN_IMG 90
#define BASE       0x20000u
#define CODE_VA    0x80u
#define CODE_SIZE  0x100u
#define CODE_START (BASE + CODE_VA)          /* 0x20080 */
#define TARGET_LS  (CODE_START + 0x10u)      /* natural 0x90 */
#define RET_IMG4   0x800u                    /* "caller" return, outside plugin */
#define RET_INNER  (CODE_START + 0x30u)      /* inner helper return, inside plugin range */
#define BAD_STOP   0x1234u                   /* neither plugin nor real return */

static unsigned g_target_marker;
static int g_loop_block;                     /* refund mode: loop block */
static long g_loop_iters;

/* Lifted function for natural 0x90. Its SPU bytes are
 *   ila $r0, RET_IMG4
 *   bi  $r0
 * (ila splats the value across all lanes; the lifted function matches). */
static int g_shadow_spam;   /* shadowrefund: overflow the shadow channel log */
static void lifted_target(spu_context* ctx)
{
    g_target_marker++;
    if (g_shadow_spam) {
        for (int i = 0; i < 300; i++)
            (void)spu_rdch(ctx, SPU_RdEventMask);
    }
    ctx->gpr[0] = spu_splat_u32(RET_IMG4);
    SPU_RET(ctx);
}
static void helper_fn(spu_context* ctx)
{
    SPU_RET(ctx);   /* returns to gpr[0] (= RET_INNER), host return */
}

/* Lifted twin of the synthetic loop block installed at TARGET_LS:
 *   brz  $r3, done
 *   loop: ai $r3, $r3, -1 ; 8 nops ; brnz $r3, loop
 *   done: ila $r3, 0 ; ila $r0, RET_IMG4 ; bi $r0
 * The block's final register state (r3 = 0, r0 = RET_IMG4, pc = RET_IMG4) is
 * all the comparison observes; the loop is only there to burn interpreter
 * steps on the reference pass so it exceeds the verify step budget. */
static void lifted_loop(spu_context* ctx)
{
    g_target_marker++;
    ctx->gpr[3] = spu_splat_u32(0);
    ctx->gpr[0] = spu_splat_u32(RET_IMG4);
    SPU_RET(ctx);
}

/* SPU encoding helpers (see ps3recomp/tools/spu_disasm.py). */
static uint32_t enc_ila(uint32_t rt, uint32_t addr18)
{
    return (0x21u << 25) | ((addr18 & 0x3FFFFu) << 7) | (rt & 0x7Fu);
}
static uint32_t enc_bi_r0(void) { return (0x1A8u << 21); }
static uint32_t enc_br(uint32_t from, uint32_t to)
{
    int32_t d = (int32_t)((int32_t)to - (int32_t)from) / 4;
    return (0x64u << 23) | (((uint32_t)d & 0xFFFFu) << 7);
}
static uint32_t enc_brz(uint32_t rt, uint32_t from, uint32_t to)
{
    int32_t d = (int32_t)((int32_t)to - (int32_t)from) / 4;
    return (0x40u << 23) | (((uint32_t)d & 0xFFFFu) << 7) | (rt & 0x7Fu);
}
static uint32_t enc_brnz(uint32_t rt, uint32_t from, uint32_t to)
{
    int32_t d = (int32_t)((int32_t)to - (int32_t)from) / 4;
    return (0x42u << 23) | (((uint32_t)d & 0xFFFFu) << 7) | (rt & 0x7Fu);
}
static uint32_t enc_ai(uint32_t rt, uint32_t ra, int32_t imm)
{
    return (0x1Cu << 24) | (((uint32_t)imm & 0x3FFu) << 14) |
           ((ra & 0x7Fu) << 7) | (rt & 0x7Fu);
}
static void put_word(uint8_t* p, uint32_t w)
{
    p[0] = (uint8_t)(w >> 24); p[1] = (uint8_t)(w >> 16);
    p[2] = (uint8_t)(w >> 8);  p[3] = (uint8_t)w;
}

/* Install the synthetic plugin into a fresh ctx's LS and register it. */
static int g_registered;
static int setup(spu_context* ctx, int install_escape_stub)
{
    memset(ctx->ls, 0, SPU_LS_SIZE);
    /* plugin executable segment code bytes (all NOP except the target) */
    for (uint32_t o = 0; o < CODE_SIZE; o += 4) {
        uint32_t w = 0x40200000u;   /* nop */
        if (o == 0x10) w = enc_ila(0, RET_IMG4);
        else if (o == 0x14) w = enc_bi_r0();
        ctx->ls[CODE_START + o + 0] = (uint8_t)(w >> 24);
        ctx->ls[CODE_START + o + 1] = (uint8_t)(w >> 16);
        ctx->ls[CODE_START + o + 2] = (uint8_t)(w >> 8);
        ctx->ls[CODE_START + o + 3] = (uint8_t)w;
    }
    if (install_escape_stub) {
        /* "caller" (image 4) code at RET_IMG4: br 0xA70; LS[0xA70] = 0 (stop 0) */
        put_word(ctx->ls + RET_IMG4, enc_br(RET_IMG4, 0x0A70u));
    }
    if (g_loop_block) {
        uint32_t b = TARGET_LS;
        put_word(ctx->ls + b + 0x00, enc_brz(3, b + 0x00, b + 0x2C));
        put_word(ctx->ls + b + 0x04, enc_ai(3, 3, -1));
        for (uint32_t o = 0x08; o <= 0x24; o += 4)
            put_word(ctx->ls + b + o, 0x40200000u);          /* 8 nops */
        put_word(ctx->ls + b + 0x28, enc_brnz(3, b + 0x28, b + 0x04));
        put_word(ctx->ls + b + 0x2C, enc_ila(3, 0));
        put_word(ctx->ls + b + 0x30, enc_ila(0, RET_IMG4));
        put_word(ctx->ls + b + 0x34, enc_bi_r0());
    }
    { uint32_t sa = 0xA70u;
      ctx->ls[0x27C4] = (uint8_t)(sa >> 24); ctx->ls[0x27C5] = (uint8_t)(sa >> 16);
      ctx->ls[0x27C6] = (uint8_t)(sa >> 8);  ctx->ls[0x27C7] = (uint8_t)sa; }
    uint64_t sig = spu_fmod_signature_fp(ctx->ls + CODE_START, CODE_SIZE);
    uint64_t gate = spu_workload_fingerprint(ctx->ls + CODE_START, CODE_SIZE);
    if (!g_registered) {
        /* register once: re-registering resets fn_count/verify_left */
        spu_fmod_register_plugin(PLUGIN_IMG, CODE_VA, CODE_SIZE, sig, gate, "verify_fence_syn");
        spu_fmod_begin_register(PLUGIN_IMG);
        spu_fmod_register_function(0x90, g_loop_block ? lifted_loop : lifted_target);
        g_registered = 1;
    }
    spu_fmod_note_get(ctx, CODE_START, CODE_SIZE);
    return spu_fmod_instance_count(ctx);
}

static int g_mode; /* 0 = fence, 1 = outer, 2 = ground, 3 = refund */
static int g_escape_stub;

/* Top-level "image 4" lifted call bracket. In modes 0/2 emulates the plugin
 * outer function body: helper call (r0 = inner link), then a computed `bi $rX`
 * jump to TARGET_LS dispatched through spu_indirect_branch. */
static void entry_img4(spu_context* ctx)
{
    ctx->gpr[0] = spu_link(RET_IMG4);
    ctx->host_depth++;
    if (g_mode == 0) {
        ctx->gpr[0] = spu_link(RET_INNER);
        ctx->host_depth++;
        helper_fn(ctx);
        spu_drain_call(ctx, RET_INNER);
        ctx->host_depth--;
    }
    if (g_mode == 3) {
        /* refund: outer call with the loop iteration count in r3 */
        ctx->gpr[3]._u32[0] = (uint32_t)g_loop_iters;
    }
    if (g_mode == 2) {
        /* case C: the plugin block is entered with gpr[0] = BAD_STOP (outside
         * the plugin segment, not the real return): the dispatch gate cannot
         * tell it from an outer return, so the interpreter fence must stop
         * the reference pass at the plugin boundary instead of running the
         * caller's br 0xA70 stub. */
        ctx->gpr[0]._u32[0] = BAD_STOP;
    }
    /* computed jump to the plugin block, drained by the bracket below */
    ctx->pc = TARGET_LS;
    g_spu_trampoline_fn = spu_indirect_branch;
    spu_drain_call(ctx, RET_IMG4);
    ctx->host_depth--;
}

/* Interpreted standalone image-4 task syscall at LS 0xA70. */
static void entry_standalone(spu_context* ctx)
{
    ctx->pc = 0xA70u;
    (void)spu_interp_run_until(ctx, 0xA70u, 0u);
}

static int run_one(void)
{
    spu_context ctx;
    spu_context_init(&ctx, 0);
    ctx.image_id = 4;
    ctx.status = SPU_STATUS_RUNNING;
    if (!setup(&ctx, g_escape_stub)) {
        printf("FAIL: plugin instance did not register\n");
        return 2;
    }
    int rc = spu_run_with_halt(entry_img4, &ctx);
    printf("RESULT mode=%d rc=%d hlt_pc=%05X status=%X stop=%X lifted=%llu "
           "interp=%llu verified=%llu mismatch=%llu marker=%u\n",
           g_mode, rc, (unsigned)(ctx.pc & SPU_LS_MASK), (unsigned)ctx.status,
           (unsigned)ctx.stop_code,
           spu_fmod_counter(0), spu_fmod_counter(1), spu_fmod_counter(3),
           spu_fmod_counter(2), g_target_marker);
    return 0;
}

int main(int argc, char** argv)
{
    if (argc < 2) return 2;
    vm_base = calloc(1, 1 << 20);
    ppu_vm_size = 1 << 20;
    if (!vm_base) return 2;
    const char* which = argv[1];
    if (!strcmp(which, "fence")) {
        g_mode = 0; g_escape_stub = 1;
        setenv("PS3_FMOD_LIFT", "1", 1);
        setenv("PS3_FMOD_LIFT_VERIFY", "1", 1);
        return run_one();
    } else if (!strcmp(which, "outer")) {
        g_mode = 1; g_escape_stub = 1;
        setenv("PS3_FMOD_LIFT", "1", 1);
        setenv("PS3_FMOD_LIFT_VERIFY", "1", 1);
        return run_one();
    } else if (!strcmp(which, "ground")) {
        g_mode = 2; g_escape_stub = 1;
        setenv("PS3_FMOD_LIFT", "1", 1);
        setenv("PS3_FMOD_LIFT_VERIFY", "1", 1);
        return run_one();
    } else if (!strcmp(which, "reverify")) {
        setenv("PS3_FMOD_LIFT", "1", 1);
        setenv("PS3_FMOD_LIFT_VERIFY", "1", 1);
        setenv("PS3_FMOD_LIFT_REVERIFY", "2", 1);
        g_mode = 1; g_escape_stub = 1;
        for (int i = 0; i < 5; i++) {
            spu_context ctx;
            spu_context_init(&ctx, 0);
            ctx.image_id = 4;
            ctx.status = SPU_STATUS_RUNNING;
            if (!setup(&ctx, g_escape_stub)) { printf("FAIL: setup call %d\n", i); return 2; }
            int rc = spu_run_with_halt(entry_img4, &ctx);
            printf("call %d rc=%d pc=%05X verified=%llu lifted=%llu interp=%llu\n",
                   i, rc, (unsigned)(ctx.pc & SPU_LS_MASK),
                   spu_fmod_counter(3), spu_fmod_counter(0), spu_fmod_counter(1));
        }
        return 0;
    } else if (!strcmp(which, "standalone")) {
        spu_context ctx;
        spu_context_init(&ctx, 0);
        ctx.image_id = 4;
        ctx.status = SPU_STATUS_RUNNING;
        ctx.gpr[3]._u32[0] = 0;                 /* num = 0 (EXIT) */
        uint32_t sa = 0xA70u;
        put_word(ctx.ls + 0x27C4, sa);          /* syscallAddr = 0xA70 */
        ctx.ls[0xA70] = 0;                      /* would decode as stop 0 */
        int rc = spu_run_with_halt(entry_standalone, &ctx);
        printf("STANDALONE rc=%d pc=%05X status=%X stop=%X\n",
               rc, (unsigned)(ctx.pc & SPU_LS_MASK), (unsigned)ctx.status,
               (unsigned)ctx.stop_code);
        return 0;
    } else if (!strcmp(which, "refund") || !strcmp(which, "shadowrefund")) {
        int sh = !strcmp(which, "shadowrefund");
        setenv("PS3_FMOD_LIFT", "1", 1);
        setenv("PS3_FMOD_LIFT_VERIFY", "1", 1);
        setenv("PS3_FMOD_LIFT_REVERIFY", "2", 1);
        g_mode = sh ? 1 : 3; g_escape_stub = 1; g_loop_block = !sh;
        /* call 0 initial verify ok; call 2 reverify is inconclusive (reference
         * step budget for refund, shadow channel-log overflow for shadowrefund);
         * call 3 must stay lifted (reverify slot not re-armed). */
        static const long iters[5] = { 1, 0, 262143, 0, 0 };
        for (int i = 0; i < 5; i++) {
            spu_context ctx;
            spu_context_init(&ctx, 0);
            ctx.image_id = 4;
            ctx.status = SPU_STATUS_RUNNING;
            if (!setup(&ctx, g_escape_stub)) { printf("FAIL: setup call %d\n", i); return 2; }
            g_loop_iters = iters[i];
            g_shadow_spam = (sh && i == 2);
            int rc = spu_run_with_halt(entry_img4, &ctx);
            printf("call %d rc=%d pc=%05X verified=%llu lifted=%llu interp=%llu\n",
                   i, rc, (unsigned)(ctx.pc & SPU_LS_MASK),
                   spu_fmod_counter(3), spu_fmod_counter(0), spu_fmod_counter(1));
        }
        return 0;
    }
    return 2;
}
