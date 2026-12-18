/*
 * Synthetic test for the opt-in FMOD plugin lift path (patch 34,
 * docker/patches/ps3recomp-lbp-fmodlift2.patch; run by `make fmod-gate-test`).
 *
 * No game data: every byte here is a synthetic pattern. The test drives the
 * new content-signature registration + full-segment gate directly, without a
 * running guest, and checks:
 *   1. knob off: the hooks are inert (nothing resolved, nothing counted);
 *   2. a content-signature MFC GET registers the plugin at ANY runtime base
 *      (a base not in any recorded table) and serves its natural function
 *      address rebased to that base;
 *   3. a bare byte copy at an unrecorded base is refused while
 *      PS3_FMOD_LIFT_CONFIRM=1 and served by content scan when it is 0;
 *   4. overwriting one plugin with another overlapping region resolves by
 *      content (the new plugin is served at its rebased entry; the old
 *      plugin's entry is refused, never attributed by registration order);
 *   5. a partial write inside a gated region drops the cached verdict; a full
 *      signature GET restores it;
 *   6. a byte change beyond the 256-byte signature (full-segment gate) is
 *      refused even though the signature still matches;
 *   7. an overlapping MFC PUT invalidates a cached verdict;
 *   8. overlapping direct LS stores (actual spu_ls_write128 / spu_ls_write32
 *      with -DSPU_LS_NO_PROBES, i.e. the shipped lifted-TU configuration)
 *      invalidate a cached verdict; another context is never served this
 *      context's plugin and cannot poison its verdict;
 *   9. an image id in the runtime's own namespace (< 64) is refused;
 *  10. the allowlist and the lifted-dispatch cap are honoured;
 *  11. PS3_FMOD_LIFT_VERIFY=N runs the self-check: a matching lifted function
 *      passes (verified / interp counters), a deliberately wrong lifted
 *      function is detected, disables its plugin permanently and increments
 *      the mismatch counter (the real context stays on the interpreter);
 *  12. each bisect/verify knob is read once and cached.
 *
 * Only spu_workload_fingerprint() and the gate/verify paths are exercised, so
 * the runner links with unresolved symbols ignored (see
 * docker/scripts/fmod-gate-test.sh). The process is run in passes: knob
 * unset, knob 0, knob 1, +ONLY, +MAX, +CONFIRM=0, +HEARTBEAT, +VERIFY=1.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "spu_fmod_lift.h"
#include "spu_workload.h"

typedef void (*spu_fn)(spu_context*);

/* ---- minimal runtime stubs for the self-check path ---------------------- */
SPU_THREAD_LOCAL void (*g_spu_trampoline_fn)(spu_context*) = 0;
void spu_drain_call(spu_context* ctx, uint32_t return_pc) { (void)ctx; (void)return_pc; }
void spu_indirect_branch(spu_context* ctx) { (void)ctx; }
void spu_halt(spu_context* ctx) { (void)ctx; }
/* ps3recomp-lbp-negrejoin: registry/residency generation counter referenced
 * by spu_fmod_lift.c (spu_channels.c is not linked into this fixture). */
uint32_t g_spu_lifted_gen = 1;
void spu_lifted_bump(void) { g_spu_lifted_gen++; }
/* global pending-event state read by the self-check snapshot (spu_channels.c
 * is not linked into this fixture). */
int g_spu_pending_evt_valid = 0;
uint32_t g_spu_pending_evt[3];
static uint32_t s_interp_gpr3 = 0x1111;
static int s_interp_calls;

uint32_t spu_interp_run_until_budget(spu_context* ctx, uint32_t start_lsa,
                                     uint32_t stop_lsa, uint64_t max_steps,
                                     int no_rejoin, int* exceeded)
{
    (void)start_lsa; (void)max_steps; (void)no_rejoin;
    if (exceeded) *exceeded = 0;
    s_interp_calls++;
    ctx->gpr[3]._u32[0] = s_interp_gpr3;
    ctx->pc = stop_lsa;
    ctx->status = SPU_STATUS_RUNNING;
    ctx->stop_code = 0;
    return 0;
}

static void lifted_good(spu_context* ctx)
{
    ctx->gpr[3]._u32[0] = 0x1111;
    ctx->pc = ctx->gpr[0]._u32[0] & SPU_LS_MASK;
}
static void lifted_bad(spu_context* ctx)
{
    ctx->gpr[3]._u32[0] = 0x2222;      /* deliberate mismatch vs interpreter */
    ctx->pc = ctx->gpr[0]._u32[0] & SPU_LS_MASK;
}

/* ---- test helpers ------------------------------------------------------- */
static int checks, fails;
static void ck(int cond, const char* what)
{
    checks++;
    printf("%s %s\n", cond ? "PASS" : "FAIL", what);
    if (!cond) fails++;
}

static void fill_pattern(uint8_t* p, uint32_t n, int seed)
{
    for (uint32_t i = 0; i < n; i++)
        p[i] = (uint8_t)((seed * 7 + (int)i * 13 + (int)(i >> 3) * 29) & 0xFF);
}

static void put_code(spu_context* ctx, uint32_t code_start, const uint8_t* code, uint32_t n)
{
    memcpy(ctx->ls + code_start, code, n);
}

static uint8_t s_codeA[64], s_codeB[64], s_codeC[512], s_codeD[64], s_codeE[64];
#define ENTRY_NAT 0x90u
#define CODE_VA   0x80u

static void reg_plugin(int id, const uint8_t* code, uint32_t n, uint32_t entry_nat,
                       void (*fn)(spu_context*), const char* name)
{
    uint64_t sig = spu_fmod_signature_fp(code, n);
    uint64_t gate = spu_workload_fingerprint(code, n);
    spu_fmod_register_plugin(id, CODE_VA, n, sig, gate, name);
    spu_fmod_begin_register(id);
    spu_fmod_register_function(entry_nat, fn);
}

static void stage(spu_context* ctx, int id, const uint8_t* code, uint32_t n,
                  uint32_t base, int via_get)
{
    (void)id;
    uint32_t code_start = base + CODE_VA;
    put_code(ctx, code_start, code, n);
    if (via_get) spu_fmod_note_get(ctx, code_start, n);
}

int main(void)
{
    static spu_context ctx;
    spu_context_init(&ctx, 0);
    ctx.image_id = 4;
    ctx.status = SPU_STATUS_RUNNING;

    fill_pattern(s_codeA, sizeof s_codeA, 1);
    fill_pattern(s_codeB, sizeof s_codeB, 3);
    fill_pattern(s_codeC, sizeof s_codeC, 5);
    fill_pattern(s_codeD, sizeof s_codeD, 7);
    fill_pattern(s_codeE, sizeof s_codeE, 9);

    /* Register metadata + functions for the synthetic plugins. Id 65 = A (good
     * lifted), 66 = B, 67 = C (512-byte segment), 68 = D (bad lifted). */
    reg_plugin(65, s_codeA, sizeof s_codeA, ENTRY_NAT, lifted_good, "synthetic_A");
    reg_plugin(66, s_codeB, sizeof s_codeB, 0xA8, lifted_good, "synthetic_B");
    reg_plugin(67, s_codeC, sizeof s_codeC, ENTRY_NAT, lifted_good, "synthetic_C");
    reg_plugin(68, s_codeD, sizeof s_codeD, ENTRY_NAT, lifted_bad, "synthetic_D");

    if (!spu_fmod_lift_on()) {
        /* Pass 1/2: knob unset or 0 -> every hook must be inert. */
        stage(&ctx, 65, s_codeA, sizeof s_codeA, 0x10000, 1);
        ck(spu_fmod_resolve(&ctx, 0x10000 + ENTRY_NAT) == NULL,
           "knob off: content GET registers nothing / resolve is inert");
        spu_fmod_count_interp(&ctx, 0x10000 + ENTRY_NAT);
        spu_fmod_fn fn = NULL;
        ck(spu_fmod_dispatch(&ctx, 0x10000 + ENTRY_NAT, &fn) == 0,
           "knob off: dispatch hook is inert");
        ck(spu_fmod_counter(0) == 0 && spu_fmod_counter(1) == 0 &&
           spu_fmod_counter(2) == 0 && spu_fmod_counter(3) == 0,
           "knob off: no counters move");
        printf("fmod-gate-test: %d checks, %d fail (knob off pass)\n", checks, fails);
        return fails ? 1 : 0;
    }

    /* ---- 2. arbitrary-base content-signature registration ---------------- */
    stage(&ctx, 65, s_codeA, sizeof s_codeA, 0x10000, 1);
    uint32_t ibase = 0, ics = 0;
    ck(spu_fmod_instance_for(&ctx, 65, &ibase, &ics), "signature GET registers an instance");
    ck(ibase == 0x10000 && ics == 0x10000 + CODE_VA,
       "instance base = GET lsa - natural code_va (arbitrary runtime base)");
    ck(spu_fmod_resolve(&ctx, 0x10000 + ENTRY_NAT) == lifted_good,
       "resolve serves the natural entry rebased to that runtime base");
    ck(spu_fmod_resolve(&ctx, 0x10000 + 0x11) == NULL,
       "resolve refuses an address that is not a registered entry");
    ck(spu_fmod_resolve(&ctx, 0x05000 + ENTRY_NAT) == NULL,
       "resolve ignores an address outside every instance");

    /* A second, unrelated runtime base works from the same lifted copy. */
    stage(&ctx, 65, s_codeA, sizeof s_codeA, 0x12000, 1);
    ck(spu_fmod_resolve(&ctx, 0x12000 + ENTRY_NAT) == lifted_good,
       "same lifted code serves a second runtime base");

    /* 3. No signature GET -> refused unless CONFIRM=0. */
    {
        uint32_t base = 0x14000;
        put_code(&ctx, base + CODE_VA, s_codeA, sizeof s_codeA);
        spu_fmod_fn f = spu_fmod_resolve(&ctx, base + ENTRY_NAT);
        ck((f != NULL) == (!spu_fmod_confirm_required()),
           "unconfirmed bare bytes: refused (CONFIRM=1) / content-scanned (CONFIRM=0)");
        if (f) ck(f == lifted_good, "CONFIRM=0 content scan returns the lifted entry");
    }

    /* Sections 4-8 use plugins B (66) and C (67); skip them when an
     * allowlist pass excludes those images (the allowlist is tested below). */
    if (spu_fmod_allow(66) && spu_fmod_allow(67)) {
    /* 4. Overlapping regions resolved by content, not registration order. */
    {
        /* B at 0x24000 -> [0x24080, 0x240C0), entry nat 0x98 -> 0x24098? */
        uint32_t baseB = 0x24000, baseA = 0x24020;
        /* A range [0x240A0, 0x240E0) overlaps B's range [0x24080, 0x240C0). */
        stage(&ctx, 66, s_codeB, sizeof s_codeB, baseB, 1);
        ck(spu_fmod_resolve(&ctx, baseB + 0xA8) == lifted_good,
           "overlap setup: B served at its entry");
        stage(&ctx, 65, s_codeA, sizeof s_codeA, baseA, 1);
        ck(spu_fmod_resolve(&ctx, baseA + ENTRY_NAT) == lifted_good,
           "overlap: new plugin A served by content");
        /* B's entry address (natural 0x98 -> 0x240B8) lies inside A's range;
         * B's bytes were partially overwritten, so B must NOT be served. */
        ck(spu_fmod_resolve(&ctx, baseB + 0xA8) == NULL,
           "overlap: overwritten plugin B refused (no first-registration attribution)");
        /* Restore B's full segment: B wins again by content, A stops. */
        stage(&ctx, 66, s_codeB, sizeof s_codeB, baseB, 1);
        ck(spu_fmod_resolve(&ctx, baseB + 0xA8) == lifted_good,
           "overlap: restoring B's full segment serves B again");
        ck(spu_fmod_resolve(&ctx, baseA + ENTRY_NAT) == NULL,
           "overlap: A is refused once B overwrote its segment");
    }

    /* 5. Partial write drops the cached verdict; full GET restores it. */
    {
        uint32_t base = 0x20000, cs = base + CODE_VA;
        stage(&ctx, 66, s_codeB, sizeof s_codeB, base, 1);
        ck(spu_fmod_resolve(&ctx, base + 0xA8) == lifted_good,
           "partial-write setup: B served (cached state=1)");
        ctx.ls[cs + 0x20] ^= 0x5A;           /* one byte inside the segment */
        spu_fmod_note_get(&ctx, cs + 0x20, 16);  /* partial overlapping GET */
        ck(spu_fmod_resolve(&ctx, base + 0xA8) == NULL,
           "partial write invalidates the cached gate verdict");
        stage(&ctx, 66, s_codeB, sizeof s_codeB, base, 1);
        ck(spu_fmod_resolve(&ctx, base + 0xA8) == lifted_good,
           "full signature GET restores the verdict");
    }

    /* 6. Full-segment gate covers bytes past the 256-byte signature. */
    {
        uint32_t base = 0x30000, cs = base + CODE_VA;
        stage(&ctx, 67, s_codeC, sizeof s_codeC, base, 1);
        ck(spu_fmod_resolve(&ctx, base + ENTRY_NAT) == lifted_good,
           "512-byte plugin C served at its entry");
        uint8_t saved = s_codeC[300];
        ctx.ls[cs + 300] ^= 0xFF;            /* beyond first 256 bytes */
        spu_fmod_note_get(&ctx, cs, sizeof s_codeC);
        ck(spu_fmod_resolve(&ctx, base + ENTRY_NAT) == NULL,
           "tamper past the 256-byte signature is caught by the full-segment gate");
        s_codeC[300] = saved;
        stage(&ctx, 67, s_codeC, sizeof s_codeC, base, 1);
        ck(spu_fmod_resolve(&ctx, base + ENTRY_NAT) == lifted_good,
           "restored 512-byte plugin C served again");
    }

    /* 7. Overlapping MFC PUT invalidates the cached verdict. */
    {
        uint32_t base = 0x20000, cs = base + CODE_VA;
        stage(&ctx, 66, s_codeB, sizeof s_codeB, base, 1);
        ck(spu_fmod_resolve(&ctx, base + 0xA8) == lifted_good,
           "PUT-invalidation setup: B served");
        ctx.ls[cs + 0x30] ^= 0x11;           /* bytes change out of band */
        spu_fmod_note_put(&ctx, cs + 0x30, 16);
        ck(spu_fmod_resolve(&ctx, base + 0xA8) == NULL,
           "overlapping MFC PUT invalidates the cached verdict");
        stage(&ctx, 66, s_codeB, sizeof s_codeB, base, 1);
    }

    /* 8. Direct LS stores invalidate the cached verdict. This translation
     * unit is compiled with -DSPU_LS_NO_PROBES (the shipped lifted-TU
     * configuration): the hook must still run with the lsnoprobe patch on. */
    {
        uint32_t base = 0x20000, cs = base + CODE_VA;
        ck(spu_fmod_resolve(&ctx, base + 0xA8) == lifted_good,
           "LS-write setup: B served");
        u128 v = spu_ls_read128(&ctx, cs + 0x30);
        v._u32[0] ^= 0x5A5A5A5Au;
        spu_ls_write128(&ctx, cs + 0x30, v);
        ck(spu_fmod_resolve(&ctx, base + 0xA8) == NULL,
           "overlapping direct spu_ls_write128 store invalidates (SPU_LS_NO_PROBES)");
        stage(&ctx, 66, s_codeB, sizeof s_codeB, base, 1);
        ck(spu_fmod_resolve(&ctx, base + 0xA8) == lifted_good,
           "LS-write restore: B served again");
        spu_ls_write32(&ctx, cs + 0x31, 0x12345678u);
        ck(spu_fmod_resolve(&ctx, base + 0xA8) == NULL,
           "overlapping spu_ls_write32 store invalidates (SPU_LS_NO_PROBES)");
        stage(&ctx, 66, s_codeB, sizeof s_codeB, base, 1);
    }

    /* 8b. Per-context ownership: another context (different program / image)
     * is never served this context's plugin and cannot poison its verdict. */
    {
        static spu_context other;
        spu_context_init(&other, (uint32_t)1);
        other.image_id = 2;
        other.policy_mode = 1;
        uint32_t base = 0x26000, cs = base + CODE_VA;
        stage(&ctx, 66, s_codeB, sizeof s_codeB, base, 1);
        memset(other.ls + cs, 0xCC, sizeof s_codeB);
        ck(spu_fmod_resolve(&ctx, base + 0xA8) == lifted_good,
           "multi-context: owner context is served");
        spu_fmod_fn ofn = NULL;
        ck(spu_fmod_resolve(&other, base + 0xA8) == NULL,
           "multi-context: other context with different LS is not served");
        ck(spu_fmod_dispatch(&other, base + 0xA8, &ofn) == 0 && ofn == NULL,
           "multi-context: other context dispatch refuses (no cross-context serve)");
        ck(spu_fmod_instance_count(&other) == 0,
           "multi-context: other context owns no instances");
        other.ls[cs + 0x20] ^= 0xFF;
        ck(spu_fmod_resolve(&other, base + 0xA8) == NULL,
           "multi-context: mismatching LS in other context refused");
        ck(spu_fmod_resolve(&ctx, base + 0xA8) == lifted_good,
           "multi-context: other context's mismatch cannot poison owner verdict");
    }

    /* 8c. Unaligned 4-byte store straddling the global range lo (code_start):
     * the packed range guard must test the full [lsa, lsa+4) span, not just
     * the start byte, or it bypasses invalidation. */
    {
        uint32_t base = 0x10000, cs = base + CODE_VA;
        stage(&ctx, 65, s_codeA, sizeof s_codeA, base, 1);
        ck(spu_fmod_resolve(&ctx, base + ENTRY_NAT) == lifted_good,
           "unaligned-boundary setup: A served at range lo");
        spu_ls_write32(&ctx, cs - 2u, 0x11223344u);
        ck(spu_fmod_resolve(&ctx, base + ENTRY_NAT) == NULL,
           "spu_ls_write32 straddling range lo invalidates the cached verdict");
        stage(&ctx, 65, s_codeA, sizeof s_codeA, base, 1);
        ck(spu_fmod_resolve(&ctx, base + ENTRY_NAT) == lifted_good,
           "unaligned-boundary restore: A served again");
    }

    }

    /* 9. Runtime-namespace image ids are refused at registration. */
    {
        uint64_t sig = spu_fmod_signature_fp(s_codeE, sizeof s_codeE);
        uint64_t gate = spu_workload_fingerprint(s_codeE, sizeof s_codeE);
        spu_fmod_register_plugin(SPU_RESOLVER_ONLY_IMAGE_ID, CODE_VA,
                                 sizeof s_codeE, sig, gate, "reserved_ns");
        spu_fmod_begin_register(SPU_RESOLVER_ONLY_IMAGE_ID);
        spu_fmod_register_function(ENTRY_NAT, lifted_good);
        uint32_t base = 0x33000;
        stage(&ctx, SPU_RESOLVER_ONLY_IMAGE_ID, s_codeE, sizeof s_codeE, base, 1);
        ck(spu_fmod_resolve(&ctx, base + ENTRY_NAT) == NULL,
           "runtime-namespace id (< 64) is refused even when its bytes match");
    }

    /* 10. Allowlist and dispatch cap knobs. */
    if (spu_fmod_only_count()) {
        ck(spu_fmod_allow(65) == 1, "allowlist: listed image allowed");
        ck(spu_fmod_allow(9999) == 0, "allowlist: unlisted image refused");
        uint32_t base = 0x10000;
        stage(&ctx, 65, s_codeA, sizeof s_codeA, base, 1);
        stage(&ctx, 66, s_codeB, sizeof s_codeB, 0x26000, 1);
        ck(spu_fmod_resolve(&ctx, base + ENTRY_NAT) == lifted_good,
           "allowlist: listed image is served");
        ck(spu_fmod_resolve(&ctx, 0x26000 + 0xA8) == NULL,
           "allowlist: unlisted image goes to the interpreter");
    }
    if (!spu_fmod_cap_hit() && spu_fmod_max_lifted() != 0) {
        /* MAX pass: nothing has dispatched yet; serve until the cap. */
        uint32_t base = 0x10000;
        stage(&ctx, 65, s_codeA, sizeof s_codeA, base, 1);
        unsigned long long before = spu_fmod_counter(0);
        int served = 0;
        for (int i = 0; i < 8; i++) {
            spu_fmod_fn fn = NULL;
            int r = spu_fmod_dispatch(&ctx, base + ENTRY_NAT, &fn);
            if (r == 1 && fn) served++;
        }
        ck(served == (int)spu_fmod_max_lifted(), "cap: exactly MAX lifted dispatches served");
        ck(spu_fmod_counter(0) - before == (unsigned long long)served,
           "cap: lifted counter matches served dispatches");
        spu_fmod_fn fn = NULL;
        ck(spu_fmod_cap_hit() && spu_fmod_dispatch(&ctx, base + ENTRY_NAT, &fn) == 0,
           "cap: after MAX the interpreter keeps it");
        ck(spu_fmod_resolve(&ctx, base + ENTRY_NAT) == NULL,
           "cap: resolve also refuses after MAX");
    }

    /* 11. Self-check path (PS3_FMOD_LIFT_VERIFY > 0). */
    if (spu_fmod_verify_count()) {
        /* Matching lifted function: first N calls verify via the interpreter,
         * then the lifted function is trusted. */
        uint32_t base = 0x28000;
        stage(&ctx, 65, s_codeA, sizeof s_codeA, base, 1);
        unsigned long long v0 = spu_fmod_counter(3);
        unsigned long long i0 = spu_fmod_counter(1);
        unsigned long long l0 = spu_fmod_counter(0);
        uint32_t gpr0 = 0x3F800;
        unsigned n = spu_fmod_verify_count();
        unsigned steps = n <= 4 ? n : 4;
        int all_handled = 1;
        for (unsigned k = 0; k < steps; k++) {
            ctx.gpr[0]._u32[0] = gpr0;
            ctx.gpr[3]._u32[0] = 0xDEAD;
            spu_fmod_fn fn = NULL;
            int r = spu_fmod_dispatch(&ctx, base + ENTRY_NAT, &fn);
            if (r != 2 || ctx.gpr[3]._u32[0] != 0x1111) all_handled = 0;
        }
        ck(all_handled, "verify: self-check runs interpreter on real ctx and matches lifted");
        ck(spu_fmod_counter(3) - v0 == steps, "verify: verified counter increments per check");
        ck(spu_fmod_counter(1) - i0 == steps, "verify: verified calls count as interp");
        if (n == 1) {
            ctx.gpr[0]._u32[0] = gpr0;
            spu_fmod_fn fn = NULL;
            int r = spu_fmod_dispatch(&ctx, base + ENTRY_NAT, &fn);
            ck(r == 1 && fn == lifted_good && spu_fmod_counter(0) - l0 == 1,
               "verify: after the budget the lifted function is trusted");
        }
        ck(!spu_fmod_plugin_disabled(65), "verify: matching plugin stays enabled");

        /* Deliberately wrong lifted function -> mismatch, plugin disabled. */
        uint32_t pbase = 0x2A000;
        stage(&ctx, 68, s_codeD, sizeof s_codeD, pbase, 1);
        unsigned long long m0 = spu_fmod_counter(2);
        ctx.gpr[0]._u32[0] = gpr0;
        ctx.gpr[3]._u32[0] = 0xDEAD;
        spu_fmod_fn fn = NULL;
        int r = spu_fmod_dispatch(&ctx, pbase + ENTRY_NAT, &fn);
        ck(r == 2 && ctx.gpr[3]._u32[0] == 0x1111,
           "verify: mismatch keeps the interpreter result on the real context");
        ck(spu_fmod_counter(2) - m0 == 1, "verify: mismatch counter increments");
        ck(spu_fmod_plugin_disabled(68) == 1, "verify: mismatching plugin is disabled permanently");
        ctx.gpr[0]._u32[0] = gpr0;
        r = spu_fmod_dispatch(&ctx, pbase + ENTRY_NAT, &fn);
        ck(r == 0 && spu_fmod_plugin_disabled(68) == 1,
           "verify: disabled plugin stays on the interpreter");
    }

    /* 12. Knob accessors match the environment (read once, cached). */
    const char* hb = getenv("PS3_FMOD_LIFT_HEARTBEAT");
    unsigned want_hb = (hb && *hb) ? (unsigned)strtol(hb, 0, 0) : 0;
    ck(spu_fmod_heartbeat() == want_hb, "heartbeat knob is read once and cached");
    const char* vf = getenv("PS3_FMOD_LIFT_VERIFY");
    unsigned want_vf = (vf && *vf) ? (unsigned)strtol(vf, 0, 0) : 0;
    ck(spu_fmod_verify_count() == want_vf, "verify knob is read once and cached");
    const char* cf = getenv("PS3_FMOD_LIFT_CONFIRM");
    int want_cf = (cf && *cf) ? (strtol(cf, 0, 0) != 0) : 1;
    ck(spu_fmod_confirm_required() == want_cf, "confirm knob matches the environment");

    (void)s_interp_calls;
    printf("fmod-gate-test: %d checks, %d fail\n", checks, fails);
    return fails ? 1 : 0;
}
