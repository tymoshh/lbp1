# ORACLE-TODO (ps3recomp `rpcs3_oracle` tooling, not part of the image)

Notes recorded while verifying `ps3recomp/runtime/spu/tests/build_diff_test.sh`
against the repo's shallow `rpcs3/` submodule (commit `33afa21`) on x86-64.
These are changes needed in `ps3recomp`'s oracle tooling/submodule setup to
get `build_diff_test.sh` green on x86-64; they are **not** changes to this
Docker image.

1. **Fetch the asmjit submodule (or use a fuller local RPCS3 checkout).**
   `extract.py` only needs four files from `rpcs3/Emu/Cell/`
   (`SPUInterpreter.cpp`, `SPUThread.cpp`, `SPUThread.h`, `SPUOpcodes.h`),
   all present in the shallow non-recursive `rpcs3/` tree.  But compiling
   the generated TU includes RPCS3's `util/simd.hpp` ->
   `Utilities/JIT.h` -> `#include <asmjit/asmjit.h>`, and
   `rpcs3/3rdparty/asmjit/asmjit/` is empty (uninitialised submodule).
   Fix: initialise at least that submodule at the pinned commit
   `416f7356967c1f66784dc1580fe157f9406d8bff`:
   `git -C rpcs3 submodule update --init --depth 1 3rdparty/asmjit/asmjit`
   (or set `RPCS3_SRC` to a checkout with `3rdparty/` populated).  Observed
   error without it: `Utilities/JIT.h:33:10: fatal error: asmjit/asmjit.h: No
   such file or directory`.

2. **Guard the ARM NEON `_mm_srai_epi32` override in `oracle_shim.h`.**
   `ps3recomp/runtime/spu/tests/rpcs3_oracle/shim/oracle_shim.h:84`
   unconditionally defines an NEON-only replacement using `int32x4_t`,
   `vshrq_n_s32`, `vshlq_s32`, `vdupq_n_s32` and overrides x86's
   `_mm_srai_epi32`.  On x86-64 this fails to compile (non-constexpr
   redefinition after `emmintrin.h`; unknown `int32x4_t`).  Wrap it in
   `#if defined(ARCH_ARM64)` (it exists to work around sse2neon's macro).

3. **`std::popcount(__uint128_t)` / `std::countr_zero` strict-C++20 issue.**
   With the host's libstdc++ 14/15 and `build_diff_test.sh`'s strict
   `-std=c++20`, RPCS3 `util/asm.hpp` (`popcnt128`, `ctz128`, ...) fails:
   `std::popcount(__uint128_t)` has no matching overload because
   `__is_unsigned_integer<__uint128_t>` is false in strict ANSI mode.
   `-std=gnu++20` lets clang get past it on this host (or use libc++; Apple
   macOS builds may be unaffected).  Either switch the oracle compile flag to
   `-std=gnu++20` (on GCC/libstdc++ hosts) or patch/wrap the RPCS3 helpers in
   the extracted shim; test on both x86-64 and arm64.

4. **`extract.py` leaves x86-only asmjit code that the shim does not provide.**
   `extract.py` drops `namespace asmjit` (which contains
   `build_spu_gpr_load` / `build_spu_gpr_store`) and `spu_exec_select`, but
   keeps the `#if defined(ARCH_X64)` `optimized_shufb =
   build_function_asm<spu_intrp_func_t>(...)` block from
   `SPUInterpreter.cpp`.  Compiling on x86-64 then fails with undeclared
   `spu_intrp_func_t`, `build_function_asm`, `build_spu_gpr_load`,
   `build_spu_gpr_store`.  Strip that `#if defined(ARCH_X64)` block in
   `extract.py` (or guard it off in the extracted source), or teach the shim
   about `spu_intrp_func_t`/`build_function_asm` and the GPR load/store
   helpers.  (On Apple Silicon `ARCH_X64` is unset so this specific block is
   skipped.)

Also note `extract.py` itself reads only the four files above; the extra
requirements are for building/running the differential test binary.
