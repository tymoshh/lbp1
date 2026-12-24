#!/usr/bin/env bash
# Shared helpers for `make patch-check` and `make ci-tests`.
# Source this AFTER docker/scripts/_common.sh (needs ROOT_DIR).
#
# Single source of truth for the patch series: the `apply_patch` lines in
# docker/scripts/container/dist-win.sh. This library parses that list, builds
# a fresh ps3recomp snapshot (`git archive origin/lbp`) plus a
# LittleBigRecomp copy under out/patch-check/, applies every patch in order
# and VERIFIES each one really landed. No Docker needed.
#
# Correctness rules (NSBuild review 2026-12-16; defect: `git apply` silently
# no-op'd inside a subdirectory of the outer repo while exiting 0, so
# patch-check said PASS on a completely unpatched tree):
#   * Every extracted tree gets its own `git init -q` so `git apply -p1`
#     resolves paths against THAT tree; we also assert the repo root matches.
#   * git apply stderr is captured and its first lines printed on failure
#     (never hidden with 2>/dev/null).
#   * Every applied patch is verified twice: a reverse `git apply -p1 -R
#     --check` must succeed ("applied but not present" otherwise) and every
#     `+++ b/<path>` target must exist in the tree (new files too).
#   * Sentinel markers (files/knobs only the full patch stack introduces) are
#     asserted after the whole stack -- a no-op apply can never pass.
#   * The fingerprint cache includes the sha256 of THIS file, so any change
#     to the patch-check code invalidates cached trees.
#   * A failed build removes the tree entirely; the .tree-ok marker is only
#     written after everything passed, so a half-built tree is never reused.
#
# Env overrides:
#   LBP_PS3RECOMP_SRC     ps3recomp checkout to archive from
#                         (default: <repo>/ps3recomp)
#   LBP_LBR_SRC           LittleBigRecomp checkout to copy
#                         (default: <repo>/LittleBigRecomp)
#   LBP_PATCHES           patch directory (default: <repo>/docker/patches)
#   LBP_DISTWIN_SH        script whose apply_patch list is parsed
#                         (default: <repo>/docker/scripts/container/dist-win.sh)
#   LBP_PATCH_CHECK_TREE  tree root (default: <repo>/out/patch-check)

PATCHSTACK_LIB_SH="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/patchstack-lib.sh"
PATCHSTACK_TREE="${LBP_PATCH_CHECK_TREE:-$ROOT_DIR/out/patch-check}"
PATCH_STACK="$ROOT_DIR/docs/PATCH_STACK.md"
LBP_DISTWIN_SH="${LBP_DISTWIN_SH:-$ROOT_DIR/docker/scripts/container/dist-win.sh}"

# patchstack_apply_list -> prints "<PS3|LBC> <patch-file>" lines in apply order.
patchstack_apply_list() {
  sed -nE 's/^[[:space:]]*apply_patch[[:space:]]+"\$(PS3|LBC)"[[:space:]]+"\$PATCHES\/([^"]+)".*/\1 \2/p' \
    "$LBP_DISTWIN_SH"
}

# Patch files that exist in the repo's docker/patches but are never applied by
# the pipeline (e.g. retired makefile-dist-win.patch). Reported, never applied.
patchstack_unapplied() {
  local applied p
  applied="$(patchstack_apply_list | awk '{print $2}' | sort -u)"
  for p in "$ROOT_DIR"/docker/patches/*.patch; do
    [ -f "$p" ] || continue
    echo "$applied" | grep -qxF -- "$(basename "$p")" || basename "$p"
  done
}

# Fingerprint of everything the built tree depends on; the cached tree is
# rebuilt when any of it changes. Includes THIS library's own hash (NSBuild
# review: a patchstack code change must invalidate the cache) and hashes the
# patches from LBP_PATCHES (not just the default dir).
patchstack_fingerprint() {
  local ps3ref lbrhead p patches="${LBP_PATCHES:-$ROOT_DIR/docker/patches}"
  ps3ref="$(git -C "${LBP_PS3RECOMP_SRC:-$ROOT_DIR/ps3recomp}" rev-parse origin/lbp 2>/dev/null || echo NOREF)"
  lbrhead="$(git -C "${LBP_LBR_SRC:-$ROOT_DIR/LittleBigRecomp}" rev-parse HEAD 2>/dev/null || echo NOHEAD)"
  {
    printf 'ps3ref=%s\nlbrhead=%s\ndistwin=%s\nlib=%s\n' \
      "$ps3ref" "$lbrhead" \
      "$(sha256sum "$LBP_DISTWIN_SH" | awk '{print $1}')" \
      "$(sha256sum "$PATCHSTACK_LIB_SH" | awk '{print $1}')"
    for p in "$patches"/*.patch; do
      [ -f "$p" ] && printf '%s %s\n' "$(sha256sum "$p")"
    done
  } | sha256sum | awk '{print $1}'
}

# patchstack_patch_targets <patch-file>: print every "+++ b/<path>" target
# (the files the patch touches/creates). Deletions ("+++ /dev/null") are
# skipped; quoted names are unquoted. Always returns 0.
patchstack_patch_targets() {
  sed -nE 's|^\+\+\+ b/(.*)$|\1|p' "$1" 2>/dev/null \
    | sed 's/^"\(.*\)"$/\1/' | grep -v '^/dev/null$' || true
}

# patchstack_verify_sentinels <ps3-tree-dir>: assert markers that only the
# FULL patch stack can produce, so a silent no-op apply can never pass.
# Prints one SENTINEL FAIL line per missing marker; returns non-zero if any.
# Slot 34 is tools/test_spu_fmod_lift.py + tools/test_spu_ls_writers.py plus
# the spu_fmod_lift.c/context/interp/lifter patterns below (after the patch 32
# spumon / 33 lsnoprobe ones). Slot 39 fmodreplay adds the GET-replay +
# RdDec/EventStat channel-replay + dump-limit markers in spu_fmod_lift.c/.h,
# spu_dma.h and spu_channels.c. Slot 45 usleepprecise adds tools/
# test_usleep_precise.py + tests/test_usleep_precise.c plus the
# PS3_USLEEP_PRECISE / sleep_precise_timer / sleep_precise_posix / o1000p99
# markers in runtime/syscalls/sys_timer.c.
patchstack_verify_sentinels() {
  local base="$1" fail=0 f fpath pat
  for f in libs/video/rsx_shader_cache.c \
           tools/test_ppu_store_fastpath.py \
           tools/test_usleep_backoff.py \
           runtime/diag/pace_stats.c \
           runtime/platform/ps3_thread_prof.c \
           runtime/spu/spu_job_prof.c \
           runtime/diag/hostprof.c \
           tools/test_spu_interp_fast.py \
           runtime/spu/spu_pmwait.h \
           tools/test_pmwait.py \
           tools/test_spumon.py \
           tools/test_spu_simd.py \
           tools/test_spu_fmod_lift.py \
           tools/test_spu_ls_writers.py \
           tools/test_spufast.py \
           runtime/spu/tests/test_spufast.c \
           tools/test_spu_fp_simd.py \
           tools/test_spu_int_simd.py \
           runtime/spu/tests/test_spu_fp_simd.c \
           tools/test_spu_fp_diff.py \
           runtime/spu/tests/test_spu_fp_diff.c \
           tools/test_spuchan.py \
           runtime/spu/tests/test_spu_spuchan.c \
           libs/video/tests/test_vk_batch_stream.c \
           libs/video/tests/test_vk_batch_stress.c \
           libs/video/tests/test_vk_snap_stream.c \
           libs/video/tests/test_vk_snap_workload.c \
           libs/video/tests/test_vk_snap_cert.c \
           libs/video/tests/test_rsx_engine_opt.c \
           libs/video/tests/test_vk_rsxbind.c \
           libs/video/tests/test_vk_depth_edge.c \
           tools/test_rsx_engine_opt.py \
           runtime/diag/frametime.c \
           runtime/diag/frametime.h \
           tools/test_frametime.py \
           tools/test_usleep_precise.py \
           tests/test_usleep_precise.c \
           tools/test_audio_guest_miss.py \
           tools/test_vblank_beat.py \
           tools/test_profhot.py \
           runtime/spu/spu_pm_native.c \
           runtime/spu/spu_pm_native.h \
           runtime/spu/tests/test_spu_pm_native.c \
           runtime/spu/tests/test_spu_pm_native_lifted.c \
           runtime/spu/tests/test_spu_pm_native_a9e0_lifted.c \
           runtime/spu/tests/test_spu_pm_native_88d8_lifted.c \
           tools/test_spu_pm_native.py \
           tools/test_spu_dma_fast.py \
           runtime/spu/tests/test_spu_dma_fast.c \
           runtime/spu/spu_fmod_kernels.c \
           runtime/spu/spu_fmod_kernels.h \
           runtime/spu/tests/test_fmod_kernels.c \
           runtime/spu/tests/test_fmod_adpcm_kernels.c \
           tools/test_fmod_kernels.py \
           tools/test_fmod_adpcm_kernels.py \
           libs/audio/audio_stretch.h \
           tools/test_audio_stretch.py \
           libs/video/rsx_fps_stats.c \
           libs/video/rsx_fps_stats.h \
           libs/video/rsx_vulkan_imgui.cpp \
           libs/video/rsx_vulkan_imgui.h \
           libs/video/imgui/imgui.cpp \
           libs/video/imgui/imgui_draw.cpp \
           libs/video/imgui/imgui_tables.cpp \
           libs/video/imgui/imgui_widgets.cpp \
           libs/video/imgui/backends/imgui_impl_vulkan.cpp \
           libs/video/imgui/backends/imgui_impl_vulkan.h \
           tools/test_ppu_vmx_simd.py \
           runtime/platform/ps3_core_budget.h \
           tools/test_core_budget.py \
           runtime/spu/spu_fastjmp.h \
           tools/test_spu_fastjmp.py \
           tools/test_spu_block_regs.py; do
    if [ ! -f "$base/$f" ]; then
      echo "SENTINEL FAIL: $f missing -- the patch stack did not really apply" >&2
      fail=$((fail + 1))
    fi
  done
  for pat in "PS3RECOMP_VK_BATCH:libs/video/rsx_vulkan_backend.c" \
             "fp_wpos:libs/video/rsx_fp_decompiler.c" \
             "PS3_USLEEP0_YIELD:runtime/syscalls/sys_timer.c" \
             "rsx_bisect.c:tools/test_rsx_immediate_vertices.py" \
             "spu_fmod_lift.c:tools/test_spu_interpreter_handoff.py" \
             "PS3_PACE_STATS:runtime/diag/pace_stats.c" \
             "PS3_PACE_STATS:libs/video/cellGcmSys.c" \
             "PS3_THREAD_PROF:runtime/platform/ps3_thread_prof.c" \
             "PS3_SPUJOB_PROF:runtime/spu/spu_job_prof.c" \
             "PS3_SETWAITFLIP:libs/video/cellGcmSys.c" \
             "PS3_FLIP_IMMEDIATE:libs/video/cellGcmSys.c" \
             "PS3_VBLANK_HZ:runtime/ppu/tests/boot_main.cpp" \
             "PS3_USLEEP0_NAP_US:runtime/syscalls/sys_timer.c" \
             "SPU_INTERP_UNLIFTED=0:runtime/spu/spu_channels.c" \
             "g_spu_dma_zero_rejected:runtime/spu/spu_dma.h" \
             "PS3_SPU_DMA_FAST:runtime/spu/spu_dma.h" \
             "spu_dma_fast_enabled:runtime/spu/spu_dma.h" \
             "mfc_submit_fast:runtime/spu/spu_dma.h" \
             "spu_dma_copy:runtime/spu/spu_dma.h" \
             "spu_coh_range_reserved:runtime/spu/spu_coherency.h" \
             "spu_coh_line_reserved:runtime/spu/spu_coherency.h" \
             "g_spu_coh_armed:runtime/spu/spu_coherency.c" \
             "spu_pmwait_selected_fast:runtime/spu/spu_pmwait.h" \
             "g_spu_pmw_active:runtime/spu/spu_job_prof.c" \
             "spu_pmwait_selected_fast:runtime/spu/spu_channels.c" \
             "fmod_prefix_possible:runtime/spu/spu_fmod_lift.c" \
             "fmod_sig_matches:runtime/spu/spu_fmod_lift.c" \
             "fmod_prefix_record:runtime/spu/spu_fmod_lift.c" \
             "PS3_HOSTPROF:runtime/diag/hostprof.c" \
             "PS3_GPROF_HZ:runtime/diag/hostprof.c" \
             "GPROF2:runtime/ppu/tests/boot_main.cpp" \
             "FRAMEBRK:runtime/ppu/tests/boot_main.cpp" \
             "hostprof_hostinfo_line:runtime/ppu/tests/boot_main.cpp" \
             "hostprof_interp_done:runtime/spu/spu_interp.c" \
             "hostprof_job_begin:libs/spurs/cellSpurs.c" \
             "cellAudio_hostprof_read:libs/audio/cellAudio.c" \
             "PS3_SPU_INTERP_FAST:runtime/spu/spu_interp.c" \
             "spu_interp_run_fast:runtime/spu/spu_interp.c" \
             "PS3_PMWAIT_PROF:runtime/spu/spu_pmwait.h" \
             "PMW_SITE_LOCKLINE:runtime/spu/spu_pmwait.h" \
             "spu_pmwait_note_rdch:runtime/spu/spu_job_prof.c" \
             "PS3_PM_NOWAKE_GUARD:runtime/spu/spu_channels.c" \
             "PS3_PM_SLOTCACHE:runtime/spu/spurs_policy.c" \
             "spu_pmwait_lockline_spin:runtime/spu/spu_coherency.c" \
             "spu_pmwait_note_interrupt:runtime/spu/spu_drain.c" \
             "PS3_THREADS_MAX:runtime/platform/ps3_thread_prof.c" \
             "ps3_threads_select_rows:runtime/platform/ps3_thread_prof.c" \
             "spu-task img=%d:runtime/spu/spu_workload.c" \
             "spu_job_prof_active_tick:runtime/spu/spu_job_prof.c" \
             "hostprof_jobs_tick:runtime/diag/hostprof.c" \
             "hostprof_spu_event:runtime/spu/spu_channels.c" \
             "hostprof_spu_set_pc:runtime/spu/spu_drain.c" \
             "SPUTASK:runtime/ppu/tests/boot_main.cpp" \
             "SPU_X86_SIMD:runtime/spu/spu_helpers.h" \
             "SPU_NO_X86_SIMD:runtime/spu/spu_helpers.h" \
             "spu__x86_perm:runtime/spu/spu_helpers.h" \
             "spu__x86_rot_idx:runtime/spu/spu_helpers.h" \
             "spu__x86_shl_idx:runtime/spu/spu_helpers.h" \
             "SPU_X86_FP_SIMD:runtime/spu/spu_helpers.h" \
             "SPU_NO_X86_FP_SIMD:runtime/spu/spu_helpers.h" \
             "spu__x86_trunc0:runtime/spu/spu_helpers.h" \
             "spu__x86_fma_avx2:runtime/spu/spu_helpers.h" \
             "SPU_NO_X86_FMA3:runtime/spu/spu_helpers.h" \
             "SPU_NO_X86_INT_SIMD:runtime/spu/spu_helpers.h" \
             "spu_fmod_ls_dirty_store:runtime/spu/spu_context.h" \
             "fmod_partial_open:runtime/spu/spu_fmod_lift.c" \
             "spu__x86_spu_single_pack:runtime/spu/spu_helpers.h" \
             "spu__x86_frest_lut:runtime/spu/spu_helpers.h" \
             "spu__x86_notden:runtime/spu/spu_helpers.h" \
             "SPU__X86_VCALL:runtime/spu/spu_helpers.h" \
             "spu__x86_fa_v:runtime/spu/spu_helpers.h" \
             "ps3recomp-lbp-spufp2:runtime/spu/spu_helpers.h" \
             "SPU_LS_NO_PROBES:runtime/spu/spu_context.h" \
             "SPU_LIFTED_NO_PROBES:runtime/spu/spu_channels.c" \
             "spu_ls_probes_startup_warn:runtime/spu/spu_channels.c" \
             "PS3_PMWAIT_SITES:runtime/spu/spu_pmwait.h" \
             "g_spu_pmwait_sites_on:runtime/spu/spu_pmwait.h" \
             "mfc_cache:runtime/spu/spu_context.h" \
             "spu_drain_flags_init:runtime/spu/spu_drain.c" \
             "g_spu_stack_reset_on:runtime/spu/spu_channels.c" \
             "hostprof_is_on:runtime/spu/spu_context.h" \
             "spu_fmod_signature_fp:runtime/spu/spu_fmod_lift.c" \
             "PS3_FMOD_LIFT_VERIFY:runtime/spu/spu_fmod_lift.c" \
             "spu_fmod_dispatch:runtime/spu/spu_channels.c" \
             "spu_interp_run_until_budget:runtime/spu/spu_interp.h" \
             "ls_base:runtime/spu/spu_context.h" \
             "spu_fmod_note_ls_write:runtime/spu/spu_context.h" \
             "spu_fmod_ls_dirty:runtime/spu/spu_context.h" \
             "g_spu_interp_shadow_mode:runtime/spu/spu_interp.h" \
             "spu_fmod_halt_assert:runtime/spu/spu_fmod_lift.c" \
             "spu_fmod_halt_assert:tools/spu_lifter.py" \
             "plugin_base_rel:tools/spu_lifter.py" \
             "PS3_SPU_NEGREJOIN:runtime/spu/spu_interp.c" \
             "SPU_NEG_N:runtime/spu/spu_interp.c" \
             "g_spu_lifted_gen:runtime/spu/spu_interp.h" \
             "spu_lifted_bump:runtime/spu/spu_channels.c" \
             "spu_lifted_bump:runtime/spu/spu_fmod_lift.c" \
             "spurs_workload_arg9_maxcont:libs/spurs/cellSpurs.c" \
             "PS3_SPURS_LANES:libs/spurs/cellSpurs.c" \
             "hle_cellSpursWorkloadAttributeInitialize:runtime/ppu/ppu_sysprx.cpp" \
             "spurs_workload_arg9_maxcont:tests/test_spurs_scheduler.c" \
             "spu_wrch_mfc_op:runtime/spu/spu_channels.c" \
             "Fast path for the MFC parameter registers:runtime/spu/spu_channels.c" \
             "spu_dma_has_poison:runtime/spu/spu_dma.h" \
             "g_spu_ls_watch_n != 0:runtime/spu/spu_dma.h" \
             "g_spu_ls_watch_n:runtime/spu/tests/test_mfc_resume_elements.c" \
             "PS3_GPROF_TOP:runtime/diag/hostprof.c" \
             "hostprof_gprof_top:runtime/diag/hostprof.h" \
             "HOSTPROF_TOP_MAX 64:runtime/diag/hostprof.h" \
             "hostprof_gprof_top:runtime/ppu/tests/boot_main.cpp" \
             "FMOD_VERIFY_REPLAY_MAX:runtime/spu/spu_fmod_lift.c" \
             "spu_fmod_verify_note_get:runtime/spu/spu_fmod_lift.c" \
             "spu_fmod_verify_note_atomic:runtime/spu/spu_fmod_lift.c" \
             "replay_bad:runtime/spu/spu_fmod_lift.c" \
             "spu_fmod_verify_note_get:runtime/spu/spu_fmod_lift.h" \
             "spu_fmod_verify_note_atomic:runtime/spu/spu_fmod_lift.h" \
             "spu_fmod_verify_note_get:runtime/spu/spu_dma.h" \
             "spu_fmod_verify_note_atomic:runtime/spu/spu_channels.c" \
             "FMOD_CH_LOG_MAX:runtime/spu/spu_fmod_lift.c" \
             "spu_fmod_verify_note_rdch:runtime/spu/spu_fmod_lift.c" \
             "spu_fmod_verify_note_rdch:runtime/spu/spu_fmod_lift.h" \
             "spu_fmod_verify_note_rdch:runtime/spu/spu_channels.c" \
             "spu_fmod_verify_note_event_wrch:runtime/spu/spu_fmod_lift.c" \
             "spu_fmod_verify_note_event_wrch:runtime/spu/spu_fmod_lift.h" \
             "spu_fmod_verify_note_event_wrch:runtime/spu/spu_channels.c" \
             "pre_event_status:runtime/spu/spu_fmod_lift.c" \
             "rdch_count:runtime/spu/spu_fmod_lift.c" \
             "rdch_state:runtime/spu/spu_fmod_lift.c" \
             "evw_count:runtime/spu/spu_fmod_lift.c" \
             "bad_reg < 0:runtime/spu/spu_fmod_lift.c" \
             "PS3_FMOD_LIFT_DUMP:runtime/spu/spu_fmod_lift.c" \
             "PS3RECOMP_VK_BATCH_FAST:libs/video/rsx_vulkan_backend.c" \
             "PS3RECOMP_VK_BATCH_CACHE_SETS:libs/video/rsx_vulkan_backend.c" \
             "PS3RECOMP_VK_BATCH_TEST_SELF_SAMPLE:libs/video/rsx_vulkan_backend.c" \
             "fast_fb_hits:libs/video/rsx_vulkan_backend.c" \
             "vk_bat_close_pass:libs/video/rsx_vulkan_backend.c" \
             "vk_bat_draw_samples_attachment:libs/video/rsx_vulkan_backend.c" \
             "vk_bat_check_closed:libs/video/rsx_vulkan_backend.c" \
             "vk_bat_desc_key_equal:libs/video/rsx_vulkan_backend.c" \
             "bad_open=%llu:libs/video/rsx_vulkan_backend.c" \
             "bad_cache=%llu:libs/video/rsx_vulkan_backend.c" \
             "test_vk_batch_stream:CMakeLists.txt" \
             "test_vk_batch_stress:CMakeLists.txt" \
             "test_vk_snap_stream:CMakeLists.txt" \
             "vk_snap_stream:CMakeLists.txt" \
             "depthsnap colorsnap depthtex rtt mrt cube:CMakeLists.txt" \
             "PS3RECOMP_VK_SNAP_DEFER:libs/video/rsx_vulkan_backend.c" \
             "PS3RECOMP_VK_SNAP_POOL:libs/video/rsx_vulkan_backend.c" \
             "PS3RECOMP_VK_SNAP_RETIRE:libs/video/rsx_vulkan_backend.c" \
             "vk_snap_retire:libs/video/rsx_vulkan_backend.c" \
             "vk_snap_reap:libs/video/rsx_vulkan_backend.c" \
             "vk_snap_pool_shutdown:libs/video/rsx_vulkan_backend.c" \
             "bad_reuse=%llu:libs/video/rsx_vulkan_backend.c" \
             "[RSX vulkan][SNAP]:libs/video/rsx_vulkan_backend.c" \
             "snnew=%llu:libs/video/rsx_vulkan_backend.c" \
             "PS3RECOMP_VK_SNAP_POOL_MB:libs/video/rsx_vulkan_backend.c" \
             "PS3RECOMP_VK_SNAP_TEST_USAGE_ALT:libs/video/rsx_vulkan_backend.c" \
             "vk_snap_key_match:libs/video/rsx_vulkan_backend.c" \
             "vk_snap_key_full_equal:libs/video/rsx_vulkan_backend.c" \
             "vk_snap_pool_purge_colour_target:libs/video/rsx_vulkan_backend.c" \
             "bad_key=%llu:libs/video/rsx_vulkan_backend.c" \
             "bad_double=%llu:libs/video/rsx_vulkan_backend.c" \
             "vk_snap_detach_from_depths:libs/video/rsx_vulkan_backend.c" \
             "peakmb=%.1f:libs/video/rsx_vulkan_backend.c" \
             "PS3_FRAMETIME:runtime/diag/frametime.c" \
             "[FRAMETIME]:runtime/diag/frametime.c" \
             "frametime_print_total:runtime/diag/frametime.c" \
             "ft_hist_stats:runtime/diag/frametime.c" \
             "frametime_frame_tick_ns:runtime/ppu/tests/boot_main.cpp" \
             "frametime_init:runtime/ppu/tests/boot_main.cpp" \
             "frametime_game_tick_ns:libs/video/cellGcmSys.c" \
             "PS3_VK_GPU_TIME:libs/video/rsx_vulkan_backend.c" \
             "vk_gpu_ts_begin:libs/video/rsx_vulkan_backend.c" \
             "vk_gpu_resolve_after_wait:libs/video/rsx_vulkan_backend.c" \
             "frametime_gpu_sample_ms:libs/video/rsx_vulkan_backend.c" \
             "gpu_ts_bits:libs/video/rsx_vulkan_backend.c" \
             "ft_ts_delta_ms:libs/video/rsx_vulkan_backend.c" \
             "PS3_VK_DRAW_PHASES:libs/video/rsx_vulkan_backend.c" \
             "[RSX vulkan][DRAW]:libs/video/rsx_vulkan_backend.c" \
             "vd_res_ms:libs/video/rsx_vulkan_backend.c" \
             "vk_hist_pct:libs/video/rsx_vulkan_backend.c" \
             "vk_draw_phase_print_total:libs/video/rsx_vulkan_backend.c" \
             "vd_dchit:libs/video/rsx_vulkan_backend.c" \
             "frametime.c:tools/test_gcm_map_flags.py" \
             "ft_ts_delta:runtime/diag/frametime.c" \
             "ft_ts_mask:runtime/diag/frametime.h" \
             "--metrics-hold:runtime/host/host_posix.c" \
             "frametime_print_window:runtime/host/host_posix.c" \
             "gd_verdict:runtime/host/host_posix.c" \
             "vk_host_metrics:CMakeLists.txt" \
             "FAIL_REGULAR_EXPRESSION:CMakeLists.txt" \
             "PS3_USLEEP_PRECISE:runtime/syscalls/sys_timer.c" \
             "sleep_precise_timer:runtime/syscalls/sys_timer.c" \
             "sleep_precise_posix:runtime/syscalls/sys_timer.c" \
             "o1000p99:runtime/syscalls/sys_timer.c" \
             "SPU_FMOD_PARTIAL_MAX:runtime/spu/spu_context.h" \
             "spu_fmod_mixer_exit_note:runtime/spu/spu_channels.c" \
             "word=0x%08X lr/r0=0x%05X:runtime/spu/spu_channels.c" \
             "PS3_FMOD_LIFT_REVERIFY:runtime/spu/spu_fmod_lift.c" \
             "g_spu_claimed_reverify:runtime/spu/spu_fmod_lift.c" \
             "g_spu_interp_fence_hi:runtime/spu/spu_interp.c" \
             "g_spu_interp_fenced:runtime/spu/spu_interp.h" \
             "spu_fmod_lift_disable_all:runtime/spu/spu_fmod_lift.h" \
             "[LWM-STUCK]:runtime/ppu/ppu_sysprx.cpp" \
             "int secs = 12;:runtime/ppu/tests/boot_main.cpp" \
             "spu_fmod_mixer_dead_pc:runtime/ppu/tests/boot_main.cpp" \
             "taskset task ended (persistent SPU:runtime/spu/spu_workload.c" \
             "fmod_partial_reset_range:runtime/spu/spu_fmod_lift.c" \
             "fmod_partial_try_complete:runtime/spu/spu_fmod_lift.c" \
             "fmod_invalidate_instances:runtime/spu/spu_fmod_lift.c" \
             "fmod_drop_instance:runtime/spu/spu_fmod_lift.c" \
             "normalize:runtime/spu/spu_fmod_lift.c" \
             "shadow->status = SPU_STATUS_RUNNING:runtime/spu/spu_fmod_lift.c" \
             "spu_fmod_note_get() (via spu_overlay_note_get:runtime/spu/spu_dma.h" \
             "PS3RECOMP_SNAP_REUSE:libs/video/rsx_draw_engine.c" \
             "PS3RECOMP_SNAP_PARTIAL:libs/video/rsx_draw_engine.c" \
             "eng_surface_wrote:libs/video/rsx_draw_engine.c" \
             "eng_snapshot_cert_rect:libs/video/rsx_draw_engine.c" \
             "rsx_draw_engine_snap_totals:libs/video/rsx_draw_engine.c" \
             "color_snapshot_rect:libs/video/rsx_draw_engine.h" \
             "test_vk_snap_workload:CMakeLists.txt" \
             "vk_snap_workload:CMakeLists.txt" \
             "PS3RECOMP_VK_SNAP_IDLE_FRAMES:libs/video/rsx_vulkan_backend.c" \
             "vk_eng_color_snapshot_rect:libs/video/rsx_vulkan_backend.c" \
             "vk_barrier_image_pair:libs/video/rsx_vulkan_backend.c" \
             "vk_snap_idle_tick:libs/video/rsx_vulkan_backend.c" \
             "sn_reuse_candidates=%llu:libs/video/rsx_vulkan_backend.c" \
             "snpart=%llu:libs/video/rsx_vulkan_backend.c" \
             "poolmode=%d:libs/video/rsx_vulkan_backend.c" \
             "sn_partial:libs/video/rsx_vulkan_backend.c" \
             "test_vk_snap_cert:CMakeLists.txt" \
             "vk_snap_cert:CMakeLists.txt" \
             "PS3RECOMP_VK_TEST_OBJ_LIMIT:libs/video/rsx_vulkan_backend.c" \
             "vk_snap_evict_pooled_views:libs/video/rsx_vulkan_backend.c" \
             "umamode=%d:libs/video/rsx_vulkan_backend.c" \
             "objfail=%llu:libs/video/rsx_vulkan_backend.c" \
             "PS3_VBLANK_BEAT:runtime/ppu/tests/boot_main.cpp" \
             "vblank_beater:runtime/ppu/tests/boot_main.cpp" \
             "vblank_beat_wait:runtime/ppu/tests/boot_main.cpp" \
             "CREATE_WAITABLE_TIMER_HIGH_RESOLUTION:runtime/ppu/tests/boot_main.cpp" \
             "s_prof_last_ra:runtime/ppu/ppu_loader.cpp" \
             "ps3_sc_usleep0:runtime/ppu/ppu_loader.cpp" \
             "PS3RECOMP_RSX_DEPTH_GPU:libs/video/rsx_draw_engine.c" \
             "PS3RECOMP_RSX_MEMO:libs/video/rsx_draw_engine.c" \
             "eng_bind_replay:libs/video/rsx_draw_engine.c" \
             "eng_pipeline_lookup:libs/video/rsx_draw_engine.c" \
             "eng_tex_table_insert:libs/video/rsx_draw_engine.c" \
             "depth_argb_taken:libs/video/rsx_draw_engine.c" \
             "depth_rej_size:libs/video/rsx_draw_engine.c" \
             "depth_rej_current:libs/video/rsx_draw_engine.c" \
             "eng_bind_key:libs/video/rsx_draw_engine.c" \
             "dargb=%llu:libs/video/rsx_vulkan_backend.c" \
             "rejoth=%llu:libs/video/rsx_vulkan_backend.c" \
             "mhit=%llu:libs/video/rsx_vulkan_backend.c" \
             "depth_r32f_guest:libs/video/rsx_vulkan_backend.c" \
             "depth_argb_guest:libs/video/rsx_vulkan_backend.c" \
             "vk_snap_guest_oracle:libs/video/rsx_vulkan_backend.c" \
             "verify_guest:libs/video/rsx_vulkan_backend.c" \
             "depth_sample_hint:libs/video/rsx_draw_engine.h" \
             "eng_depth_hint:libs/video/rsx_draw_engine.c" \
             "test_depth_r32f_cleared_reject:libs/video/tests/test_rsx_engine_opt.c" \
             "test_vk_rsxbind:CMakeLists.txt" \
             "vk_rsxbind:CMakeLists.txt" \
             "test_vk_depth_edge:CMakeLists.txt" \
             "vk_depth_edge:CMakeLists.txt" \
             "rsxbind engine checks=%u failures=%u:libs/video/tests/test_rsx_engine_opt.c" \
             "vk_rsxbind display=%016llx:libs/video/tests/test_vk_rsxbind.c" \
             "vk_depth_edge display=%016llx:libs/video/tests/test_vk_depth_edge.c" \
             "PS3_PM_NATIVE:runtime/spu/spu_pm_native.c" \
             "PS3_PM_NATIVE_VERIFY:runtime/spu/spu_pm_native.c" \
             "spu_pm_native_resolve:runtime/spu/spu_context.h" \
             "spu_pm_native_filter:runtime/spu/spu_context.h" \
             "spu_pm_native_on_register:runtime/spu/spu_channels.c" \
             "spu_pm_native_filter:runtime/spu/spu_dispatch_mt.c" \
             "spu_pm_native_filter:runtime/spu/spu_drain.c" \
             "spu_pm_native_filter:runtime/spu/spu_interp.c" \
             "spu_pm_native_6940:runtime/spu/spu_pm_native.c" \
             "spu_pm_native_a9e0:runtime/spu/spu_pm_native.c" \
             "spu_pm_native_88d8:runtime/spu/spu_pm_native.c" \
             "spu_pm_lookup_helper:runtime/spu/spu_pm_native.c" \
             "spu_pm_native_test_disable:runtime/spu/spu_pm_native.c" \
             "spu_fmod_ls_dirty(ctx, 0, SPU_LS_SIZE):runtime/spu/spu_pm_native.c" \
             "PS3_PM_NATIVE_SKIP:runtime/spu/spu_pm_native.c" \
             "spu_pm_native_shadow_suppress:runtime/spu/spu_pm_native.h" \
             "spu_pm_native_shadow_suppress:runtime/spu/spu_pm_native.c" \
             "spu_pm_native_shadow_suppress:runtime/spu/spu_channels.c" \
             "spu_pm_native_shadow_suppress:runtime/spu/spu_drain.c" \
             "e->entry == pc:runtime/spu/spu_pm_native.c" \
             "spu_pm_find_verify(verify_fn, ctx):runtime/spu/spu_pm_native.c" \
             "syn_lifted2:runtime/spu/tests/test_spu_pm_native.c" \
             "test_spu_spuchan.c:tools/test_spuchan.py" \
             "__builtin_expect(g_spu_pm_native_on, 0):runtime/spu/spu_drain.c" \
             "__builtin_expect(g_spu_pm_native_on, 0):runtime/spu/spu_channels.c" \
             "extern int g_spu_pm_native_on:runtime/spu/spu_pm_native.h" \
             "same_pc:runtime/spu/spu_pm_native.c" \
             "return s_vblank_count;:libs/video/cellGcmSys.c" \
             "hp_guest_zero:libs/audio/cellAudio.c" \
             "slot_hash:libs/audio/cellAudio.c" \
             "guest_zero:runtime/diag/hostprof.h" \
             "guest_zero/s=:runtime/ppu/tests/boot_main.cpp" \
             "guest_stale/s=:runtime/ppu/tests/boot_main.cpp" \
             "test_rsx_engine_opt.c:tools/test_rsx_engine_opt.py" \
             "PS3_FMOD_KERNELS:runtime/spu/spu_fmod_kernels.c" \
             "spu_fmod_kernel_dispatch:runtime/spu/spu_context.h" \
             "g_spu_fmod_kernels_on:runtime/spu/spu_context.h" \
             "spu_fmod_kernel_dispatch:runtime/spu/spu_drain.c" \
             "spu_fmod_kernels_init:runtime/spu/spu_drain.c" \
             "spu_fmod_kernel_resolve:runtime/spu/spu_fmod_lift.c" \
             "spu_fmod_kernel_resolve:runtime/spu/spu_fmod_lift.h" \
             "FMOD_FN_HASH_SIZE:runtime/spu/spu_fmod_lift.c" \
             "spu_fmod_kernel_plugin_ok:runtime/spu/spu_fmod_lift.c" \
             "spu_fmod_kernel_plugin_ok:runtime/spu/spu_fmod_lift.h" \
             "FK_ADPCM_MIN_A7:runtime/spu/spu_fmod_kernels.c" \
             "fk_plugin_cache_lookup:runtime/spu/spu_fmod_kernels.c" \
             "fk_neg_hit:runtime/spu/spu_fmod_kernels.c" \
             "memcpy(ctx, shadow, sizeof:runtime/spu/spu_fmod_kernels.c" \
             "PS3_FMOD_KERNEL_COMPRESSOR:runtime/spu/spu_fmod_kernels.c" \
             "PS3_FMOD_KERNEL_COPY:runtime/spu/spu_fmod_kernels.c" \
             "spu_fmod_kernels.c:tests/bench/spu/run_spu_bench.sh" \
             "spu_fmod_kernels.c:tools/test_spu_dma_fast.py" \
             "spu_fmod_kernels.c:tools/test_spuchan.py" \
             "spu_fmod_kernels.c:tools/test_spu_context_registries.py" \
             "spu_fmod_kernels.c:tools/test_spufast.py" \
             "spu_fmod_kernels.c:tools/test_spu_fmod_lift.py" \
             "spu_fmod_kernels.c:tools/test_spu_interpreter_handoff.py" \
             "spu_fmod_kernels.c:tools/test_spu_machine_status.py" \
             "spu_fmod_kernels:tools/test_spurs_scheduler.py" \
             "spu_fmod_kernels.c:tools/test_spu_sdcrz.py" \
             "spu_fmod_kernels.c:tools/test_spu_ls_writers.py" \
             "Single pass over the table:runtime/diag/hostprof.c" \
             "brute-force reference top-64:tools/test_hostprof.py" \
             "PS3RECOMP_VK_ASYNC_PRESENT:libs/video/rsx_vulkan_backend.c" \
             "PS3RECOMP_VK_TEX_DEFER:libs/video/rsx_vulkan_backend.c" \
             "vk_eng_sync_ubo:libs/video/rsx_vulkan_backend.c" \
             "PC-getter idiom:tools/find_spu_functions.py" \
             "SPU_HOP_LOCAL:tools/spu_merge.py" \
             "inline-hops:tools/spu_lifter.py" \
             "LBP_JOBMOD_INLINE_HOPS:tools/lift_jobmods.py" \
             "spu_dma_repeat_hit:runtime/spu/spu_dma.h" \
             "No blend. Where bit7 is set:runtime/spu/spu_helpers.h" \
             "spu_drain_call_inline:runtime/spu/spu_helpers.h" \
             "SPU_GRP_ENTER:tools/spu_merge.py" \
             "insertion_shufb:tools/spu_lifter.py" \
             "spu_ls_read128_at:runtime/spu/spu_context.h" \
             "PS3_AUDIO_STRETCH:libs/audio/cellAudio.c" \
             "audio_pump_block:libs/audio/cellAudio.c" \
             "AUDIO-STRETCH:runtime/ppu/tests/boot_main.cpp" \
             "PS3_FMOD_GATE_COPY:runtime/spu/spu_fmod_lift.c" \
             "fmod_gate_matches:runtime/spu/spu_fmod_lift.c" \
             "PS3_FMOD_GATE_COPY:tools/test_spu_dma_fast.py" \
             "PLUGIN_MACROS:tools/spu_merge.py" \
             "plugin=args.plugin_base_rel:tools/spu_lifter.py" \
             "SPU_INLINE_HOPS_IMAGES:tools/build_spu_workloads.py" \
             "VMX_X86_SIMD:runtime/ppu/ppu_vmx.h" \
             "vmx_vmaddfp_ref:runtime/ppu/ppu_vmx.h" \
             "HLE_AT_SLOTS:runtime/ppu/ppu_hle.cpp" \
             "s_prof_ra:runtime/ppu/ppu_loader.cpp" \
             "PPU_VM_FULL_SPACE:tools/ppu_lifter.py" \
             "vfmadd213sd:tools/ppu_lifter.py" \
             "vm_inline_span:runtime/ppu/ppu_loader.cpp" \
             "spu__x86_fma_err:runtime/spu/spu_helpers.h" \
             "spu_wrch_inline:tools/spu_merge.py" \
             "PS3RECOMP_RSX_SAMPLE_MASK:libs/video/rsx_draw_engine.c" \
             "rsx_fp_apply_sample_mask_buffered:libs/video/rsx_fp_decompiler.c" \
             "PS3_FPS_CAP:libs/video/cellGcmSys.c" \
             "cellGcm_pace_cap_beats:runtime/ppu/tests/boot_main.cpp" \
             "PS3_PRESENT_ONCE:runtime/ppu/tests/boot_main.cpp" \
             "PIPELINE TABLE FULL:libs/video/rsx_vulkan_backend.c" \
             "PS3RECOMP_VK_OVERLAY:libs/video/rsx_vulkan_backend.c" \
             "overlay_ready:libs/video/rsx_vulkan_backend.c" \
             "vk_overlay_init_lazy:libs/video/rsx_vulkan_backend.c" \
             "vk_overlay_present_stats:libs/video/rsx_vulkan_backend.c" \
             "rsx_imgui_render:libs/video/rsx_vulkan_backend.c" \
             "PS3RECOMP_IMGUI_SOURCES:CMakeLists.txt" \
             "IMGUI_IMPL_VULKAN_NO_PROTOTYPES:CMakeLists.txt" \
             "rsx_fps_stats_push:libs/video/rsx_fps_stats.c" \
             "rsx_imgui_init:libs/video/rsx_vulkan_imgui.cpp" \
             "rsx_imgui_vk_loader:libs/video/rsx_vulkan_imgui.cpp" \
             "SURFACE TABLE FULL:libs/video/rsx_draw_engine.c" \
             "eng_guest_scissor:libs/video/rsx_draw_engine.c" \
             "clear_color_rect:libs/video/rsx_draw_engine.h" \
             "vk_eng_clear_color_rect:libs/video/rsx_vulkan_backend.c" \
             "eng_texture_is_window:libs/video/rsx_draw_engine.c" \
             "color_window:libs/video/rsx_draw_engine.h" \
             "vk_eng_color_window:libs/video/rsx_vulkan_backend.c" \
             "PS3_PPU_RIP:runtime/diag/hostprof.c" \
             "ppu_rip_sample:runtime/diag/hostprof.h" \
             "rip_guest_caller:runtime/ppu/ppu_loader.cpp" \
             "hp_rip_tick:runtime/ppu/tests/boot_main.cpp" \
             "spu_pm_6988_fast:runtime/spu/spu_pm_native.c" \
             "spu_pm_9780_fast:runtime/spu/spu_pm_native.c" \
             "KEEP_HOP_MODULE:tools/lift_jobmods.py" \
             "ps3_cb_cpus:runtime/platform/ps3_core_budget.h" \
             "resv_lock_wait:runtime/ppu/ppu_loader.cpp" \
             "ps3_cb_timer_sleep_for:runtime/syscalls/sys_timer.c" \
             "ps3_cb_lanes_for:libs/spurs/cellSpurs.c" \
             "ps3_cb_spin_for:runtime/spu/spu_job_prof.c" \
             "spu_fastjmp_arm:runtime/spu/spu_fastjmp.h" \
             "spu_fastjmp_arm:runtime/spu/spu_drain.c" \
             "spu_fastjmp_arm:runtime/spu/spu_channels.c" \
             "ps3recomp-lbp-ecowait:runtime/platform/ps3_core_budget.h" \
             "check_blocks:tools/spu_merge.py" \
             "PS3RECOMP_X86_AVX2:CMakeLists.txt" \
             "SPU__X86_FP_DIRECT:runtime/spu/spu_helpers.h"; do
    fpath="${pat#*:}"; pat="${pat%%:*}"
    if ! grep -q -- "$pat" "$base/$fpath" 2>/dev/null; then
      echo "SENTINEL FAIL: '$pat' not found in $fpath -- the patch stack did not really apply" >&2
      fail=$((fail + 1))
    fi
  done
  # Patches 91 to 95 (one merge each): one line per sentinel under its marker.
  _sentinel() {
    if ! grep -q -- "$1" "$base/$2" 2>/dev/null; then
      echo "SENTINEL FAIL: '$1' not found in $2 -- the patch stack did not really apply" >&2
      fail=$((fail + 1))
    fi
  }
  # ---- 91 ----
  _sentinel 'ps3recomp-lbp-pmmerge' 'runtime/spu/spu_channels.c'
  # ---- 92 ----
  _sentinel 'spu_rip_sample' 'runtime/ppu/ppu_loader.cpp'
  _sentinel 'hp_spu_rip_tick' 'runtime/ppu/tests/boot_main.cpp'
  _sentinel 'SPURIP' 'tools/spurip_top.py'
  # ---- 93 ----
  _sentinel 'SPU__X86_FP_RZ' 'runtime/spu/spu_helpers.h'
  _sentinel 'spu_fp_enter' 'runtime/spu/spu_channels.c'
  _sentinel 'PS3RECOMP_SPU_FP_RZ' 'CMakeLists.txt'
  # ---- 94 ----
  _sentinel 'check_fast' 'tools/spu_fastloop.py'
  _sentinel 'spu_fastloop.fast_loop' 'tools/spu_merge.py'
  _sentinel 'spu_ls_put_at' 'runtime/spu/spu_context.h'
  # ---- 95 ----
  _sentinel 'spu_ovl_marked' 'runtime/spu/spu_channels.c'
  _sentinel 'spu_dma_poison_scan' 'runtime/spu/spu_dma.h'
  # ---- end 91-95 ----
  [ "$fail" -eq 0 ]
}

# patchstack_build_tree: builds/refreshes the patched tree; prints per-patch
# OK/FAIL lines and the sentinel results. Returns non-zero if any patch fails,
# any verification fails or a source tree is missing -- in that case the whole
# tree directory is removed so a half-built tree is never reused. Prints
# "TREE=<path>" on success (consumed by `make ci-tests`).
patchstack_build_tree() {
  local ps3="${LBP_PS3RECOMP_SRC:-$ROOT_DIR/ps3recomp}"
  local lbr="${LBP_LBR_SRC:-$ROOT_DIR/LittleBigRecomp}"
  local patches="${LBP_PATCHES:-$ROOT_DIR/docker/patches}"
  local tree="$PATCHSTACK_TREE"
  local marker="$tree/.tree-ok"
  local fp fail=0 rc=0 target patch base err t trc
  local ps3_tree="$tree/ps3recomp"

  # --- sources ---------------------------------------------------------------
  if ! git -C "$ps3" rev-parse --git-dir >/dev/null 2>&1; then
    echo "ERROR: '$ps3' is not a git checkout (ps3recomp submodule empty?)." >&2
    echo "       Run: git submodule update --init ps3recomp" >&2
    echo "       Or point LBP_PS3RECOMP_SRC at a checkout of ps3recomp." >&2
    return 1
  fi
  if [ ! -f "$lbr/CMakeLists.txt" ]; then
    echo "ERROR: '$lbr' does not look like a LittleBigRecomp checkout." >&2
    echo "       Run: git submodule update --init LittleBigRecomp" >&2
    echo "       Or point LBP_LBR_SRC at a LittleBigRecomp checkout." >&2
    return 1
  fi

  fp="$(patchstack_fingerprint)"

  # Reuse only a FULLY verified tree (marker written after everything passed)
  # and re-verify the sentinels so a hand-edited cache cannot pass either.
  if [ -f "$marker" ] && [ "$(cat "$marker" 2>/dev/null)" = "$fp" ] && \
     [ -d "$ps3_tree" ] && patchstack_verify_sentinels "$ps3_tree" >/dev/null 2>&1; then
    echo "Patched tree is up to date ($tree); skipping rebuild."
    echo "TREE=$tree"
    return 0
  fi

  rm -rf -- "$tree"
  mkdir -p "$ps3_tree" "$tree/littlebigrecomp"

  # ps3recomp: fresh archive of origin/lbp (read-only git command, never
  # touches the submodule checkout -- same as the dist-win pipeline).
  echo "==> Archiving $ps3 @ origin/lbp into ${ps3_tree#$ROOT_DIR/}"
  git -C "$ps3" archive origin/lbp | tar -x -C "$ps3_tree" || rc=1

  # LittleBigRecomp: working-tree copy without .git / nested ps3recomp /
  # generated trees (mirrors the dist-win staging rules).
  echo "==> Copying $lbr into ${tree#$ROOT_DIR/}/littlebigrecomp"
  tar -C "$lbr" \
      --exclude=.git --exclude=ps3recomp \
      --exclude=src/recomp --exclude=src/gen --exclude=src/spu_gen \
      --exclude=build --exclude=build-win \
      -cf - . | tar -xf - -C "$tree/littlebigrecomp" || rc=1

  if [ "$rc" -ne 0 ]; then
    echo "patch-check: tree extraction failed; removing $tree" >&2
    rm -rf -- "$tree"
    return 1
  fi

  # Each tree becomes its OWN git repo so `git apply -p1` resolves paths
  # against it (the defect this library was fixed for: inside a subdirectory
  # of another repo, git apply silently misroutes and exits 0). Assert the
  # repo root really is the tree before applying anything.
  git -C "$ps3_tree" init -q
  git -C "$tree/littlebigrecomp" init -q
  local root
  root="$(git -C "$ps3_tree" rev-parse --show-toplevel 2>/dev/null || echo NOPE)"
  if [ "$root" != "$(cd "$ps3_tree" && pwd -P)" ]; then
    echo "ERROR: git in $ps3_tree resolves to '$root', not the tree itself;" >&2
    echo "       git apply would misroute patch paths. Refusing to continue." >&2
    rm -rf -- "$tree"
    return 1
  fi

  # --- apply the ordered list (single source of truth: dist-win.sh) ----------
  while read -r target patch; do
    [ -n "$target" ] || continue
    base="$ps3_tree"
    [ "$target" = "LBC" ] && base="$tree/littlebigrecomp"
    if [ ! -f "$patches/$patch" ]; then
      printf '%-6s %-45s MISSING (%s)\n' "FAIL" "$patch" "no such file in $patches"
      fail=$((fail + 1)); continue
    fi
    err="$(mktemp)"
    if ! (cd "$base" && git apply --whitespace=nowarn -p1 "$patches/$patch") 2>"$err"; then
      printf '%-6s %-45s FAILED (git apply -p1 in %s)\n' "FAIL" "$patch" "${base#$ROOT_DIR/}"
      head -5 "$err" | sed 's/^/       | /'
      rm -f "$err"
      fail=$((fail + 1)); continue
    fi
    rm -f "$err"
    # Verify the patch really landed: the reverse check must apply cleanly.
    # (A no-op apply exits 0 here too -- this is what catches it.)
    if ! (cd "$base" && git apply --check -R -p1 "$patches/$patch") 2>/dev/null; then
      printf '%-6s %-45s applied but NOT PRESENT (reverse check failed)\n' "FAIL" "$patch"
      fail=$((fail + 1)); continue
    fi
    # Every file the patch touches/creates must exist in the tree.
    trc=0
    while read -r t; do
      [ -n "$t" ] || continue
      if [ ! -e "$base/$t" ]; then
        printf '%-6s %-45s target missing after apply: %s\n' "FAIL" "$patch" "$t"
        trc=1
      fi
    done < <(patchstack_patch_targets "$patches/$patch")
    if [ "$trc" -ne 0 ]; then
      fail=$((fail + 1)); continue
    fi
    printf '%-6s %-45s\n' "OK" "$patch"
  done < <(patchstack_apply_list)

  if [ "$fail" -eq 0 ]; then
    if ! patchstack_verify_sentinels "$ps3_tree"; then
      echo "patch-check: sentinel verification failed -- the tree is NOT patched." >&2
      fail=$((fail + 1))
    fi
  fi

  if [ "$fail" -gt 0 ]; then
    echo "patch-check: $fail problem(s); removing the half-built tree $tree" >&2
    rm -rf -- "$tree"
    return 1
  fi
  echo "$fp" > "$marker"
  echo "TREE=$tree"
  return 0
}

# patchstack_doc_check: every docker/patches/*.patch must be mentioned in
# docs/PATCH_STACK.md. Applied-but-undocumented patches FAIL; patches that
# are neither applied nor documented only WARN (retire to docker/patches/parked/
# or document them).
patchstack_doc_check() {
  local p name fail=0 warn=0
  if [ ! -f "$PATCH_STACK" ]; then
    echo "WARN: $PATCH_STACK missing; cannot check patch documentation." >&2
    return 0
  fi
  local applied
  applied="$(patchstack_apply_list | awk '{print $2}' | sort -u)"
  for p in "$ROOT_DIR"/docker/patches/*.patch; do
    [ -f "$p" ] || continue
    name="$(basename "$p")"
    if grep -qF -- "$name" "$PATCH_STACK"; then
      continue
    fi
    if echo "$applied" | grep -qxF -- "$name"; then
      echo "FAIL: $name is applied by the pipeline but has no entry in docs/PATCH_STACK.md" >&2
      fail=$((fail + 1))
    else
      echo "WARN: $name is neither applied by dist-win.sh nor listed in docs/PATCH_STACK.md" >&2
      echo "      (retired patch? move it to docker/patches/parked/ or document it)" >&2
      warn=$((warn + 1))
    fi
  done
  [ "$fail" -eq 0 ] || return 1
  return 0
}
