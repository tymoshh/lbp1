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
 *      patch 39 replay: guest memory changed after the reference GET (models
 *      the call's own PUT / another thread) still passes because the shadow
 *      replays the captured bytes, while a corrupted lifted function that
 *      consumes the same replayed GET data is still detected; a GETLLAR +
 *      PUTLLC sequence replays the line and the reference's PUTLLC success
 *      outcome even after the guest line changes post-reference; RDEC
 *      (SPU_RdDec/EventStat) reads are replayed with a channel-sequence guard
 *      and an extra/reordered RdDec read is still a mismatch; the pairing
 *      guards reject extra/missing/reordered/mis-sized GETs and wrong
 *      EA/LSA/tag even with unchanged guest data (live-fallback path linked
 *      against runtime/platform/win32_compat.c); isolated negatives test the
 *      EventStat pre-read state guard alone (direct event_status flip) and
 *      the WrEventAck/WrEventMask wrch log guard alone (extra non-pending
 *      ack), plus >64-ack overflow inconclusive + refunded slot;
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

/* Patch-39 replay fixture: the reference interpreter stub simulates an MFC
 * command (capture before, LS result after) and changes live guest memory
 * after the reference read, modelling the call's own later PUT or another
 * host thread. A shadow that re-read live guest RAM would mismatch. */
uint8_t* vm_base;
static int s_ref_sim;              /* 0 none, 1 plain GET, 2 GETLLAR+PUTLLC, 3 time reads, 4 two GETs, 5 event plain, 6 ack overflow */
static int s_ref_no_mutate;        /* adversarial guard tests: leave live guest RAM unchanged */
static uint32_t s_ref_get_lsa, s_ref_get_ea, s_ref_get_size;
static uint32_t s_get2_lsa[2], s_get2_ea[2];
static uint32_t s_ref_dec_value = 0x12345678u;
static uint32_t s_ref_event_init = 0x00000401u;   /* bit 10 + bit 0 pending */
static uint32_t s_ref_evstat_value = 0x00000001u; /* after legitimate 0x400 ack */
static void shadow_mfc_stage(spu_context* ctx, uint32_t lsa, uint32_t eal,
                             uint32_t size, uint32_t tag, uint32_t cmd);
#define REPLAY_GET_OFF   0x200u
#define REPLAY_GET_EA    0x3000u
#define REPLAY_GET_SIZE  32u
#define ATOM_EA          0x1000u

static void ref_sim_plain_get(spu_context* ctx)
{
    uint32_t lsa = s_ref_get_lsa & SPU_LS_MASK;
    ctx->mfc_lsa = s_ref_get_lsa;
    ctx->mfc_eah = 0;
    ctx->mfc_eal = s_ref_get_ea;
    ctx->mfc_size = s_ref_get_size;
    ctx->mfc_tag = 0;
    spu_fmod_verify_capture_cmd(ctx, MFC_GET_CMD);
    memcpy(ctx->ls + lsa, vm_base + s_ref_get_ea, s_ref_get_size);
    if (!s_ref_no_mutate)
        for (uint32_t i = 0; i < s_ref_get_size; i++)
            vm_base[s_ref_get_ea + i] ^= 0x5Au;   /* guest moves after reference read */
    spu_fmod_verify_note_get(ctx, s_ref_get_lsa, s_ref_get_size);
}

static void ref_sim_two_gets(spu_context* ctx)
{
    for (int i = 0; i < 2; i++) {
        uint32_t lsa = s_get2_lsa[i] & SPU_LS_MASK;
        ctx->mfc_lsa = s_get2_lsa[i];
        ctx->mfc_eah = 0;
        ctx->mfc_eal = s_get2_ea[i];
        ctx->mfc_size = REPLAY_GET_SIZE;
        ctx->mfc_tag = 0;
        spu_fmod_verify_capture_cmd(ctx, MFC_GET_CMD);
        memcpy(ctx->ls + lsa, vm_base + s_get2_ea[i], REPLAY_GET_SIZE);
        if (!s_ref_no_mutate)
            for (uint32_t j = 0; j < REPLAY_GET_SIZE; j++)
                vm_base[s_get2_ea[i] + j] ^= 0x33u;
        spu_fmod_verify_note_get(ctx, s_get2_lsa[i], REPLAY_GET_SIZE);
    }
}

/* Reference time/host-state reads: RdDec is host-clock derived and EventStat
 * snapshots both pre- and post-read event/reservation state; the shadow must
 * replay both and must match the pre-read state before applying the post. */
static void ref_sim_event_wrch(spu_context* ctx, uint32_t channel, uint32_t value)
{
    spu_fmod_verify_note_event_wrch(ctx, channel, value);
    if (channel == SPU_WrEventAck) ctx->event_status &= ~value;
    else if (channel == SPU_WrEventMask) ctx->event_mask = value;
}

static void ref_sim_time_reads(spu_context* ctx)
{
    spu_fmod_verify_note_rdch(ctx, SPU_RdDec, s_ref_dec_value,
                              ctx->event_status, ctx->resv_valid ? 1u : 0u);
    /* legitimate ack of bit 10 (the 0x400 event), leaving bit 0 pending */
    ref_sim_event_wrch(ctx, SPU_WrEventAck, 0x400u);
    spu_fmod_verify_note_rdch(ctx, SPU_RdEventStat, ctx->event_status,
                              ctx->event_status, ctx->resv_valid ? 1u : 0u);
}

/* Reference EventStat-only read (no ack): reviewer wrong-WrEventAck probe. */
static void ref_sim_event_plain(spu_context* ctx)
{
    uint32_t pre = ctx->event_status;
    uint32_t prv = ctx->resv_valid ? 1u : 0u;
    spu_fmod_verify_note_rdch(ctx, SPU_RdEventStat, pre, pre, prv);
}

/* Reference 70 zero acks (event-wrch log overflows 64) then one EventStat. */
static void ref_sim_ack_overflow(spu_context* ctx)
{
    for (int i = 0; i < 70; i++)
        spu_fmod_verify_note_event_wrch(ctx, SPU_WrEventAck, 0u);
    uint32_t pre = ctx->event_status;
    uint32_t prv = ctx->resv_valid ? 1u : 0u;
    spu_fmod_verify_note_rdch(ctx, SPU_RdEventStat, pre, pre, prv);
}

static void adv_finish(spu_context* ctx)
{
    ctx->gpr[3]._u32[0] = s_interp_gpr3;
    ctx->pc = ctx->gpr[0]._u32[0] & SPU_LS_MASK;
}
static void adv_extra_get(spu_context* ctx)
{
    shadow_mfc_stage(ctx, ctx->ls_base + REPLAY_GET_OFF, REPLAY_GET_EA, REPLAY_GET_SIZE, 0, MFC_GET_CMD);
    shadow_mfc_stage(ctx, ctx->ls_base + REPLAY_GET_OFF, REPLAY_GET_EA, REPLAY_GET_SIZE, 0, MFC_GET_CMD);
    adv_finish(ctx);
}
static void adv_missing_get(spu_context* ctx) { adv_finish(ctx); }
static void adv_wrong_ea(spu_context* ctx)
{
    shadow_mfc_stage(ctx, ctx->ls_base + REPLAY_GET_OFF, REPLAY_GET_EA + 0x100, REPLAY_GET_SIZE, 0, MFC_GET_CMD);
    adv_finish(ctx);
}
static void adv_wrong_lsa(spu_context* ctx)
{
    shadow_mfc_stage(ctx, ctx->ls_base + REPLAY_GET_OFF + 0x10, REPLAY_GET_EA, REPLAY_GET_SIZE, 0, MFC_GET_CMD);
    adv_finish(ctx);
}
static void adv_wrong_size(spu_context* ctx)
{
    shadow_mfc_stage(ctx, ctx->ls_base + REPLAY_GET_OFF, REPLAY_GET_EA, 16, 0, MFC_GET_CMD);
    adv_finish(ctx);
}
static void adv_wrong_tag(spu_context* ctx)
{
    shadow_mfc_stage(ctx, ctx->ls_base + REPLAY_GET_OFF, REPLAY_GET_EA, REPLAY_GET_SIZE, 1, MFC_GET_CMD);
    adv_finish(ctx);
}
static void adv_reordered(spu_context* ctx)
{
    shadow_mfc_stage(ctx, ctx->ls_base + REPLAY_GET_OFF + 0x20, REPLAY_GET_EA + 0x100, REPLAY_GET_SIZE, 0, MFC_GET_CMD);
    shadow_mfc_stage(ctx, ctx->ls_base + REPLAY_GET_OFF, REPLAY_GET_EA, REPLAY_GET_SIZE, 0, MFC_GET_CMD);
    adv_finish(ctx);
}

static void ref_sim_atomic_ops(spu_context* ctx)
{
    uint32_t lsa = s_ref_get_lsa & SPU_LS_MASK;
    ctx->mfc_lsa = s_ref_get_lsa;
    ctx->mfc_eah = 0;
    ctx->mfc_eal = ATOM_EA;
    ctx->mfc_size = MFC_ATOMIC_LINE;
    ctx->mfc_tag = 0;
    /* GETLLAR: line -> LS, reservation set, stat 4 */
    spu_fmod_verify_capture_cmd(ctx, MFC_GETLLAR_CMD);
    memcpy(ctx->ls + lsa, vm_base + ATOM_EA, MFC_ATOMIC_LINE);
    memcpy(ctx->resv_line, ctx->ls + lsa, MFC_ATOMIC_LINE);
    ctx->resv_ea = ATOM_EA;
    ctx->resv_valid = 1;
    ctx->atomic_stat = 4;
    ctx->dbg_getllar++;
    spu_fmod_verify_note_atomic(ctx, MFC_GETLLAR_CMD);
    /* PUTLLC succeeds against the reservation snapshot, writes guest RAM */
    spu_fmod_verify_capture_cmd(ctx, MFC_PUTLLC_CMD);
    memcpy(vm_base + ATOM_EA, ctx->ls + lsa, MFC_ATOMIC_LINE);
    ctx->resv_valid = 0;
    ctx->atomic_stat = 0;
    spu_fmod_verify_note_atomic(ctx, MFC_PUTLLC_CMD);
    /* The committed line changes right after the reference pass: a shadow
     * that re-evaluated PUTLLC against live RAM would report failure (stat 1). */
    for (uint32_t i = 0; i < MFC_ATOMIC_LINE; i++)
        vm_base[ATOM_EA + i] ^= 0xA5u;
}

uint32_t spu_interp_run_until_budget(spu_context* ctx, uint32_t start_lsa,
                                     uint32_t stop_lsa, uint64_t max_steps,
                                     int no_rejoin, int* exceeded)
{
    (void)start_lsa; (void)max_steps; (void)no_rejoin;
    if (exceeded) *exceeded = 0;
    s_interp_calls++;
    if (s_ref_sim == 1) ref_sim_plain_get(ctx);
    else if (s_ref_sim == 2) ref_sim_atomic_ops(ctx);
    else if (s_ref_sim == 3) ref_sim_time_reads(ctx);
    else if (s_ref_sim == 4) ref_sim_two_gets(ctx);
    else if (s_ref_sim == 5) ref_sim_event_plain(ctx);
    else if (s_ref_sim == 6) ref_sim_ack_overflow(ctx);
    if (s_ref_sim == 3) {
        ctx->gpr[3]._u32[0] = s_ref_dec_value;
        ctx->gpr[4]._u32[0] = ctx->event_status;
    } else if (s_ref_sim == 5 || s_ref_sim == 6) {
        ctx->gpr[3]._u32[0] = ctx->event_status;
    } else {
        ctx->gpr[3]._u32[0] = s_interp_gpr3;
    }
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
/* Entry whose work happens after a trampoline hop, like the real image-86
 * entry 0x252F8 -> 0x180: the self-check shadow must drain it even when the
 * caller's pre-entry status is not RUNNING (the reference interpreter
 * normalizes status to RUNNING on entry). */
static void lifted_tramp_helper(spu_context* ctx)
{
    ctx->gpr[3]._u32[0] = 0x1111;
    ctx->pc = ctx->gpr[0]._u32[0] & SPU_LS_MASK;
}
static void lifted_tramp_entry(spu_context* ctx)
{
    ctx->pc = (ctx->ls_base + 0x98u) & SPU_LS_MASK;
    g_spu_trampoline_fn = lifted_tramp_helper;
}
static void lifted_bad(spu_context* ctx)
{
    ctx->gpr[3]._u32[0] = 0x2222;      /* deliberate mismatch vs interpreter */
    ctx->pc = ctx->gpr[0]._u32[0] & SPU_LS_MASK;
}

static void shadow_mfc_stage(spu_context* ctx, uint32_t lsa, uint32_t eal,
                             uint32_t size, uint32_t tag, uint32_t cmd)
{
    u128 v;
    memset(&v, 0, sizeof v);
    v._u32[0] = lsa;  spu_fmod_shadow_wrch(ctx, MFC_LSA, v);
    v._u32[0] = 0;    spu_fmod_shadow_wrch(ctx, MFC_EAH, v);
    v._u32[0] = eal;  spu_fmod_shadow_wrch(ctx, MFC_EAL, v);
    v._u32[0] = size; spu_fmod_shadow_wrch(ctx, MFC_Size, v);
    v._u32[0] = tag;  spu_fmod_shadow_wrch(ctx, MFC_TagID, v);
    v._u32[0] = cmd;  spu_fmod_shadow_wrch(ctx, MFC_Cmd, v);
}

/* Good lifted consumer of a plain GET: stages the same GET command and uses
 * the shadow LS result. Replay must feed it the reference's bytes although
 * live guest RAM changed after the reference pass. */
static void lifted_get_good(spu_context* ctx)
{
    shadow_mfc_stage(ctx, ctx->ls_base + REPLAY_GET_OFF, REPLAY_GET_EA,
                     REPLAY_GET_SIZE, 0, MFC_GET_CMD);
    ctx->gpr[3]._u32[0] = 0x1111;
    ctx->pc = ctx->gpr[0]._u32[0] & SPU_LS_MASK;
}

/* Corrupted lifted consumer: issues the same replayed GET but then damages one
 * byte of the replayed buffer. Replay must NOT mask this mismatch. */
static void lifted_get_bad(spu_context* ctx)
{
    shadow_mfc_stage(ctx, ctx->ls_base + REPLAY_GET_OFF, REPLAY_GET_EA,
                     REPLAY_GET_SIZE, 0, MFC_GET_CMD);
    ctx->ls[(ctx->ls_base + REPLAY_GET_OFF + 7u) & SPU_LS_MASK] ^= 0xFFu;
    ctx->gpr[3]._u32[0] = 0x1111;
    ctx->pc = ctx->gpr[0]._u32[0] & SPU_LS_MASK;
}

/* Good lifted GETLLAR+PUTLLC sequence: GETLLAR line and reference PUTLLC
 * outcome are replayed even though the guest line changed post-reference. */
static void lifted_atomic_good(spu_context* ctx)
{
    shadow_mfc_stage(ctx, ctx->ls_base + REPLAY_GET_OFF, ATOM_EA,
                     MFC_ATOMIC_LINE, 0, MFC_GETLLAR_CMD);
    shadow_mfc_stage(ctx, ctx->ls_base + REPLAY_GET_OFF, ATOM_EA,
                     MFC_ATOMIC_LINE, 0, MFC_PUTLLC_CMD);
    ctx->gpr[3]._u32[0] = 0x1111;
    ctx->pc = ctx->gpr[0]._u32[0] & SPU_LS_MASK;
}

static uint32_t shadow_rdch_u32(spu_context* ctx, uint32_t channel)
{
    u128 v = spu_fmod_shadow_rdch(ctx, channel);
    return v._u32[0];
}
static void shadow_event_wrch(spu_context* ctx, uint32_t channel, uint32_t value)
{
    u128 v;
    memset(&v, 0, sizeof v);
    v._u32[0] = value;
    spu_fmod_shadow_wrch(ctx, channel, v);
}

/* Good time-input consumer: reads SPU_RdDec, performs the same legitimate
 * WrEventAck(0x400) as the reference, then reads SPU_RdEventStat; replay must
 * return the reference's host-clock/event values and mirror its state. */
static void lifted_time_good(spu_context* ctx)
{
    ctx->gpr[3]._u32[0] = shadow_rdch_u32(ctx, SPU_RdDec);
    shadow_event_wrch(ctx, SPU_WrEventAck, 0x400u);
    ctx->gpr[4]._u32[0] = shadow_rdch_u32(ctx, SPU_RdEventStat);
    ctx->pc = ctx->gpr[0]._u32[0] & SPU_LS_MASK;
}

/* Negative: an extra RdDec read after the matching pair must trip the rdch
 * sequence guard (rdch_count) even though registers/LS match. */
static void lifted_time_extra(spu_context* ctx)
{
    ctx->gpr[3]._u32[0] = shadow_rdch_u32(ctx, SPU_RdDec);
    shadow_event_wrch(ctx, SPU_WrEventAck, 0x400u);
    ctx->gpr[4]._u32[0] = shadow_rdch_u32(ctx, SPU_RdEventStat);
    (void)shadow_rdch_u32(ctx, SPU_RdDec);
    ctx->pc = ctx->gpr[0]._u32[0] & SPU_LS_MASK;
}

/* Negative: reading the time channels in swapped order must trip the
 * per-index channel pairing guard (rdch@i). */
static void lifted_time_reorder(spu_context* ctx)
{
    shadow_event_wrch(ctx, SPU_WrEventAck, 0x400u);
    uint32_t ev = shadow_rdch_u32(ctx, SPU_RdEventStat);
    uint32_t dec = shadow_rdch_u32(ctx, SPU_RdDec);
    ctx->gpr[3]._u32[0] = dec;
    ctx->gpr[4]._u32[0] = ev;
    ctx->pc = ctx->gpr[0]._u32[0] & SPU_LS_MASK;
}

/* Reviewer round-2 probe: a corrupted lifted function acks bit 0 (which the
 * reference did not ack) and then reads EventStat. Without the pre-read state
 * check/wrch log, the post-state replay would erase the wrong ack and this
 * would verify OK; it must MISMATCH and disable the plugin. */
static void lifted_wrong_ack(spu_context* ctx)
{
    shadow_event_wrch(ctx, SPU_WrEventAck, 1u);   /* wrong: reference acks nothing */
    ctx->gpr[3]._u32[0] = shadow_rdch_u32(ctx, SPU_RdEventStat);
    ctx->pc = ctx->gpr[0]._u32[0] & SPU_LS_MASK;
}

/* Advisory isolation 1: direct event_status flip, NO wrch write, so the
 * wrch log matches and only the EventStat pre-read state guard can catch it. */
static void lifted_direct_event_corrupt(spu_context* ctx)
{
    ctx->event_status ^= 1u;
    ctx->gpr[3]._u32[0] = shadow_rdch_u32(ctx, SPU_RdEventStat);
    ctx->pc = ctx->gpr[0]._u32[0] & SPU_LS_MASK;
}

/* Advisory isolation 2: legitimate ack + an extra ack of non-pending bit 2
 * (state unchanged, registers/LS match, pre-read state matches): only the
 * WrEventAck/WrEventMask wrch log compare can catch it. */
static void lifted_extra_nopending_ack(spu_context* ctx)
{
    ctx->gpr[3]._u32[0] = shadow_rdch_u32(ctx, SPU_RdDec);
    shadow_event_wrch(ctx, SPU_WrEventAck, 0x400u);
    shadow_event_wrch(ctx, SPU_WrEventAck, 0x4u);
    ctx->gpr[4]._u32[0] = shadow_rdch_u32(ctx, SPU_RdEventStat);
    ctx->pc = ctx->gpr[0]._u32[0] & SPU_LS_MASK;
}

/* Advisory isolation 3: 70 acks on both passes overflow the 64-entry event
 * wrch log; the call must be inconclusive (no mismatch, no verified). */
static void lifted_ack_overflow(spu_context* ctx)
{
    for (int i = 0; i < 70; i++)
        shadow_event_wrch(ctx, SPU_WrEventAck, 0u);
    ctx->gpr[3]._u32[0] = shadow_rdch_u32(ctx, SPU_RdEventStat);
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
static uint8_t s_codeF[64], s_codeG[64], s_codeR[64], s_codeH[16][64];
static uint8_t s_codeT[64];   /* trampoline-entry status-normalization test */
static uint8_t s_codeBig2[0x6430]; /* second big plugin for mixed-chunk safety */
static uint8_t s_codeBig[0x6430];   /* image-69-size plugin: > one 16 KiB GET */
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
    static uint8_t guest_mem[0x40000];
    vm_base = guest_mem;
    spu_context_init(&ctx, 0);
    ctx.image_id = 4;
    ctx.status = SPU_STATUS_RUNNING;

    fill_pattern(s_codeA, sizeof s_codeA, 1);
    fill_pattern(s_codeB, sizeof s_codeB, 3);
    fill_pattern(s_codeC, sizeof s_codeC, 5);
    fill_pattern(s_codeD, sizeof s_codeD, 7);
    fill_pattern(s_codeE, sizeof s_codeE, 9);
    fill_pattern(s_codeF, sizeof s_codeF, 11);
    fill_pattern(s_codeG, sizeof s_codeG, 13);
    fill_pattern(s_codeR, sizeof s_codeR, 15);
    fill_pattern(s_codeBig, sizeof s_codeBig, 15 * 7 + 1);
    fill_pattern(s_codeBig2, sizeof s_codeBig2, 15 * 7 + 9);
    fill_pattern(s_codeT, sizeof s_codeT, 91);
    for (int i = 0; i < 16; i++)
        fill_pattern(s_codeH[i], sizeof s_codeH[i], 17 + i * 3);

    /* Register metadata + functions for the synthetic plugins. Id 65 = A (good
     * lifted), 66 = B, 67 = C (512-byte segment), 68 = D (bad lifted). */
    reg_plugin(65, s_codeA, sizeof s_codeA, ENTRY_NAT, lifted_good, "synthetic_A");
    reg_plugin(66, s_codeB, sizeof s_codeB, 0xA8, lifted_good, "synthetic_B");
    reg_plugin(67, s_codeC, sizeof s_codeC, ENTRY_NAT, lifted_good, "synthetic_C");
    reg_plugin(68, s_codeD, sizeof s_codeD, ENTRY_NAT, lifted_bad, "synthetic_D");
    reg_plugin(69, s_codeE, sizeof s_codeE, ENTRY_NAT, lifted_get_good, "synthetic_get");
    reg_plugin(70, s_codeF, sizeof s_codeF, ENTRY_NAT, lifted_get_bad, "synthetic_get_bad");
    reg_plugin(71, s_codeG, sizeof s_codeG, ENTRY_NAT, lifted_atomic_good, "synthetic_atomic");
    reg_plugin(72, s_codeH[0], sizeof s_codeH[0], ENTRY_NAT, adv_extra_get, "adv_extra_get");
    reg_plugin(73, s_codeH[1], sizeof s_codeH[1], ENTRY_NAT, adv_missing_get, "adv_missing_get");
    reg_plugin(74, s_codeH[2], sizeof s_codeH[2], ENTRY_NAT, adv_wrong_ea, "adv_wrong_ea");
    reg_plugin(75, s_codeH[3], sizeof s_codeH[3], ENTRY_NAT, adv_wrong_lsa, "adv_wrong_lsa");
    reg_plugin(76, s_codeH[4], sizeof s_codeH[4], ENTRY_NAT, adv_wrong_size, "adv_wrong_size");
    reg_plugin(77, s_codeH[5], sizeof s_codeH[5], ENTRY_NAT, adv_wrong_tag, "adv_wrong_tag");
    reg_plugin(78, s_codeH[6], sizeof s_codeH[6], ENTRY_NAT, adv_reordered, "adv_reordered");
    reg_plugin(79, s_codeH[7], sizeof s_codeH[7], ENTRY_NAT, lifted_time_good, "time_good");
    reg_plugin(80, s_codeH[8], sizeof s_codeH[8], ENTRY_NAT, lifted_time_extra, "time_extra");
    reg_plugin(81, s_codeH[9], sizeof s_codeH[9], ENTRY_NAT, lifted_time_reorder, "time_reorder");
    reg_plugin(82, s_codeH[10], sizeof s_codeH[10], ENTRY_NAT, lifted_wrong_ack, "wrong_ack");
    reg_plugin(83, s_codeH[11], sizeof s_codeH[11], ENTRY_NAT, lifted_direct_event_corrupt, "direct_event_corrupt");
    reg_plugin(84, s_codeH[12], sizeof s_codeH[12], ENTRY_NAT, lifted_extra_nopending_ack, "extra_nopending_ack");
    reg_plugin(85, s_codeH[13], sizeof s_codeH[13], ENTRY_NAT, lifted_ack_overflow, "ack_overflow");
    reg_plugin(86, s_codeBig, sizeof s_codeBig, ENTRY_NAT, lifted_good, "multi_get_big");
    reg_plugin(88, s_codeBig2, sizeof s_codeBig2, ENTRY_NAT, lifted_good, "multi_get_big2");
    reg_plugin(87, s_codeT, sizeof s_codeT, ENTRY_NAT, lifted_tramp_entry, "tramp_status");
    spu_fmod_register_function(0x98, lifted_tramp_helper);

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

    /* 8d. Multi-GET plugin load accumulation (patch 47 lift86): a plugin
     * whose executable segment exceeds MFC_MAX_DMA_SIZE (0x4000) arrives as
     * several GETs; only a complete, signature+gate-verified coverage
     * registers, and a write into a partially loaded range resets it. Each
     * case uses its own fresh context (one instance of image 86 at a time). */
    if (spu_fmod_allow(86)) {
        const uint32_t big_n = sizeof s_codeBig;
        uint32_t b, cs, ob = 0, ocs = 0;
        static spu_context c1, c2, c3, c4;
        spu_context_init(&c1, 0); c1.image_id = 4; c1.status = SPU_STATUS_RUNNING;
        spu_context_init(&c2, 0); c2.image_id = 4; c2.status = SPU_STATUS_RUNNING;
        spu_context_init(&c3, 0); c3.image_id = 4; c3.status = SPU_STATUS_RUNNING;
        spu_context_init(&c4, 0); c4.image_id = 4; c4.status = SPU_STATUS_RUNNING;

        /* Positive: two GETs complete the segment -> registered, served. */
        b = 0x04000; cs = b + CODE_VA;
        put_code(&c1, cs, s_codeBig, big_n);
        spu_fmod_note_get(&c1, cs, 0x4000);          /* first 16 KiB chunk */
        ck(!spu_fmod_instance_for(&c1, 86, &ob, &ocs),
           "multi-GET: partial first chunk does not register the plugin");
        spu_fmod_note_get(&c1, cs + 0x4000, big_n - 0x4000);  /* remainder */
        ck(spu_fmod_instance_for(&c1, 86, &ob, &ocs) && ob == b && ocs == cs,
           "multi-GET: completing GETs register the plugin once complete");
        ck(spu_fmod_resolve(&c1, b + ENTRY_NAT) == lifted_good,
           "multi-GET: completed plugin is served lifted");

        /* Negative: only the first chunk stays interpreted. */
        b = 0x04000; cs = b + CODE_VA;
        put_code(&c2, cs, s_codeBig, big_n);
        spu_fmod_note_get(&c2, cs, 0x4000);
        ck(!spu_fmod_instance_for(&c2, 86, &ob, &ocs),
           "multi-GET: incomplete load stays unregistered");
        ck(!spu_fmod_confirm_required() ||
           spu_fmod_resolve(&c2, b + ENTRY_NAT) == NULL,
           "multi-GET: incomplete load is interpreted (no lifted serve; CONFIRM=1)");
        spu_fmod_note_get(&c2, cs + 0x4000, big_n - 0x4000);
        ck(spu_fmod_instance_for(&c2, 86, &ob, &ocs) && ob == b,
           "multi-GET: same load registers when the tail arrives");

        /* Negative: a direct LS write into a partially loaded segment resets
         * the accumulation, even if the bytes are restored afterwards. */
        b = 0x04000; cs = b + CODE_VA;
        put_code(&c3, cs, s_codeBig, big_n);
        spu_fmod_note_get(&c3, cs, 0x4000);
        u128 keep = spu_ls_read128(&c3, cs + 0x5000);
        u128 tmp = keep; tmp._u32[0] ^= 0x5A5A5A5Au;
        spu_ls_write128(&c3, cs + 0x5000, tmp);      /* reset the tracker */
        spu_ls_write128(&c3, cs + 0x5000, keep);     /* restore bytes */
        spu_fmod_note_get(&c3, cs + 0x4000, big_n - 0x4000);
        ck(!spu_fmod_instance_for(&c3, 86, &ob, &ocs),
           "multi-GET: LS write into partial load resets accumulation");
        ck(!spu_fmod_confirm_required() ||
           spu_fmod_resolve(&c3, b + ENTRY_NAT) == NULL,
           "multi-GET: reset partial load is not served (CONFIRM=1)");

        /* A full single GET still wins (existing path) and clears partials. */
        b = 0x04000; cs = b + CODE_VA;
        put_code(&c4, cs, s_codeBig, big_n);
        spu_fmod_note_get(&c4, cs, 0x4000);
        spu_fmod_note_get(&c4, cs, big_n);
        ck(spu_fmod_instance_for(&c4, 86, &ob, &ocs) && ob == b,
           "multi-GET: full single GET registers and supersedes partial state");

        /* Negative completion gate: every granule covered by valid-looking
         * GETs, but one byte after the 256-byte signature differs from the
         * lifted image. The completion full-segment hash must reject it
         * (mutation M1 removing the check would register -> test FAIL). */
        static spu_context c5, c6, c7, c8, c9, c10;
        spu_context_init(&c5, 0); c5.image_id = 4; c5.status = SPU_STATUS_RUNNING;
        spu_context_init(&c6, 0); c6.image_id = 4; c6.status = SPU_STATUS_RUNNING;
        spu_context_init(&c7, 0); c7.image_id = 4; c7.status = SPU_STATUS_RUNNING;
        spu_context_init(&c8, 0); c8.image_id = 4; c8.status = SPU_STATUS_RUNNING;
        spu_context_init(&c9, 0); c9.image_id = 4; c9.status = SPU_STATUS_RUNNING;
        spu_context_init(&c10, 0); c10.image_id = 4; c10.status = SPU_STATUS_RUNNING;
        b = 0x04000; cs = b + CODE_VA;
        put_code(&c5, cs, s_codeBig, big_n);
        c5.ls[cs + 0x5000] ^= 0xFF;                  /* corrupt in tail chunk */
        spu_fmod_note_get(&c5, cs, 0x4000);
        ck(!spu_fmod_instance_for(&c5, 86, &ob, &ocs),
           "hash gate: corrupted first chunk still tracks as partial");
        spu_fmod_note_get(&c5, cs + 0x4000, big_n - 0x4000);
        ck(!spu_fmod_instance_for(&c5, 86, &ob, &ocs),
           "hash gate: completed coverage with a corrupt byte outside sig does not register");
        ck(!spu_fmod_confirm_required() ||
           spu_fmod_resolve(&c5, b + ENTRY_NAT) == NULL,
           "hash gate: corrupt completion is not served (CONFIRM=1)");

        /* Negative opening gate: first chunk at code_start has a damaged
         * signature block (first 256 bytes), tail chunks correct. */
        put_code(&c6, cs, s_codeBig, big_n);
        c6.ls[cs + 0x10] ^= 0x5A;
        spu_fmod_note_get(&c6, cs, 0x4000);
        ck(!spu_fmod_instance_for(&c6, 86, &ob, &ocs),
           "signature gate: wrong first-256 chunk opens no tracker");
        spu_fmod_note_get(&c6, cs + 0x4000, big_n - 0x4000);
        ck(!spu_fmod_instance_for(&c6, 86, &ob, &ocs),
           "signature gate: wrong-signature load never registers");
        ck(!spu_fmod_confirm_required() ||
           spu_fmod_resolve(&c6, b + ENTRY_NAT) == NULL,
           "signature gate: wrong-signature load is not served (CONFIRM=1)");

        /* Ordering: reverse chunk order (tail first, head second): the tail
         * cannot open a tracker and the lone head stays partial (safe
         * interpreted fallback, never a false registration). */
        put_code(&c7, cs, s_codeBig, big_n);
        spu_fmod_note_get(&c7, cs + 0x4000, big_n - 0x4000);
        ck(!spu_fmod_instance_for(&c7, 86, &ob, &ocs),
           "ordering: tail chunk alone opens no tracker");
        spu_fmod_note_get(&c7, cs, 0x4000);
        ck(!spu_fmod_instance_for(&c7, 86, &ob, &ocs),
           "ordering: reverse chunk order does not register (safe interpreted)");
        ck(!spu_fmod_confirm_required() ||
           spu_fmod_resolve(&c7, b + ENTRY_NAT) == NULL,
           "ordering: reverse-order partial load is not served (CONFIRM=1)");

        /* Ordering: an overlapping duplicate chunk with different bytes after
         * the first chunk was counted; completion must still hash live LS. */
        put_code(&c8, cs, s_codeBig, big_n);
        spu_fmod_note_get(&c8, cs, 0x4000);
        c8.ls[cs + 0x1000] ^= 0xA5;
        spu_fmod_note_get(&c8, cs + 0x1000, 0x1000);  /* overlapping duplicate */
        spu_fmod_note_get(&c8, cs + 0x4000, big_n - 0x4000);
        ck(!spu_fmod_instance_for(&c8, 86, &ob, &ocs),
           "ordering: overlapping duplicate chunk with different bytes does not register");
        ck(!spu_fmod_confirm_required() ||
           spu_fmod_resolve(&c8, b + ENTRY_NAT) == NULL,
           "ordering: corrupted overlapping duplicate is not served (CONFIRM=1)");

        /* Ordering: the whole already-counted first chunk is reloaded with
         * one different byte before the tail completes. */
        put_code(&c9, cs, s_codeBig, big_n);
        spu_fmod_note_get(&c9, cs, 0x4000);
        c9.ls[cs + 0x2000] ^= 0x3C;
        spu_fmod_note_get(&c9, cs, 0x4000);           /* reload first chunk */
        spu_fmod_note_get(&c9, cs + 0x4000, big_n - 0x4000);
        ck(!spu_fmod_instance_for(&c9, 86, &ob, &ocs),
           "ordering: reloaded chunk with different bytes does not register");
        ck(!spu_fmod_confirm_required() ||
           spu_fmod_resolve(&c9, b + ENTRY_NAT) == NULL,
           "ordering: reload-corrupted load is not served (CONFIRM=1)");

        /* Mixed plugins: plugin A's valid head chunk opens A's tracker; the
         * tail is plugin B's bytes. Completion must never register A (neither
         * plugin B, whose head never arrived). */
        put_code(&c10, cs, s_codeBig, big_n);
        spu_fmod_note_get(&c10, cs, 0x4000);          /* A head */
        memcpy(c10.ls + cs + 0x4000, s_codeBig2 + 0x4000, big_n - 0x4000);
        spu_fmod_note_get(&c10, cs + 0x4000, big_n - 0x4000);  /* B tail */
        ck(!spu_fmod_instance_for(&c10, 86, &ob, &ocs),
           "mixed plugins: B tail over A head never registers A");
        ck(!spu_fmod_instance_for(&c10, 88, &ob, &ocs),
           "mixed plugins: incomplete B tail alone does not register B");
        ck(!spu_fmod_confirm_required() ||
           spu_fmod_resolve(&c10, b + ENTRY_NAT) == NULL,
           "mixed plugins: mixed-chunk load is not served (CONFIRM=1)");
    }

    /* 8e. Exact-range gate invalidation and stale-instance drop (patch 47
     * lift86): an LS write outside the executable segment but in the same
     * 4 KiB page must not bump the context generation/rejoin epoch; a write
     * inside it invalidates and a failed gate drops the stale instance so it
     * cannot keep invalidating or misattributing. */
    if (spu_fmod_allow(86)) {
        static spu_context ce;
        spu_context_init(&ce, 0); ce.image_id = 4; ce.status = SPU_STATUS_RUNNING;
        uint32_t b = 0x04000, cs = b + CODE_VA;
        put_code(&ce, cs, s_codeBig, sizeof s_codeBig);
        spu_fmod_note_get(&ce, cs, sizeof s_codeBig);
        ck(spu_fmod_resolve(&ce, b + ENTRY_NAT) == lifted_good,
           "exact-range setup: big plugin served");
        uint32_t g0 = ce.fmod_ls_gen;
        u128 z = spu_ls_read128(&ce, cs - 16);
        spu_ls_write128(&ce, cs - 16, z);              /* same page, below */
        spu_ls_write128(&ce, cs + sizeof s_codeBig, z); /* above, same page */
        ck(ce.fmod_ls_gen == g0,
           "exact-range: same-page writes outside the segment do not bump gen");
        ck(spu_fmod_resolve(&ce, b + ENTRY_NAT) == lifted_good,
           "exact-range: gate verdict stays valid");
        u128 v = spu_ls_read128(&ce, cs + 0x100);
        v._u32[0] ^= 0x11;
        spu_ls_write128(&ce, cs + 0x100, v);           /* inside the segment */
        ck(ce.fmod_ls_gen != g0,
           "exact-range: write inside the segment bumps gen");
        uint32_t g1 = ce.fmod_ls_gen;
        ck(spu_fmod_resolve(&ce, b + ENTRY_NAT) == NULL,
           "stale drop: gate mismatch refuses the entry");
        ck(!spu_fmod_instance_for(&ce, 86, NULL, NULL),
           "stale drop: mismatching instance is removed from the context");
        u128 w = spu_ls_read128(&ce, cs + 0x200);
        spu_ls_write128(&ce, cs + 0x200, w);           /* old range again */
        ck(ce.fmod_ls_gen == g1,
           "stale drop: later writes in the old range no longer bump gen");
    }

    /* 9. Runtime-namespace image ids are refused at registration. Use a
     * dedicated content pattern so no valid plugin matches it instead. */
    {
        uint64_t sig = spu_fmod_signature_fp(s_codeR, sizeof s_codeR);
        uint64_t gate = spu_workload_fingerprint(s_codeR, sizeof s_codeR);
        spu_fmod_register_plugin(SPU_RESOLVER_ONLY_IMAGE_ID, CODE_VA,
                                 sizeof s_codeR, sig, gate, "reserved_ns");
        spu_fmod_begin_register(SPU_RESOLVER_ONLY_IMAGE_ID);
        spu_fmod_register_function(ENTRY_NAT, lifted_good);
        uint32_t base = 0x33000;
        stage(&ctx, SPU_RESOLVER_ONLY_IMAGE_ID, s_codeR, sizeof s_codeR, base, 1);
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

        /* Patch 47 lift86: pre-entry status != RUNNING (owner log image 86
         * entry 0x252F8 mismatch at ls@0x27035). The reference interpreter
         * normalizes status to RUNNING on entry; the shadow must too, or the
         * trampoline's work is skipped and the check false-mismatches. */
        {
            static spu_context cs;
            spu_context_init(&cs, 0);
            cs.image_id = 4;
            cs.status = SPU_STATUS_WAITING_CHANNEL;   /* non-RUNNING pre-state */
            cs.gpr[0]._u32[0] = gpr0;
            cs.gpr[3]._u32[0] = 0xDEAD;
            stage(&cs, 87, s_codeT, sizeof s_codeT, 0x30000, 1);
            unsigned long long v0 = spu_fmod_counter(3), m0 = spu_fmod_counter(2);
            spu_fmod_fn fn = NULL;
            int rr = spu_fmod_dispatch(&cs, 0x30000 + ENTRY_NAT, &fn);
            ck(rr == 2 && cs.gpr[3]._u32[0] == 0x1111,
               "verify: non-RUNNING pre-entry status still self-checks a trampoline entry");
            ck(spu_fmod_counter(3) - v0 == 1 && spu_fmod_counter(2) == m0,
               "verify: status-normalized trampoline shadows verifies (no false mismatch)");
            ck(!spu_fmod_plugin_disabled(87),
               "verify: trampoline-entry plugin stays enabled after status-normalized check");
        }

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

        /* Patch 39 replay: guest RAM changes after the reference GET (own
         * later PUT / another host thread). The shadow replays the captured
         * reference bytes, so the entry verifies instead of false-mismatching. */
        {
            uint32_t rbase = 0x2C000;
            spu_context_init(&ctx, 0);
            ctx.image_id = 4;
            ctx.status = SPU_STATUS_RUNNING;
            ctx.gpr[0]._u32[0] = gpr0;
            stage(&ctx, 69, s_codeE, sizeof s_codeE, rbase, 1);
            for (uint32_t i = 0; i < REPLAY_GET_SIZE; i++)
                vm_base[REPLAY_GET_EA + i] = (uint8_t)(0x10u + i);
            s_ref_sim = 1;
            s_ref_get_lsa = rbase + REPLAY_GET_OFF;
            s_ref_get_ea = REPLAY_GET_EA;
            s_ref_get_size = REPLAY_GET_SIZE;
            s_interp_gpr3 = 0x1111;
            ctx.gpr[3]._u32[0] = 0xDEAD;
            unsigned long long m0 = spu_fmod_counter(2), v0 = spu_fmod_counter(3);
            spu_fmod_fn fn = NULL;
            int rr = spu_fmod_dispatch(&ctx, rbase + ENTRY_NAT, &fn);
            s_ref_sim = 0;
            ck(rr == 2 && ctx.gpr[3]._u32[0] == 0x1111,
               "replay GET: reference result kept; shadow matches via captured bytes");
            ck(spu_fmod_counter(2) == m0 && spu_fmod_counter(3) - v0 == 1,
               "replay GET: verified with no false mismatch after guest RAM changed");
            ck(spu_fmod_plugin_disabled(69) == 0, "replay GET: plugin stays enabled");
            ck(vm_base[REPLAY_GET_EA] != 0x10u &&
               ctx.ls[(rbase + REPLAY_GET_OFF) & SPU_LS_MASK] == 0x10u,
               "replay GET: live guest changed (trap armed), LS holds reference bytes");
        }

        /* Negative control: the same replayed GET followed by a corrupted
         * byte must still be detected and disable the plugin. */
        {
            uint32_t rbase = 0x2E000;
            spu_context_init(&ctx, 0);
            ctx.image_id = 4;
            ctx.status = SPU_STATUS_RUNNING;
            ctx.gpr[0]._u32[0] = gpr0;
            stage(&ctx, 70, s_codeF, sizeof s_codeF, rbase, 1);
            for (uint32_t i = 0; i < REPLAY_GET_SIZE; i++)
                vm_base[REPLAY_GET_EA + i] = (uint8_t)(0x50u + i);
            s_ref_sim = 1;
            s_ref_get_lsa = rbase + REPLAY_GET_OFF;
            s_ref_get_ea = REPLAY_GET_EA;
            s_ref_get_size = REPLAY_GET_SIZE;
            s_interp_gpr3 = 0x1111;
            ctx.gpr[3]._u32[0] = 0xDEAD;
            unsigned long long m0 = spu_fmod_counter(2), v0 = spu_fmod_counter(3);
            spu_fmod_fn fn = NULL;
            int rr = spu_fmod_dispatch(&ctx, rbase + ENTRY_NAT, &fn);
            s_ref_sim = 0;
            ck(rr == 2 && ctx.gpr[3]._u32[0] == 0x1111,
               "replay negative control: mismatch keeps the interpreter result");
            ck(spu_fmod_counter(2) - m0 == 1 && spu_fmod_counter(3) == v0,
               "replay negative control: corrupted replayed consumer is a mismatch");
            ck(spu_fmod_plugin_disabled(70) == 1,
               "replay negative control: corrupted plugin disabled permanently");
        }

        /* Patch 39 atomics: GETLLAR line and the reference PUTLLC success are
         * replayed even though the guest line changes after the reference. */
        {
            uint32_t rbase = 0x32000;
            spu_context_init(&ctx, 0);
            ctx.image_id = 4;
            ctx.status = SPU_STATUS_RUNNING;
            ctx.gpr[0]._u32[0] = gpr0;
            stage(&ctx, 71, s_codeG, sizeof s_codeG, rbase, 1);
            for (uint32_t i = 0; i < MFC_ATOMIC_LINE; i++)
                vm_base[ATOM_EA + i] = (uint8_t)(i * 3u + 1u);
            s_ref_sim = 2;
            s_ref_get_lsa = rbase + REPLAY_GET_OFF;
            s_ref_get_ea = ATOM_EA;
            s_ref_get_size = MFC_ATOMIC_LINE;
            s_interp_gpr3 = 0x1111;
            ctx.gpr[3]._u32[0] = 0xDEAD;
            unsigned long long m0 = spu_fmod_counter(2), v0 = spu_fmod_counter(3);
            spu_fmod_fn fn = NULL;
            int rr = spu_fmod_dispatch(&ctx, rbase + ENTRY_NAT, &fn);
            s_ref_sim = 0;
            ck(rr == 2 && ctx.gpr[3]._u32[0] == 0x1111,
               "replay atomics: GETLLAR+PUTLLC sequence verifies via replay");
            ck(spu_fmod_counter(2) == m0 && spu_fmod_counter(3) - v0 == 1,
               "replay atomics: mirrored PUTLLC outcome avoids false mismatch");
            ck(spu_fmod_plugin_disabled(71) == 0 && ctx.atomic_stat == 0,
               "replay atomics: plugin enabled and reference success kept");
            ck(vm_base[ATOM_EA] != 1u,
               "replay atomics: guest line moved after reference commit (trap armed)");
        }

        /* Patch 39 blocker-2 negative controls: pairing guards reject
         * adversarial GET sequences even with unchanged live guest RAM and
         * identical final LS (no replay = live fallback exercises VirtualQuery
         * via win32_compat on Linux). */
        {
            struct { int id; const char* name; int twoget; } cases[] = {
                { 72, "extra GET", 0 },
                { 73, "missing GET", 0 },
                { 74, "wrong EA", 0 },
                { 75, "wrong LSA", 0 },
                { 76, "mis-sized GET", 0 },
                { 77, "wrong tag", 0 },
                { 78, "reordered GETs", 1 },
            };
            for (unsigned ci = 0; ci < sizeof cases / sizeof cases[0]; ci++) {
                uint32_t rbase = 0x3C000 + (uint32_t)ci * 0x800u;
                spu_context_init(&ctx, 0);
                ctx.image_id = 4; ctx.status = SPU_STATUS_RUNNING;
                ctx.gpr[0]._u32[0] = gpr0;
                stage(&ctx, cases[ci].id, s_codeH[cases[ci].id - 72],
                      sizeof s_codeH[0], rbase, 1);
                for (uint32_t i = 0; i < REPLAY_GET_SIZE; i++) {
                    uint8_t b = 0x5Au;   /* uniform so any shifted copy is identical */
                    vm_base[REPLAY_GET_EA + i] = b;
                    vm_base[REPLAY_GET_EA + 0x100 + i] = b;
                    vm_base[REPLAY_GET_EA + 0x200 + i] = b;
                    /* prefill destinations so even a wrong LSA/EA/size or
                     * reorder leaves final LS bytes identical: only the
                     * pairing guard/op-log compare can flag these cases. */
                    ctx.ls[(rbase + REPLAY_GET_OFF + i) & SPU_LS_MASK] = b;
                    ctx.ls[(rbase + REPLAY_GET_OFF + 0x10 + i) & SPU_LS_MASK] = b;
                    ctx.ls[(rbase + REPLAY_GET_OFF + 0x20 + i) & SPU_LS_MASK] = b;
                }
                s_ref_get_lsa = rbase + REPLAY_GET_OFF;
                s_ref_get_ea = REPLAY_GET_EA;
                s_ref_get_size = REPLAY_GET_SIZE;
                /* pre-stage the same MFC registers as the reference GET so a
                 * missing GET differs only in the command log (mfc_count), not
                 * in the ctx-staging state compare. */
                ctx.mfc_lsa = s_ref_get_lsa;
                ctx.mfc_eah = 0;
                ctx.mfc_eal = s_ref_get_ea;
                ctx.mfc_size = s_ref_get_size;
                ctx.mfc_tag = 0;
                s_get2_lsa[0] = rbase + REPLAY_GET_OFF;
                s_get2_lsa[1] = rbase + REPLAY_GET_OFF + 0x20;
                s_get2_ea[0] = REPLAY_GET_EA;
                s_get2_ea[1] = REPLAY_GET_EA + 0x100;
                s_ref_no_mutate = 1;
                s_ref_sim = cases[ci].twoget ? 4 : 1;
                s_interp_gpr3 = 0x1111;
                ctx.gpr[3]._u32[0] = 0xDEAD;
                unsigned long long m0 = spu_fmod_counter(2), v0 = spu_fmod_counter(3);
                spu_fmod_fn fn = NULL;
                int rr = spu_fmod_dispatch(&ctx, rbase + ENTRY_NAT, &fn);
                s_ref_sim = 0;
                s_ref_no_mutate = 0;
                char what[128];
                snprintf(what, sizeof what, "pairing guard %s: MISMATCH", cases[ci].name);
                ck(rr == 2 && spu_fmod_counter(2) - m0 == 1 &&
                   spu_fmod_counter(3) == v0 && spu_fmod_plugin_disabled(cases[ci].id) == 1,
                   what);
            }
        }

        /* Patch 39: SPU_RdDec / SPU_RdEventStat replay via channel-sequence
         * pairing (value/state replayed; extra/reordered reads fail), with a
         * legitimate WrEventAck positive and the wrong-WrEventAck probe
         * negative (round-2 blocker: pre-read state + wrch-log guard). */
        {
            struct { int id; const char* name; int mode; int expect_ok; } tcases[] = {
                { 79, "legit WrEventAck + RdDec/EventStat replay", 3, 1 },
                { 80, "extra RdDec read", 3, 0 },
                { 81, "reordered RdDec/EventStat", 3, 0 },
                { 82, "wrong WrEventAck(1) then RdEventStat", 5, 0 },
                { 83, "pre-read state guard alone (direct event_status flip)", 5, 0 },
                { 84, "evw log guard alone (extra non-pending ack)", 3, 0 },
            };
            for (unsigned ci = 0; ci < sizeof tcases / sizeof tcases[0]; ci++) {
                uint32_t rbase = 0x34000 + (uint32_t)ci * 0x800u;
                spu_context_init(&ctx, 0);
                ctx.image_id = 4; ctx.status = SPU_STATUS_RUNNING;
                ctx.gpr[0]._u32[0] = gpr0;
                ctx.event_status = s_ref_event_init;
                ctx.resv_valid = 0;
                stage(&ctx, tcases[ci].id, s_codeH[7 + ci],
                      sizeof s_codeH[0], rbase, 1);
                s_ref_sim = tcases[ci].mode;
                s_interp_gpr3 = 0x1111;
                ctx.gpr[3]._u32[0] = 0xDEAD;
                ctx.gpr[4]._u32[0] = 0xBEEF;
                unsigned long long m0 = spu_fmod_counter(2), v0 = spu_fmod_counter(3);
                spu_fmod_fn fn = NULL;
                int rr = spu_fmod_dispatch(&ctx, rbase + ENTRY_NAT, &fn);
                s_ref_sim = 0;
                if (tcases[ci].expect_ok) {
                    ck(rr == 2 && ctx.gpr[3]._u32[0] == s_ref_dec_value &&
                       ctx.gpr[4]._u32[0] == s_ref_evstat_value &&
                       spu_fmod_counter(2) == m0 && spu_fmod_counter(3) - v0 == 1 &&
                       spu_fmod_plugin_disabled(tcases[ci].id) == 0 &&
                       ctx.event_status == s_ref_evstat_value,
                       "RdDec/EventStat replay: legitimate ack + reference values reused (no false mismatch)");
                } else {
                    uint32_t want_g3 = tcases[ci].mode == 3 ? s_ref_dec_value : s_ref_event_init;
                    char what[160];
                    snprintf(what, sizeof what,
                             "RdDec/EventStat negative control (%s): MISMATCH detected/disabled",
                             tcases[ci].name);
                    ck(rr == 2 && spu_fmod_counter(2) - m0 == 1 &&
                       spu_fmod_counter(3) == v0 &&
                       spu_fmod_plugin_disabled(tcases[ci].id) == 1 &&
                       ctx.gpr[3]._u32[0] == want_g3, what);
                }
            }
        }

        /* Advisory: event-wrch log overflow (>64 acks on both passes) is
         * inconclusive only: no mismatch, no verified increment, plugin stays
         * enabled, verify slot refunded so the next call re-verifies. */
        {
            uint32_t rbase = 0x37800;
            spu_context_init(&ctx, 0);
            ctx.image_id = 4; ctx.status = SPU_STATUS_RUNNING;
            ctx.gpr[0]._u32[0] = gpr0;
            ctx.event_status = s_ref_event_init;
            ctx.resv_valid = 0;
            stage(&ctx, 85, s_codeH[13], sizeof s_codeH[0], rbase, 1);
            s_ref_sim = 6;
            ctx.gpr[3]._u32[0] = 0xDEAD;
            unsigned long long m0 = spu_fmod_counter(2), v0 = spu_fmod_counter(3);
            spu_fmod_fn fn = NULL;
            int rr = spu_fmod_dispatch(&ctx, rbase + ENTRY_NAT, &fn);
            ck(rr == 2 && spu_fmod_counter(2) == m0 &&
               spu_fmod_counter(3) == v0 && spu_fmod_plugin_disabled(85) == 0 &&
               ctx.gpr[3]._u32[0] == s_ref_event_init,
               "evw log overflow: inconclusive (no mismatch, not verified, plugin enabled)");
            ctx.gpr[0]._u32[0] = gpr0;
            ctx.gpr[3]._u32[0] = 0xDEAD;
            int rr2 = spu_fmod_dispatch(&ctx, rbase + ENTRY_NAT, &fn);
            s_ref_sim = 0;
            ck(rr2 == 2 && spu_fmod_counter(2) == m0 &&
               spu_fmod_counter(3) == v0 && spu_fmod_plugin_disabled(85) == 0,
               "evw log overflow: verify slot refunded (re-verified inconclusively)");
        }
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
