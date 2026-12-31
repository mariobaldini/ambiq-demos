#ifndef DOODLE_PORT_H
#define DOODLE_PORT_H

#include <stdbool.h>
#include <stdint.h>

/*
 * LVGL on the display and the touch panel of Zephyr. The LVGL glue of the Ambiq workspace sends
 * the whole frame to the panel at each refresh when it paints with the processor. This port sends
 * only the part that changed, so a line of ink costs a few hundred pixels.
 */

/* Starts LVGL, the panel and the touch input. Returns NULL, or what is wrong. */
const char *port_start(void);

/* Takes a place in pixels of the screen as the touch panel would report it. For a test image. */
void port_touch(int16_t x, int16_t y, bool down);

/* True when every report of the touch panel was taken. */
bool port_touch_idle(void);

/* Prints the pixels that went to the panel, when the image keeps them (CONFIG_DOODLE_SCREEN). */
void port_print_screen(void);

/* What went to the panel since the last call: parts of the screen, their pixels and their time. */
struct port_updates {
	uint32_t parts;
	uint32_t pixels;
	uint32_t microseconds;
	uint32_t longest;
};

struct port_updates port_updates_take(void);

#endif
