# Included by firmware.mk before the object lists are expanded.
PORT_SRC := bw/watch.c src/syscalls.c src/wad_mem.c src/dg_ap510.c src/metrics.c
HAL_SRC :=
NEMA_PORT_SRC :=
LIBS :=
DOOM_CFLAGS += -DBW_WATCH
PORT_CFLAGS := -Wall -Wextra -Wno-unused-parameter -Isrc -Ibw $(DOOM_CFLAGS)
LDFLAGS := $(ARCH) -nostartfiles -static -T bw/linker.ld --specs=nano.specs --specs=nosys.specs \
           -Wl,--gc-sections,--no-undefined,-Map,$(BUILD)/doom.map,--print-memory-usage
LDLIBS := -Wl,--start-group -lm -lc -lgcc -Wl,--end-group

.PHONY: bw-image
bw-image: $(BUILD)/doom.bin
	@$(SIZE) $(BUILD)/doom.elf

$(BUILD)/doom.bin: $(BUILD)/code.bin $(BUILD)/wad.bin bw/pack.py $(GEN)/build_config.h
	python3 -I bw/pack.py $(BUILD) "$$(git describe --always --dirty)"
