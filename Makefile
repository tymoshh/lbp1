# Orchestration for the lbp1 Docker images.
# Targets are thin wrappers; all logic lives in docker/scripts/*.sh.
# (Makefile chosen over a standalone bash wrapper because `make help` and
# tab-completable `image-<name>` / `shell-<name>` targets are expected here.)

SHELL := /bin/bash
.DEFAULT_GOAL := help

IMAGES := tools ghidra win-builder win-builder-vk win-builder-mingw linux-vk wine-runner rpcs3 switch-dev

# lbp1:win-builder defaults to xwin + clang-cl. The user accepted the Microsoft
# CRT/SDK licence (consent recorded in AGENTS.md); the same build args are in
# docker/compose.yml and docker/scripts/build-images.sh.
WIN_BUILDER_BUILD_ARGS ?= --build-arg ACCEPT_MSVC_LICENSE=yes --build-arg TOOLCHAIN=xwin

.PHONY: help images lift win-build dist-win dist-win-vulkan linux-vk-test wine-smoke \
        rpcs3-firmware rpcs3-run static-audit clean \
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

# Vulkan-only Windows package (dist/win-vulkan) built with lbp1:win-builder-vk;
# `make dist-win` stays the D3D12 default (dist/win, also copied to
# dist/win-d3d12).
dist-win-vulkan:
	@LBP_RSX_BACKEND=vulkan bash docker/scripts/dist-win.sh

linux-vk-test:
	@bash docker/scripts/linux-vk-test.sh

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
