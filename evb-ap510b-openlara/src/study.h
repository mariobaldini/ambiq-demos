#pragma once
#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

enum { render_w = 320, render_h = 240, panel_side = 468 };
struct contact {
    uint32_t ms;
    int16_t x, y;
    bool active;
};

void study_begin(void);
void study_contact(struct contact event);
void study_reset(void);
uint8_t study_tick(uint32_t ms);
const uint16_t *study_draw(void);

#ifdef __ZEPHYR__
void engine_heap_init(void);
size_t engine_peak(void);
void *engine_resize(void *ptr, size_t bytes);
void engine_free(void *ptr);
#endif

#ifdef __cplusplus
}
#endif
