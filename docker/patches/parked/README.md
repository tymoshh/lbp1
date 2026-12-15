# Parked patches (NOT applied by the pipeline, NOT reviewed)

- `ps3recomp-lbp-psofix.patch` - D3D12 legacy backend: root signature / draw
  records / SRV windows extended from 4 to 16 fragment texture units, decoded
  HRESULT + PSO descriptor diagnostics, `PS3RECOMP_D3D12_DEBUG=1` debug-layer
  knob. Root cause and evidence: `docs/PSO_FAIL_ANALYSIS.md` (LBP's loading
  screen sunburst fragment program samples texture unit 4; the old root
  signature only declared t0-t3, so PSO creation failed with E_INVALIDARG and
  the backend drew a white fallback quad).

Parked because the project builds Vulkan only (decision 2026-12-15); the Vulkan
backend runs the shared draw engine and did not show this failure under
Wine/lavapipe. Apply order if ever revived: win, gfxfix, paths, psofix (it also
applies after vkwin/vkwin-m3). It needs a normal NSReview pass first.
