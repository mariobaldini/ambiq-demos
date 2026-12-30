# Included by firmware.mk before the object lists are expanded.
PORT_SRC := bw/watch.c src/syscalls.c src/wad_mem.c src/dg_ap510.c src/metrics.c
HAL_SRC :=
NEMA_PORT_SRC :=
LIBS :=
DOOM_CFLAGS += -DBW_WATCH
BW_LIBC := --specs=nano.specs
ifeq ($(BRIDGER),1)
# The watch maps a cacheable 320x200 mailbox, but has no guest DTCM or GPU.
DOOM_CFLAGS += -DDG_FAST_DRAWERS -DDG_VIDEO_BUFFER=bw_frame
BW_LIBC :=
BRIDGER_SMOOTH ?= 1
ifeq ($(BRIDGER_SMOOTH),1)
DOOM_CFLAGS += -DDG_SMOOTH
DOOM_SRC += $(DOOM)/d_smooth.c
else ifneq ($(BRIDGER_SMOOTH),0)
$(error BRIDGER_SMOOTH must be 0 or 1)
endif

# Changing the profile also changes mobj_t. Rebuild every object together.
$(GEN)/bridger.flags: FORCE
	@mkdir -p $(@D)
	@echo '$(DOOM_CFLAGS)' > $@.tmp
	@cmp -s $@.tmp $@ && rm -f $@.tmp || mv $@.tmp $@

$(patsubst %.c,$(OBJ)/%.o,$(DOOM_SRC) $(PORT_SRC)): $(GEN)/bridger.flags
endif
PORT_CFLAGS := -Wall -Wextra -Wno-unused-parameter -Isrc -Ibw $(DOOM_CFLAGS)
LDFLAGS := $(ARCH) -nostartfiles -static -T bw/linker.ld $(BW_LIBC) --specs=nosys.specs \
           -Wl,--gc-sections,--no-undefined,-Map,$(BUILD)/doom.map,--print-memory-usage
LDLIBS := -Wl,--start-group -lm -lc -lgcc -Wl,--end-group

.PHONY: bw-image
bw-image: $(BUILD)/doom.bin
	@$(SIZE) $(BUILD)/doom.elf

$(BUILD)/doom.bin: $(BUILD)/code.bin $(BUILD)/wad.bin bw/pack.py $(GEN)/build_config.h
	python3 -I bw/pack.py $(BUILD) '$(REVISION)'
