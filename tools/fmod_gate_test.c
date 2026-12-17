/* Synthetic gate test for the opt-in FMOD plugin lift path
 * (docker/patches/ps3recomp-lbp-fmodlift.patch, run by `make fmod-gate-test`).
 *
 * No game data: every byte here is a synthetic pattern. The test drives the byte
 * equality gate directly, without a running guest, and checks the safety property
 * the gate exists for -- a lookup must never serve a function from a program whose
 * bytes are not the bytes that were lifted:
 *   1. knob off: the hook is inert (nothing resolved, nothing counted);
 *   2. bytes at the recorded base differ from the lifted bytes -> refused;
 *   3. addresses outside a plugin's region are not claimed by it;
 *   4. byte-equal at the recorded base -> allowed;
 *   5. a partial write inside the region drops the cached verdict (the game patches
 *      words in local store after the copy);
 *   6. the gate re-evaluates after a full-segment copy restores the lifted bytes;
 *   7. the same bytes landing at a DIFFERENT base are not served by that lift.
 *
 * Only spu_workload_fingerprint() and the gate are exercised, so the runner links
 * with unresolved symbols ignored; see docker/scripts/fmod-gate-test.sh. The runner
 * runs the test three times: knob unset, knob "0" (must be off, like every other knob),
 * knob "1".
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

int main(void)
{
    static spu_context ctx;
    ctx.ls = ctx.ls_store;

    /* One synthetic plugin: 64 bytes lifted at LS 0x25000, bytes seeded 1. */
    uint8_t buf[64];
    for (size_t i = 0; i < 64; i++) buf[i] = (uint8_t)((7 + (int)i * 13) & 0xFF);
    spu_fmod_register_plugin(2, 0x25000, 64, spu_workload_fingerprint(buf, 64), "synthetic_plugin");

    if (!spu_fmod_lift_on()) {
        fill(&ctx, 0x25000, 64, 1);
        ck(spu_fmod_resolve(&ctx, 0x25010) == NULL, "knob off: no lifted resolve");
        spu_fmod_count_interp(&ctx, 0x25010);   /* must print nothing */
        printf("fmod-gate-test: %d checks, %d fail (knob off pass)\n", checks, fails);
        return fails ? 1 : 0;
    }

    fill(&ctx, 0x25000, 64, 2);                 /* bytes that are NOT what was lifted */
    ck(spu_fmod_resolve(&ctx, 0x25010) == NULL, "gate: byte mismatch at recorded base refuses");
    spu_fmod_count_interp(&ctx, 0x25010);
    ck(spu_fmod_resolve(&ctx, 0x1000) == NULL, "gate: address outside the plugin region ignored");

    fill(&ctx, 0x25000, 64, 1);                 /* the bytes that were lifted */
    spu_fmod_note_get(&ctx, 0x25000, 64);
    ck(spu_fmod_resolve(&ctx, 0x25010) != NULL, "gate: byte-equal at recorded base allows dispatch");

    ctx.ls[0x25020] = 0xEE;                     /* game patches a word inside the region */
    spu_fmod_note_get(&ctx, 0x25020, 16);
    ck(spu_fmod_resolve(&ctx, 0x25010) == NULL, "gate: partial overwrite invalidates cached verdict");

    fill(&ctx, 0x25000, 64, 1);                 /* full-segment copy restores the lifted bytes */
    spu_fmod_note_get(&ctx, 0x25000, 64);
    ck(spu_fmod_resolve(&ctx, 0x25010) != NULL, "gate: re-evaluated after the region is restored");

    fill(&ctx, 0x26000, 64, 1);                 /* same bytes, a different base */
    spu_fmod_note_get(&ctx, 0x26000, 64);
    ck(spu_fmod_resolve(&ctx, 0x26010) == NULL, "gate: same bytes at a different base are not served");

    printf("fmod-gate-test: %d checks, %d fail (knob on pass)\n", checks, fails);
    return fails ? 1 : 0;
}
