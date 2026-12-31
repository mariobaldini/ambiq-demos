#include <cmsis_core.h>
#include <zephyr/arch/common/semihost.h>
#include <zephyr/devicetree.h>
#include <zephyr/fatal.h>
#include <zephyr/kernel.h>

/*
 * Nothing follows these two memories of the board and Zephyr keeps nothing in them, so the read of
 * one byte past a block that ends there stops the processor. The compiler must not know the ends
 * as numbers: it takes a write to a plain number for a write past an object and warns.
 */
#define MEMORY_END(label)                                                                          \
	((int8_t *)(DT_REG_ADDR(DT_NODELABEL(label)) + DT_REG_SIZE(DT_NODELABEL(label))))
static int8_t *const volatile memory_ends[2] = {MEMORY_END(isram), MEMORY_END(sram)};
#define KERNEL_TEST_ENDS {memory_ends[0], memory_ends[1]}
#define KERNEL_TESTS_WITHOUT_MAIN
#include "../test_kernels.c"

static K_THREAD_STACK_DEFINE(reader_stack, 1024);
static struct k_thread reader;
static volatile int8_t reader_found;
static volatile bool reader_stopped;

/*
 * The semihosting call that ends the emulator: with 0 after the first reason, with 1 after the
 * other.
 */
enum {
	HOST_EXIT = 0x18,
	HOST_PASSED = 0x20026,
	HOST_FAILED = 0x20023,
};

static FUNC_NORETURN void leave(int result)
{
	semihost_exec((enum semihost_instr)HOST_EXIT,
		      (void *)(result == 0 ? HOST_PASSED : HOST_FAILED));
	for (;;) {
	}
}

void k_sys_fatal_error_handler(unsigned int reason, const struct arch_esf *frame)
{
	/* Zephyr ends only the thread that stopped, and the test goes on. */
	if (k_current_get() == &reader) {
		reader_stopped = true;
		return;
	}
	printf("%s: the processor stopped at %p, reason %u, last bus fault at %p\n",
	       test_name != NULL ? test_name : "start",
	       frame != NULL ? (void *)frame->basic.pc : NULL, reason, (void *)SCB->BFAR);
	test_failures += 1;
	leave(test_result("kernels"));
}

static void read_one(void *at, void *second, void *third)
{
	ARG_UNUSED(second);
	ARG_UNUSED(third);
	reader_found = *(volatile const int8_t *)at;
}

/* A thread of its own reads, because a stopped read ends its thread. */
static bool reads(const int8_t *at)
{
	reader_found = 0;
	reader_stopped = false;
	k_thread_create(&reader, reader_stack, K_THREAD_STACK_SIZEOF(reader_stack), read_one,
			(void *)at, NULL, NULL, K_PRIO_PREEMPT(0), 0, K_NO_WAIT);
	k_thread_join(&reader, K_FOREVER);
	return !reader_stopped;
}

static void memories_end_where_reads_stop(void)
{
	int8_t *const ends[2] = KERNEL_TEST_ENDS;

	for (size_t memory = 0; memory < 2; memory++) {
		ends[memory][-1] = 90;
		CHECK(reads(ends[memory] - 1));
		CHECK_EQUAL(90, reader_found);
		CHECK(!reads(ends[memory]));
	}
}

int main(void)
{
	RUN(memories_end_where_reads_stop,
	    "the last byte of each of the two memories is read, and one byte further stops the "
	    "processor");
	kernel_tests();
	leave(test_result("kernels"));
}
