# lbp1:tools

Lifting + static-analysis toolbox for ps3recomp (Ubuntu 24.04, LLVM/Clang 18,
PowerPC64 binutils, qemu-ppc64, Python 3.12 venv with ps3recomp requirements +
capstone + unicorn).

Build and smoke-test:

```sh
docker build -t lbp1:tools docker/tools
docker run --rm lbp1:tools /usr/local/bin/smoke.sh
```

`ALLOW_UNICORN_SKIP=1` downgrades the Unicorn PPC64 emulation check in
`smoke.sh` from a hard failure to a warning (e.g. on hosts/builds where the
Unicorn Python binding lacks a working PPC64 backend).

## Running the test suites / lifter self-tests

```sh
docker run --rm -v "$PWD":/work lbp1:tools /usr/local/bin/lift-selftest.sh
```

This runs the same Python test suite loop as the upstream Linux CI
(`ps3recomp/.github/workflows/linux.yml`, with `CI=1`), the self-contained SPU
helper test and `check_ppu_scaffold.py`. It needs only the mounted repo copy
(use a writable copy if the tree should not be touched).

### Optional PS3 SDK lifter self-tests

`tools/lift_selftest.py` and `tools/spu_lift_selftest.py` compile C corpora
with the real PS3 SDK cross compilers and compare lifted output against native
execution. They are skipped by `lift-selftest.sh` unless `PPU_GCC` / `SPU_GCC`
(and `HOST_CXX` / `HOST_CC`, default `clang++` / `clang`) are provided, e.g.:

```sh
docker run --rm -v "$PWD":/work -v /path/to/ps3sdk/bin:/opt/ps3sdk:ro \
  -e PPU_GCC=/opt/ps3sdk/ppu-lv2-gcc -e SPU_GCC=/opt/ps3sdk/spu-lv2-gcc \
  lbp1:tools /usr/local/bin/lift-selftest.sh
```

The PS3 SDK is not baked into the image (licensing / toolchain separation).

Note: the open-source alternative toolchain
[`ps3dev/ps3toolchain`](https://github.com/ps3dev/ps3toolchain)
(`powerpc64-ps3-elf-gcc` / `spu-elf-gcc`) could potentially supply those
compilers, but it is **untested here** and the self-tests expect SDK-flavoured
`ppu-lv2-gcc` / `spu-lv2-gcc`; verify before relying on it.
