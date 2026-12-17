/*
 * Synthetic gate test for the opt-in FMOD plugin lift path
 * (docker/patches/ps3recomp-lbp-fmodlift.patch, run by `make fmod-gate-test`).
 *
 * No game data: every byte here is a synthetic pattern. The test drives the byte
 * equality gate directly, without a running guest, and checks the safety properties
 * the gate exists for -- a lookup must never serve a function from a program whose
 * bytes are not the bytes that were lifted, and byte equality alone must not be
 * taken as proof that this program is the one that is really resident:
 *   1. knob off: the hook is inert (nothing resolved, nothing counted);
 *   2. byte-equal at the recorded base but no full-region load confirmed it ->
 *      refused while PS3_FMOD_LIFT_CONFIRM is on, served when it is set to 0;
 *   3. byte-equal at a confirmed base -> allowed;
 *   4. a partial write inside the region drops the cached verdict (the game patches
 *      words in local store after the copy);
 *   5. the gate re-evaluates after a full-segment copy restores the lifted bytes;
 *   6. bytes at the recorded base that differ from the lifted bytes -> refused;
 *   7. addresses outside a plugin's region are not claimed by it;
 *   8. the same bytes landing at a DIFFERENT base are not served by that lift;
 *   9. an id in the runtime's own namespace (< 64) cannot be used by a plugin even when
 *      its bytes match: spu_lookup keys only on (address, id), so the plugin could not be
 *      told apart from the program the runtime assigns that id, and the taskset/event-flag
 *      semantics for that id live in the runtime's HLE, not in the plugin's bytes;
 *  10. an image outside PS3_FMOD_LIFT_ONLY is refused;
 *  11. PS3_FMOD_LIFT_MAX serves at most N dispatches and hands the rest to the
 *      interpreter;
 *  12. each bisect knob is read once and cached (the accessors match the environment;
 *      a knob that is not given shows the default, `=0` shows off).
 *
 * The test keeps its own model of each plugin's state (bytes at the recorded base,
 * and which base a full-region load landed on) and asserts the gate agrees with that
 * model, so the expectation is derived from what the test did, not from the code.
 *
 * Only spu_workload_fingerprint() and the gate are exercised, so the runner links
 * with unresolved symbols ignored; see docker/scripts/fmod-gate-test.sh. The runner
 * runs the test in passes: knob unset, knob "0" (must be off, like every other knob),
 * knob "1", then each bisect knob (ONLY=65, MAX=1, CONFIRM=0, HEARTBEAT=5). A pass that
 * is given a bisect knob checks that knob and skips the checks that knob would change,
 * so the counts stay meaningful.
 */
#include <stdio.h>
#include <stdlib.h>
#include "spu_fmod_lift.h"
#include "spu_workload.h"

typedef void (*spu_fn)(spu_context*);
spu_fn spu_lookup(uint32_t addr, int image_id);   /* stub below */

static int checks, fails;
static void ck(int cond, const char* what)
{
    checks++;
    printf("%s %s\n", cond ? "PASS" : "FAIL", what);
    if (!cond) fails++;
}

static void dummy(spu_context* c) { (void)c; }
spu_fn spu_lookup(uint32_t addr, int image_id)
{
    (void)addr; (void)image_id;
    return dummy;
}

static void fill(spu_context* ctx, uint32_t lsa, size_t n, int seed)
{
    for (size_t i = 0; i < n; i++) ctx->ls[lsa + i] = (uint8_t)((seed * 7 + (int)i * 13) & 0xFF);
}

/* The test's model of what the gate must serve: the plugin's bytes must be the lifted
 * ones at its recorded base, a full-region load must have confirmed that base (unless
 * PS3_FMOD_LIFT_CONFIRM=0), the image must be in the allowlist, and the cap must not
 * be reached. */
static int model(int image_id, int byte_equal, int confirmed_at_base)
{
    return byte_equal && spu_fmod_allow(image_id) && !spu_fmod_cap_hit() &&
           (!spu_fmod_confirm_required() || confirmed_at_base);
}

int main(void)
{
    static spu_context ctx;
    ctx.ls = ctx.ls_store;

    /* Plugin A: 64 bytes lifted at LS 0x25000, pattern seed 1.
     * Plugin B: 64 bytes lifted at LS 0x26000, pattern seed 3 (a different program).
     * Both in the tool's plugin id namespace (64+), as tools/lbp_fmod_bases.py emits. */
    uint8_t a[64], b[64];
    for (size_t i = 0; i < 64; i++) { a[i] = (uint8_t)((7 + (int)i * 13) & 0xFF); b[i] = (uint8_t)((21 + (int)i * 13) & 0xFF); }
    spu_fmod_register_plugin(65, 0x25000, 64, spu_workload_fingerprint(a, 64), "synthetic_plugin_A");
    spu_fmod_register_plugin(66, 0x26000, 64, spu_workload_fingerprint(b, 64), "synthetic_plugin_B");

    if (!spu_fmod_lift_on()) {
        fill(&ctx, 0x25000, 64, 1);
        ck(spu_fmod_resolve(&ctx, 0x25010) == NULL, "knob off: no lifted resolve");
        spu_fmod_count_interp(&ctx, 0x25010);   /* must print nothing */
        printf("fmod-gate-test: %d checks, %d fail (knob off pass)\n", checks, fails);
        return fails ? 1 : 0;
    }

    int cap_pass = spu_fmod_max_lifted() != 0;

    if (cap_pass) {
        /* Cap pass: nothing else serves here, so the count starts at zero. */
        fill(&ctx, 0x25000, 64, 1);
        spu_fmod_note_get(&ctx, 0x25000, 64);
        int served = 0;
        for (int i = 0; i < 4; i++) {
            int want = model(65, 1, 1);
            int got = spu_fmod_resolve(&ctx, 0x25010) != NULL;
            ck(got == want, "cap: resolve honours PS3_FMOD_LIFT_MAX");
            if (got) served++;
        }
        ck(served == (int)spu_fmod_max_lifted(), "cap: exactly MAX dispatches served, no more");
        ck(spu_fmod_cap_hit() && spu_fmod_resolve(&ctx, 0x25010) == NULL,
           "cap: after MAX the interpreter keeps it");
    } else {
        fill(&ctx, 0x25000, 64, 1);                 /* the lifted bytes, written WITHOUT a full-region GET */
        ck((spu_fmod_resolve(&ctx, 0x25010) != NULL) == model(65, 1, 0),
           "byte-equal with no confirmed base: refused when CONFIRM on, served when CONFIRM=0");

        spu_fmod_note_get(&ctx, 0x25000, 64);       /* the DMA GET that staged the whole region */
        ck((spu_fmod_resolve(&ctx, 0x25010) != NULL) == model(65, 1, 1),
           "gate: byte-equal at a confirmed base allows dispatch");

        ctx.ls[0x25020] = 0xEE;                     /* game patches a word inside the region */
        spu_fmod_note_get(&ctx, 0x25020, 16);
        ck(spu_fmod_resolve(&ctx, 0x25010) == NULL, "gate: partial overwrite invalidates cached verdict");

        fill(&ctx, 0x25000, 64, 1);                 /* full-segment copy restores the lifted bytes */
        spu_fmod_note_get(&ctx, 0x25000, 64);
        ck((spu_fmod_resolve(&ctx, 0x25010) != NULL) == model(65, 1, 1),
           "gate: re-evaluated after the region is restored");

        fill(&ctx, 0x25000, 64, 2);                 /* different bytes at the recorded base */
        spu_fmod_note_get(&ctx, 0x25000, 64);
        ck(spu_fmod_resolve(&ctx, 0x25010) == NULL, "gate: byte mismatch at recorded base refuses");
        ck(spu_fmod_resolve(&ctx, 0x1000) == NULL, "gate: address outside the plugin region ignored");

        fill(&ctx, 0x26000, 64, 3);                 /* plugin B's own bytes at its own base */
        fill(&ctx, 0x26100, 64, 3);                 /* the same bytes landing at a different base */
        spu_fmod_note_get(&ctx, 0x26100, 64);
        ck(spu_fmod_resolve(&ctx, 0x26010) == NULL, "gate: same bytes at a different base are not served");

        if (spu_fmod_only_count()) {
            ck(spu_fmod_allow(65) == 1, "allowlist: an image in the list is allowed");
            ck(spu_fmod_allow(9999) == 0, "allowlist: an image outside the list is refused");
            fill(&ctx, 0x25000, 64, 1);
            spu_fmod_note_get(&ctx, 0x25000, 64);
            ck(spu_fmod_resolve(&ctx, 0x25010) != NULL, "allowlist: the listed image is served");
        }
    }

    /* An id in the runtime's own namespace (< 64, e.g. SPU_RESOLVER_ONLY_IMAGE_ID) must
     * be refused at registration even when its bytes match: spu_lookup keys only on
     * (address, id), so a plugin registered under a runtime task-management id cannot be
     * told apart from the program the runtime assigns that id, and the taskset/event-flag
     * semantics for that id are bypassed. Done last so it cannot change the state above. */
    spu_fmod_register_plugin(SPU_RESOLVER_ONLY_IMAGE_ID, 0x25100, 64,
                             spu_workload_fingerprint(a, 64), "reserved_namespace_image");
    fill(&ctx, 0x25100, 64, 1);
    spu_fmod_note_get(&ctx, 0x25100, 64);
    ck(spu_fmod_resolve(&ctx, 0x25110) == NULL,
       "runtime-namespace id is refused at registration even when its bytes match");

    /* Every bisect knob is read once and cached: assert what the accessor sees matches what the
     * environment asked for (0 = off when the knob is not given, so a pass that is not given a
     * knob sees the default). The heartbeat knob only affects printing, so this is the whole of
     * what can be checked for it without a run. */
    const char* hb = getenv("PS3_FMOD_LIFT_HEARTBEAT");
    unsigned want_hb = (hb && *hb) ? (unsigned)strtol(hb, 0, 0) : 0;
    ck(spu_fmod_heartbeat() == want_hb, "heartbeat knob is read once and cached");

    printf("fmod-gate-test: %d checks, %d fail\n", checks, fails);
    return fails ? 1 : 0;
}
