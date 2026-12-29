#include "study.h"
#include <zephyr/kernel.h>
#include <zephyr/sys/sys_heap.h>
#include <stdlib.h>

#ifdef CONFIG_BOARD_APOLLO510B_EVB
#define EXTERNAL_SECTION "XIP0"
#else
#define EXTERNAL_SECTION "DDR4"
#endif
static uint8_t arena[32 * 1024 * 1024] __aligned(32)
    __attribute__((section(EXTERNAL_SECTION)));
static struct sys_heap engine_heap;
static bool ready;

void engine_heap_init(void) {
    sys_heap_init(&engine_heap, arena, sizeof(arena));
    ready = true;
}

size_t engine_peak(void) {
    struct sys_memory_stats stats;
    sys_heap_runtime_stats_get(&engine_heap, &stats);
    return stats.max_allocated_bytes;
}

static bool is_external(const void *p) {
    const uintptr_t base = (uintptr_t)arena;
    return (uintptr_t)p - base < sizeof(arena);
}

void engine_free(void *ptr) {
    if (!ptr) return;
    if (is_external(ptr)) sys_heap_free(&engine_heap, ptr);
    else free(ptr);
}

void *engine_resize(void *ptr, size_t bytes) {
    // Early C++ constructors run before the application holds the MSPI device.
    // Any allocation made then has to stay with the same allocator.
    if (bytes == 0) bytes = 1;
    void *p;
    if (!ready || (ptr && !is_external(ptr))) p = realloc(ptr, bytes);
    else if (ptr) p = sys_heap_aligned_realloc(&engine_heap, ptr, 8, bytes);
    else p = sys_heap_aligned_alloc(&engine_heap, 8, bytes);
    if (!p) {
        printk("Allocation failed for %u bytes\n", (unsigned)bytes);
        k_panic();
    }
    return p;
}

// Zephyr's minimal libcpp defines strong new/delete symbols. Wrapping only
// the Arm EABI C++11 calls leaves libc and kernel allocations untouched.
void *__wrap__Znwj(size_t n) { return engine_resize(NULL, n); }
void *__wrap__Znaj(size_t n) { return engine_resize(NULL, n); }
void __wrap__ZdlPv(void *p) { engine_free(p); }
void __wrap__ZdaPv(void *p) { engine_free(p); }
