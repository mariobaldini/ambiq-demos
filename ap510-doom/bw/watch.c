/* Unprivileged BW port. The only interface to the watch is the fixed mailbox. */
#include <stdint.h>
#include <string.h>
#include "board.h"
#include "display.h"
#include "wad_mem.h"
#include "bw_demo_abi.h"

extern uint8_t __data_load[], __data_start[], __data_end[], __bss_start[], __bss_end[];
void doomgeneric_Create(int argc, char **argv);
void doomgeneric_Tick(void);

// Newlib's abort path has no process or OS signal service in this guest.
int _getpid(void) { return 1; }
int _kill(int pid, int sig) { __builtin_trap(); }

static void request(uint32_t operation, uint32_t arg)
{
    BW_EXCHANGE->argument = arg;
    BW_EXCHANGE->request = operation;
    __asm volatile ("dmb\n svc %0" :: "I"(BW_DEMO_SVC) : "memory");
    while (BW_EXCHANGE->request != BW_DONE) {}
    __asm volatile ("dmb" ::: "memory");
}

__attribute__((noreturn)) void bw_exit(int status)
{
    request(BW_EXIT, (uint32_t)status);
    __builtin_trap();
}

__attribute__((section(".bw_entry"), noreturn))
void bw_entry(void *unused)
{
    static char *args[] = {"doom", "-iwad", "doom1.wad", "-mmap", "-nogui", NULL};
    memcpy(__data_start, __data_load, (uintptr_t)__data_end - (uintptr_t)__data_start);
    memset(__bss_start, 0, (uintptr_t)__bss_end - (uintptr_t)__bss_start);
    if (wad_check() != 0)
        bw_exit(1);
    doomgeneric_Create(5, args);
    for (;;)
        doomgeneric_Tick();
}

uint64_t board_ticks_us(void)
{
    static uint32_t previous;
    static uint64_t elapsed;
    static int started;
    request(BW_TICKS, 0);
    uint32_t now = BW_EXCHANGE->ticks;
    if (started)
        elapsed += (uint32_t)(now - previous);
    started = 1;
    previous = now;
    return elapsed * 1000000ull / 32768u;
}

uint32_t board_ticks_ms(void)
{
    return (uint32_t)(board_ticks_us() / 1000u);
}

void board_delay_ms(uint32_t ms)
{
    while (ms) {
        uint32_t slice = ms > 100 ? 100 : ms;
        request(BW_SLEEP, slice);
        ms -= slice;
    }
}

void display_init(void) {}

uint8_t *display_text_strip(int strip)
{
    return BW_EXCHANGE->strips[strip];
}

void display_set_palette(const uint32_t xrgb[256])
{
    memcpy(BW_EXCHANGE->palette, xrgb, sizeof(BW_EXCHANGE->palette));
}

void display_set_text_palette(const uint8_t rgb[256 * 3])
{
    for (int i = 0; i < 256; i++, rgb += 3)
        BW_EXCHANGE->text_palette[i] = (rgb[0] << 16) | (rgb[1] << 8) | rgb[2];
}

void display_present(const uint8_t *screen, int text_dirty, display_timing_t *timing)
{
    memcpy(BW_EXCHANGE->frame, screen, sizeof(BW_EXCHANGE->frame));
    request(BW_PRESENT, 0);
    timing->gpu_us = BW_EXCHANGE->gpu_us;
    timing->dc_wait_us = BW_EXCHANGE->dc_us;
}
