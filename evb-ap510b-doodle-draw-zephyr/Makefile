# The tests and the tool of the PC. The image for the board comes from build.sh.
CC ?= cc
OUT := build/pc
# The compiler keeps its work files here, since the temporary folder of the system is small.
export TMPDIR := $(abspath $(OUT)/tmp)
$(shell mkdir -p $(TMPDIR))
ENGINE := $(wildcard src/doodle/*.c)
TESTS := $(patsubst tests/test_%.c,%,$(wildcard tests/test_*.c))
CFLAGS := -std=c11 -Wall -Wextra -Werror -Wconversion -Wshadow -Wstrict-prototypes -Isrc/doodle -Itests
# The checked build finds wrong memory use and undefined arithmetic; the fast build is what the board runs.
CHECKED := -O1 -g -fsanitize=address,undefined -fno-sanitize-recover=all
FAST := -O3

.PHONY: test qemu-test tool check format clean
test: $(TESTS:%=$(OUT)/checked/%.passed) $(TESTS:%=$(OUT)/fast/%.passed)
	@echo "tests: $(words $(TESTS)) files passed, checked and fast"

$(OUT)/checked/%.passed: tests/test_%.c tests/test.h $(ENGINE) $(wildcard src/doodle/*.h)
	@mkdir -p $(@D)
	$(CC) $(CFLAGS) $(CHECKED) -o $(@D)/$* $< $(ENGINE) -lm
	$(@D)/$*
	@touch $@

$(OUT)/fast/%.passed: tests/test_%.c tests/test.h $(ENGINE) $(wildcard src/doodle/*.h)
	@mkdir -p $(@D)
	$(CC) $(CFLAGS) $(FAST) -o $(@D)/$* $< $(ENGINE) -lm
	$(@D)/$*
	@touch $@

# The PC does not build the vector code of src/doodle/kernels.c, so an emulated Cortex-M55 runs its tests.
qemu-test:
	bash tests/qemu/run.sh

tool: $(OUT)/doodle
$(OUT)/doodle: tools/doodle.c $(ENGINE) $(wildcard src/doodle/*.h)
	@mkdir -p $(@D)
	$(CC) $(CFLAGS) $(FAST) -o $@ $< $(ENGINE) -lm

# The board must print the same two lines at its self-check.
check: $(OUT)/doodle
	$(OUT)/doodle check data/weights.bin data/samples.bin data/pictures.bin > $(OUT)/check.txt
	cat $(OUT)/check.txt
	cmp $(OUT)/check.txt data/check.txt
	$(OUT)/doodle tour data/weights.bin data/tour.bin > $(OUT)/tour.txt
	tail -n 1 $(OUT)/tour.txt

format:
	clang-format --style=file -i $(wildcard src/*.c src/*.h src/doodle/*.c src/doodle/*.h tests/*.c tests/*.h tests/qemu/*.c tools/*.c)

clean:
	rm -rf $(OUT)
