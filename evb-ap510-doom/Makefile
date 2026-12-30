include tools/revision.mk

DOCKER ?= docker
IMAGE = ambiq-ap510-doom:$(shell sha256sum tools/Dockerfile | cut -c1-12)
JOBS ?= $(shell nproc 2>/dev/null || echo 1)
DOOM_ARGS ?=
JLINK_SN ?=

.PHONY: help setup build build-docker flash reset swo clean bridger bw image

help:
	@echo "make setup         install missing Ubuntu/Fedora prerequisites and build"
	@echo "make build         build firmware and WAD natively in build/"
	@echo "make build-docker  build the same artifacts using Docker"
	@echo "make flash         build, check the EVB, program and verify the app and WAD"
	@echo "make bridger       build the optimized BWDM v1 app in build/bridger/doom.bin"
	@echo "                   use BRIDGER_SMOOTH=0 for 35 Hz playback"
	@echo "make bw            build the original watch profile in build/bw/"
	@echo "make reset         reset the board"
	@echo "make swo           show the SWO log (Ctrl-C to stop)"
	@echo "make clean         delete build/"
	@echo "options: DOOM_ARGS='-timedemo demo1'  JLINK_SN=<probe serial>  JOBS=<count>"

setup:
	@bash tools/setup.sh
	@$(MAKE) --no-print-directory build

# Both entry points use firmware.mk, where flash depends on build.
build flash reset swo:
	@$(MAKE) --no-print-directory -f firmware.mk -j$(JOBS) $@

# The Docker build needs neither the repository root nor USB access.
image:
	@$(DOCKER) info >/dev/null || { echo "Start Docker and check access to the daemon." >&2; exit 1; }
	@$(DOCKER) image inspect $(IMAGE) >/dev/null 2>&1 || $(DOCKER) build -t $(IMAGE) - < tools/Dockerfile

build-docker: export REVISION := $(REVISION)
build-docker: export DOOM_ARGS := $(DOOM_ARGS)
build-docker: image
	@mkdir -p build/.home
	$(DOCKER) run --rm --init --user $(shell id -u):$(shell id -g) -e HOME=/work/build/.home \
	    -e REVISION -e DOOM_ARGS -v "$(CURDIR)":/work -w /work --security-opt label=disable \
	    $(IMAGE) make -f firmware.mk --no-print-directory -j$(JOBS) build

bridger:
	@$(MAKE) --no-print-directory -f firmware.mk BW=1 BRIDGER=1 BUILD=build/bridger -j$(JOBS) bw-image
	@echo "Copy build/bridger/doom.bin to watch-os/resources/device/demos/doom.bin in bw-firmware."

bw:
	@$(MAKE) --no-print-directory -f firmware.mk BW=1 -j$(JOBS) bw-image

clean:
	rm -rf build
