# ps3recomp-lbp-vkdirect.patch (PARKED, do not apply)

Parked 2026-12-18. Written by the local model agent (branch `agent/vkdirect-1`, kept), Vulkan-only scope.
Independent review verdict: FAIL (.tmp/n3/review-vkdirect/VERDICT.md, not committed):
- B1 `rsx_vulkan_backend.c` (`vk_eng_bind_textures`, knob-off path) writes through `const` pointers (`rsx_draw_record.tex/.samp`).
- B2 `vk_draw_record()` calls `vk_eng_draw_batched()` without the new leading `rec` argument (does not compile).
- The only test fixture compiles `rsx_draw_engine.c` with a stub backend, never the real Vulkan backend, so "byte-identical when off" was unverified.
- Measured value: ~2.4 us/frame (0.011% of the 22.6 ms drain), i.e. no fps gain.
To revive: fix B1/B2, add a lavapipe build of the patched tree (make target that builds the patched ps3recomp, not the submodule) and an off/on frame-hash A/B, then re-review. Design: docs/VULKAN_DIRECT_DESIGN.md; call map: docs/GRAPHICS_CALL_MAP.md.
