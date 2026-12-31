#include <zephyr/kernel.h>
#include <zephyr/device.h>
#include <zephyr/drivers/display.h>
#include <zephyr/sys/printk.h>
#include <zephyr/dt-bindings/power/ambiq_power.h>
#include <soc.h>

#include "pad.h"

#define SIDE       468
#define BAR_ROWS   117
#define MARK_LEFT  214
#define MARK_WIDTH 40

/* The display controller reads the pixels from memory by itself, so they must not wait in the data
 * cache. */
static uint8_t bar[SIDE * BAR_ROWS * 2] Z_GENERIC_SECTION(SRAM_NO_CACHE);

static const struct device *const display = DEVICE_DT_GET(DT_CHOSEN(zephyr_display));

static int paint(uint16_t top, uint16_t rows, uint16_t color)
{
	const struct display_buffer_descriptor area = {
		.buf_size = SIDE * rows * 2, .width = SIDE, .height = rows, .pitch = SIDE};

	for (size_t pixel = 0; pixel < (size_t)SIDE * rows; pixel++) {
		const size_t column = pixel % SIDE;
		/* A black mark in the middle shows a wrong row length: it would lean. */
		const uint16_t value =
			column >= MARK_LEFT && column < MARK_LEFT + MARK_WIDTH ? 0 : color;

		bar[2 * pixel] = value & 0xff;
		bar[2 * pixel + 1] = value >> 8;
	}
	return display_write(display, 0, top, &area, bar);
}

static void on_touch(int16_t x, int16_t y, bool down)
{
	static bool was_down;
	static int64_t told;

	if (down != was_down || (down && k_uptime_get() - told >= 100)) {
		told = k_uptime_get();
		if (down) {
			printk("doodle: touch at %d,%d\n", x, y);
		} else {
			printk("doodle: touch lifted\n");
		}
	}
	was_down = down;
}

int main(void)
{
	static const uint16_t colors[4] = {0xf800, 0x07e0, 0x001f, 0xffff};
	struct display_capabilities panel;
	const char *wrong;
	int result;

	/* The J-Link serial port loses the first lines after a reset. */
	k_msleep(4000);
	result = apollo5x_set_performance_mode(AMBIQ_POWER_MODE_HIGH_PERFORMANCE);
	printk("doodle: panel test, high performance mode result %d\n", result);
	if (!device_is_ready(display)) {
		printk("doodle: the display is not ready\n");
		return 0;
	}
	display_get_capabilities(display, &panel);
	printk("doodle: display %u x %u, pixel format %u\n", (unsigned int)panel.x_resolution,
	       (unsigned int)panel.y_resolution, (unsigned int)panel.current_pixel_format);
	for (int index = 0; index < 4; index++) {
		const int64_t start = k_uptime_ticks();

		result = paint(index * BAR_ROWS, BAR_ROWS, colors[index]);
		printk("doodle: bar %d result %d, %u us\n", index, result,
		       (unsigned int)k_ticks_to_us_floor64(k_uptime_ticks() - start));
	}
	result = display_blanking_off(display);
	printk("doodle: bars on the screen from the top: red, green, blue, white, result %d\n",
	       result);
	wrong = pad_start(on_touch);
	printk("doodle: touch panel: %s\n", wrong == NULL ? "ready" : wrong);
	for (;;) {
		k_msleep(1000);
	}
	return 0;
}
