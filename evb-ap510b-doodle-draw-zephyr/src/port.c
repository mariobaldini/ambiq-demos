#include "port.h"

#include <lvgl.h>
#include <string.h>
#include <zephyr/cache.h>
#include <zephyr/device.h>
#include <zephyr/drivers/display.h>
#include <zephyr/kernel.h>
#include <zephyr/sys/atomic.h>
#include <zephyr/sys/printk.h>

#include "layout.h"
#include "pad.h"

/* The panel takes rows without a gap between them, as LVGL paints them with this setting. */
BUILD_ASSERT(CONFIG_LV_DRAW_BUF_STRIDE_ALIGN == 1);
BUILD_ASSERT(DOODLE_SCREEN_SIDE % 4 == 0);

struct touch {
	int16_t x;
	int16_t y;
	uint8_t down;
};

static const struct device *const panel = DEVICE_DT_GET(DT_CHOSEN(zephyr_display));

/*
 * LVGL paints each change into this memory, and the panel takes it from here. It holds the whole
 * screen, so a change is always one window. With windows of 48 rows, the first two rows of the last
 * and shorter one stayed dark on the glass, although the display controller had sent them.
 */
static uint8_t part[DOODLE_SCREEN_SIDE * DOODLE_SCREEN_SIDE * 2] __aligned(32);

K_MSGQ_DEFINE(touches, sizeof(struct touch), 64, 2);
static atomic_t lost;

#ifdef CONFIG_DOODLE_SCREEN
static uint16_t sent[DOODLE_SCREEN_SIDE * DOODLE_SCREEN_SIDE];

static void keep(const lv_area_t *area, const uint8_t *pixels)
{
	const size_t width = (size_t)lv_area_get_width(area);

	for (int32_t y = area->y1; y <= area->y2; y++) {
		memcpy(&sent[(size_t)y * DOODLE_SCREEN_SIDE + (size_t)area->x1],
		       pixels + (size_t)(y - area->y1) * width * 2, width * 2);
	}
}

void port_print_screen(void)
{
	for (size_t y = 0; y < DOODLE_SCREEN_SIDE; y++) {
		const uint16_t *row = &sent[y * DOODLE_SCREEN_SIDE];
		size_t x = 0;

		/* Each run is a count of equal pixels and their 16 bits. */
		printk("doodle: screen %u", (unsigned int)y);
		while (x < DOODLE_SCREEN_SIDE) {
			size_t run = 1;

			while (x + run < DOODLE_SCREEN_SIDE && row[x + run] == row[x]) {
				run += 1;
			}
			printk(" %u:%04x", (unsigned int)run, row[x]);
			x += run;
		}
		printk("\n");
	}
	printk("doodle: screen end\n");
}
#else
static void keep(const lv_area_t *area, const uint8_t *pixels)
{
	ARG_UNUSED(area);
	ARG_UNUSED(pixels);
}

void port_print_screen(void)
{
}
#endif

static struct port_updates updates;

struct port_updates port_updates_take(void)
{
	const struct port_updates taken = updates;

	updates = (struct port_updates){0};
	return taken;
}

static void flush(lv_display_t *display, const lv_area_t *area, uint8_t *pixels)
{
	const struct display_buffer_descriptor block = {
		.buf_size = lv_area_get_size(area) * 2,
		.width = (uint16_t)lv_area_get_width(area),
		.height = (uint16_t)lv_area_get_height(area),
		.pitch = (uint16_t)lv_area_get_width(area),
	};
	const uint32_t start = k_cycle_get_32();
	uint32_t took;

	keep(area, pixels);
	/* The display controller reads the pixels from memory by itself, so they must not wait in
	 * the data cache.
	 */
	sys_cache_data_flush_range(pixels, block.buf_size);
	display_write(panel, (uint16_t)area->x1, (uint16_t)area->y1, &block, pixels);
	took = k_cyc_to_us_floor32(k_cycle_get_32() - start);
	updates.parts += 1;
	updates.pixels += lv_area_get_size(area);
	updates.microseconds += took;
	updates.longest = MAX(updates.longest, took);
	lv_display_flush_ready(display);
}

/*
 * The row length that the display controller takes for a window is not in the sources of its
 * driver. A width of whole 32-bit words needs no rounding there, whatever the rule is. Panels of
 * this kind often take only windows of whole pixel pairs, and whether this one does was not
 * measured, so the rows come in pairs too.
 */
static void whole_words(lv_event_t *event)
{
	lv_area_t *area = lv_event_get_invalidated_area(event);

	area->x1 &= ~3;
	area->x2 |= 3;
	area->y1 &= ~1;
	area->y2 |= 1;
}

/* The touch chip reports through the system work queue, so a report never waits for the network. */
void port_touch(int16_t x, int16_t y, bool down)
{
	const struct touch report = {.x = x, .y = y, .down = down};

	if (k_msgq_put(&touches, &report, K_NO_WAIT) != 0) {
		atomic_set(&lost, 1);
	}
}

bool port_touch_idle(void)
{
	return k_msgq_num_used_get(&touches) == 0 && atomic_get(&lost) == 0;
}

static void read_touch(lv_indev_t *pointer, lv_indev_data_t *data)
{
	static struct touch last;

	ARG_UNUSED(pointer);
	/* Reports were lost, so the lift of the finger may be among them: the finger counts as up.
	 */
	if (atomic_cas(&lost, 1, 0)) {
		k_msgq_purge(&touches);
		last.down = 0;
	} else {
		(void)k_msgq_get(&touches, &last, K_NO_WAIT);
	}
	data->point.x = last.x;
	data->point.y = last.y;
	data->state = last.down ? LV_INDEV_STATE_PRESSED : LV_INDEV_STATE_RELEASED;
	data->continue_reading = k_msgq_num_used_get(&touches) != 0;
}

const char *port_start(void)
{
	struct display_capabilities found;
	lv_display_t *display;
	lv_indev_t *pointer;

	if (!device_is_ready(panel)) {
		return "the display is not ready";
	}
	display_get_capabilities(panel, &found);
	if (found.x_resolution != DOODLE_SCREEN_SIDE || found.y_resolution != DOODLE_SCREEN_SIDE ||
	    found.current_pixel_format != PIXEL_FORMAT_RGB_565) {
		return "the display is not 468 x 468 pixels of 16 bits. Build with panel.overlay";
	}
	lv_init();
	lv_tick_set_cb(k_uptime_get_32);
	display = lv_display_create(DOODLE_SCREEN_SIDE, DOODLE_SCREEN_SIDE);
	if (display == NULL) {
		return "LVGL has no memory for the display. Raise CONFIG_LV_Z_MEM_POOL_SIZE in "
		       "prj.conf";
	}
	lv_display_set_buffers(display, part, NULL, sizeof(part), LV_DISPLAY_RENDER_MODE_PARTIAL);
	lv_display_set_flush_cb(display, flush);
	lv_display_add_event_cb(display, whole_words, LV_EVENT_INVALIDATE_AREA, NULL);
	pointer = lv_indev_create();
	if (pointer == NULL) {
		return "LVGL has no memory for the touch input. Raise CONFIG_LV_Z_MEM_POOL_SIZE in "
		       "prj.conf";
	}
	lv_indev_set_type(pointer, LV_INDEV_TYPE_POINTER);
	lv_indev_set_read_cb(pointer, read_touch);
	if (display_blanking_off(panel) != 0) {
		return "the display stays dark";
	}
	return pad_start(port_touch);
}
