# Orchestration for the lbp1 Docker images.
# Targets are thin wrappers; all logic lives in docker/scripts/*.sh.
# (Makefile chosen over a standalone bash wrapper because `make help` and
# tab-completable `image-<name>` / `shell-<name>` targets are expected here.)
#
# Build knobs (see docker/README.md):
#   LBP_TMPFS=1 (default)  compile in a tmpfs work tree at /tmp inside the
#                          container, copy only outputs back to out/.
#   LBP_TMPFS=0            explicit opt-out: build on disk (old behaviour).
#   LBP_TMPFS_SIZE=10g     tmpfs size; the host wrapper aborts if MemAvailable
#                          is less than tmpfs size + BUILD_JOBS * 2.2 GB.
#   BUILD_JOBS=8           parallel compile jobs (default unchanged).
#   LBP_DIST_REUSE=1       opt-in reuse of the previous lift (NOT reproducible;
#                          default 0 = fresh lift every build).
#   LBP_DRY_RUN=1          print the exact docker command, run nothing.
# Images are always built with --no-cache; ccache is never used.

SHELL := /bin/bash
.DEFAULT_GOAL := help

IMAGES := tools ghidra win-builder win-builder-vk win-builder-mingw linux-vk wine-runner rpcs3 switch-dev

# lbp1:win-builder defaults to xwin + clang-cl. The user accepted the Microsoft
# CRT/SDK licence (consent recorded in PROJECT.md); the same build args are in
# docker/compose.yml and docker/scripts/build-images.sh.
WIN_BUILDER_BUILD_ARGS ?= --build-arg ACCEPT_MSVC_LICENSE=yes --build-arg TOOLCHAIN=xwin

.PHONY: help images lift win-build dist-win dist-win-vulkan dist-win-d3d12 linux-vk-test linux-vk-patched wine-smoke \
        rpcs3-firmware rpcs3-run static-audit clean \
        pkg wine-test host-tests patch-check ci-tests doctor fmod-gate-test \
        $(addprefix image-,$(IMAGES)) $(addprefix shell-,$(IMAGES))

help:
	@bash docker/scripts/help.sh

images:
	@bash docker/scripts/build-images.sh all

$(addprefix image-,$(IMAGES)): image-%:
	@if [ "$*" = "win-builder" ] || [ "$*" = "win-builder-vk" ]; then \
	  bash docker/scripts/build-images.sh "$*" $(WIN_BUILDER_BUILD_ARGS); \
	else \
	  bash docker/scripts/build-images.sh "$*"; \
	fi

$(addprefix shell-,$(IMAGES)): shell-%:
	@bash docker/scripts/shell.sh "$*"

lift:
	@bash docker/scripts/lift.sh

win-build:
	@bash docker/scripts/win-build.sh

dist-win:
	@bash docker/scripts/dist-win.sh

# The project builds Vulkan only: `make dist-win` -> ./dist/win (Vulkan, built in
# lbp1:win-builder-vk; run `make image-win-builder-vk` first). `dist-win-vulkan`
# is an alias. The legacy D3D12 package is opt-in: `make dist-win-d3d12`
# -> ./dist/win-d3d12 (unmaintained; see docker/patches/parked/).
dist-win-vulkan: dist-win

dist-win-d3d12:
	@LBP_RSX_BACKEND=d3d12 bash docker/scripts/dist-win.sh

linux-vk-test:
	@bash docker/scripts/linux-vk-test.sh

# Compile (and, MODE=full default, ctest) the PATCHED ps3recomp tree from
# `make patch-check` with the Vulkan RSX backend in lbp1:linux-vk (lavapipe).
# MODE=compile is the fast compile-only gate (ps3recomp_runtime only).
# Helper container: 3 cpus, BUILD_JOBS=3 default, nice -n 19 inside.
linux-vk-patched:
	@LBP_VK_PATCHED_MODE="$(or $(MODE),full)" bash docker/scripts/linux-vk-patched.sh

wine-smoke:
	@bash docker/scripts/wine-smoke.sh

rpcs3-firmware:
	@bash docker/scripts/rpcs3-firmware.sh

rpcs3-run:
	@bash docker/scripts/rpcs3-run.sh

static-audit:
	@bash docker/scripts/static-audit.sh

clean:
	@bash docker/scripts/clean.sh

# Developer workflow targets (see docker/README.md "Make target cheat sheet").
# All work with zero arguments; optional vars: OUT= PKG= MINUTES= ENV= REUSE=
# BUILD_JOBS=. LBP_DRY_RUN=1 prints the planned docker command and runs nothing.
pkg:
	@bash docker/scripts/pkg.sh

wine-test:
	@bash docker/scripts/wine-test.sh

host-tests:
	@bash docker/scripts/host-tests.sh

patch-check:
	@bash docker/scripts/patch-check.sh

ci-tests:
	@bash docker/scripts/ci-tests.sh

# Synthetic test of the FMOD plugin byte-equality gate (patch 23). Host compile
# only, no Docker, no game data, no game run; uses the tree from `make patch-check`.
fmod-gate-test:
	@bash docker/scripts/fmod-gate-test.sh

doctor:
	@bash docker/scripts/doctor.sh

# `make -n` cannot see inside the thin wrapper scripts, so print the command
# shape here (the exact line is printed by `LBP_DRY_RUN=1 make <target>`).
ifeq ($(filter n,$(MAKEFLAGS)),n)
$(info [make -n] image builds:  docker compose -f docker/compose.yml --profile <profile> build --no-cache <service>)
$(info [make -n] dist-win:      docker run --rm -T --pull never --user UID:GID --workdir /work --security-opt label=disable --init --cpus <n> --tmpfs /tmp:exec,mode=1777,size=$${LBP_TMPFS_SIZE:-10g} --memory <tmpfs+BUILD_JOBS*2.2GB> -e HOME=/tmp -e CCACHE_DISABLE=1 -v <repo>:/work -v <repo>/lbp1disc:/disc:ro -v <repo>/lbp1.iso:/iso/lbp1.iso:ro -v <repo>/out:/out lbp1:win-builder-vk bash /work/docker/scripts/container/dist-win.sh)
$(info [make -n] win-build:     same docker run with lbp1:win-builder (win-build.sh))
$(info [make -n] linux-vk-test: same docker run with lbp1:linux-vk (linux-vk-test.sh))
$(info [make -n] linux-vk-patched: same docker run with lbp1:linux-vk (linux-vk-patched.sh), patched tree mounted ro at /work/ps3recomp, --cpus 3, MODE=full|compile)
$(info [make -n] exact command: run `LBP_DRY_RUN=1 make <target>`)
endif
