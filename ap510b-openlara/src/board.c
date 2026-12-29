#include "study.h"
#include <zephyr/drivers/display.h>
#include <zephyr/drivers/gpio.h>
#include <zephyr/dt-bindings/power/ambiq_power.h>
#include <zephyr/input/input.h>
#include <zephyr/kernel.h>
#include <zephyr/pm/device_runtime.h>
#include <soc.h>
#include <string.h>

// Never hand the placeholder to the parser. Retain both this object and
// study_level at link time even though the test uses only original geometry.
const uint8_t level_placeholder[SLOT_BYTES] __aligned(32) = {0};
static uint16_t panel[panel_side * panel_side] __aligned(32)
    __attribute__((section("SRAM_NO_CACHE")));
static const struct device *const lcd = DEVICE_DT_GET(DT_CHOSEN(zephyr_display));
static const struct device *const ram = DEVICE_DT_GET(DT_CHOSEN(ambiq_psram));
static const struct device *const sensor = DEVICE_DT_GET(DT_CHOSEN(zephyr_touch));
static const struct gpio_dt_spec reset_replay = GPIO_DT_SPEC_GET(DT_ALIAS(sw1), gpios);
K_MSGQ_DEFINE(contacts, sizeof(struct contact), 32, 4);
static atomic_t lost;

static void receive(struct input_event *event, void *unused) {
    ARG_UNUSED(unused);
    static struct contact c;
    if (event->type == INPUT_EV_ABS) {
        if (event->code == INPUT_ABS_X) c.x = event->value;
        if (event->code == INPUT_ABS_Y) c.y = event->value;
    }
    if (event->type == INPUT_EV_KEY && event->code == INPUT_BTN_TOUCH) {
        c.active = event->value != 0;
        c.ms = k_uptime_get_32();
        if (k_msgq_put(&contacts, &c, K_NO_WAIT) != 0) atomic_set(&lost, 1);
    }
}
INPUT_CALLBACK_DEFINE(DEVICE_DT_GET(DT_CHOSEN(zephyr_touch)), receive, NULL);

static int present(const uint16_t *pixels) {
    const struct display_buffer_descriptor desc = {
        .buf_size = sizeof(panel), .width = panel_side, .height = panel_side, .pitch = panel_side
    };
    const int start = (panel_side - render_h) / 2 * panel_side + (panel_side - render_w) / 2;
    for (int y = 0; y < render_h; ++y)
        memcpy(panel + start + y * panel_side, pixels + y * render_w, render_w * sizeof(*pixels));
    return display_write(lcd, 0, 0, &desc, panel);
}

int main(void) {
    struct display_capabilities caps;
    if (!device_is_ready(lcd) || !device_is_ready(ram) || pm_device_runtime_get(ram) < 0) {
        printk("Display or PSRAM unavailable\n");
        return 1;
    }
    display_get_capabilities(lcd, &caps);
    if (caps.x_resolution != panel_side || caps.y_resolution != panel_side ||
        caps.current_pixel_format != PIXEL_FORMAT_RGB_565) {
        printk("Expected a 468 x 468 RGB565 panel\n");
        return 2;
    }
    if (apollo5x_set_performance_mode(AMBIQ_POWER_MODE_HIGH_PERFORMANCE) != 0)
        printk("High performance mode unavailable\n");
    engine_heap_init();
    memset(panel, 0, sizeof(panel));
    const bool button = gpio_is_ready_dt(&reset_replay) &&
                        gpio_pin_configure_dt(&reset_replay, GPIO_INPUT) == 0;
    printk("Geometry test only, level slot %u bytes, touch %s\n",
           (unsigned)sizeof(level_placeholder), device_is_ready(sensor) ? "ready" : "unavailable");
    study_begin();

    uint64_t next = k_uptime_get() * 30;
    uint32_t last = k_uptime_get_32(), frames = 0, ticks = 0;
    bool was_down = false;
    for (;;) {
        struct contact c;
        const bool pressed = button && gpio_pin_get_dt(&reset_replay) > 0;
        if (atomic_set(&lost, 0) || (pressed && !was_down)) {
            k_msgq_purge(&contacts);
            study_reset();
        }
        was_down = pressed;
        while (k_msgq_get(&contacts, &c, K_NO_WAIT) == 0) study_contact(c);

        const int64_t now = k_uptime_get();
        study_tick((uint32_t)now);
        if (!(ticks++ & 1)) {
            if (present(study_draw()) < 0) {
                printk("Display submission failed\n");
                return 3;
            }
            ++frames;
        }
        if ((uint32_t)now - last >= 2000) {
            printk("Geometry frames %u in %u ms, peak heap %u B\n",
                   frames, (uint32_t)now - last, (unsigned)engine_peak());
            frames = 0;
            last = now;
        }

        // Deadlines in 1/30 ms keep 30 Hz exact without rounding each tick.
        next += 1000;
        int64_t delay = (int64_t)next - k_uptime_get() * 30;
        if (delay > 0) k_msleep((delay + 29) / 30);
        else if (delay < -3000) next = k_uptime_get() * 30;
    }
}
