#include "pad.h"

#include <string.h>
#include <zephyr/device.h>
#include <zephyr/drivers/gpio.h>
#include <zephyr/drivers/i2c.h>
#include <zephyr/kernel.h>

#include "touch.h"

#define PAD DT_CHOSEN(zephyr_touch)

#define RESET_MS 10
/* The chip answers its first requests with zeros or not at all until its program runs. */
#define START_MS 200

static const uint8_t name_address[] = {0x20, 0x00, 0x00, 0x14};
static const uint8_t report_address[] = {0x20, 0x00, 0x00, 0x2c};

static const struct i2c_dt_spec bus = I2C_DT_SPEC_GET(PAD);
static const struct gpio_dt_spec ready = GPIO_DT_SPEC_GET(PAD, int_gpios);
static const struct gpio_dt_spec reset = GPIO_DT_SPEC_GET(PAD, reset_gpios);

static struct gpio_callback on_ready;
static void (*tell)(int16_t x, int16_t y, bool down);

/*
 * The address goes out in a transfer of its own. In a combined transfer the I2C driver of the
 * workspace turned the order of its bytes around in one release and not in another.
 */
static int read_chip(const uint8_t address[4], uint8_t bytes[DOODLE_TOUCH_BYTES])
{
	const int result = i2c_write_dt(&bus, address, 4);

	return result != 0 ? result : i2c_read_dt(&bus, bytes, DOODLE_TOUCH_BYTES);
}

static void take_report(struct k_work *work)
{
	static struct doodle_touch touch;
	uint8_t report[DOODLE_TOUCH_BYTES];
	enum doodle_touch_news news;

	ARG_UNUSED(work);
	news = read_chip(report_address, report) == 0 ? doodle_touch_take(&touch, report)
						      : doodle_touch_lost(&touch);
	if (news != DOODLE_TOUCH_SAME) {
		tell(touch.x, touch.y, news == DOODLE_TOUCH_MOVED);
	}
}

static K_WORK_DEFINE(reading, take_report);

static void report_is_ready(const struct device *port, struct gpio_callback *callback,
			    uint32_t pins)
{
	ARG_UNUSED(port);
	ARG_UNUSED(callback);
	ARG_UNUSED(pins);
	k_work_submit(&reading);
}

const char *pad_start(void (*report)(int16_t x, int16_t y, bool down))
{
	uint8_t head[DOODLE_TOUCH_BYTES];

	tell = report;
	if (!i2c_is_ready_dt(&bus) || !gpio_is_ready_dt(&ready) || !gpio_is_ready_dt(&reset)) {
		return "the bus or a pin of the touch chip is not ready";
	}
	if (gpio_pin_configure_dt(&reset, GPIO_OUTPUT_ACTIVE) != 0) {
		return "the reset pin of the touch chip does not work";
	}
	k_msleep(RESET_MS);
	gpio_pin_set_dt(&reset, 0);
	k_msleep(START_MS);
	if (read_chip(name_address, head) != 0 || memcmp(head + 4, "CHSC", 4) != 0) {
		return "the touch chip does not answer with its name. Check the cable of the "
		       "display module";
	}
	gpio_init_callback(&on_ready, report_is_ready, BIT(ready.pin));
	if (gpio_pin_configure_dt(&ready, GPIO_INPUT) != 0 ||
	    gpio_add_callback(ready.port, &on_ready) != 0 ||
	    gpio_pin_interrupt_configure_dt(&ready, GPIO_INT_EDGE_TO_ACTIVE) != 0) {
		return "the interrupt pin of the touch chip does not work";
	}
	/* A finger that touched before the interrupt was on left its report in the chip. */
	k_work_submit(&reading);
	return NULL;
}
