#include <lvgl.h>
#include <soc.h>
#include <string.h>
#include <zephyr/dt-bindings/power/ambiq_power.h>
#include <zephyr/kernel.h>
#include <zephyr/linker/section_tags.h>
#include <zephyr/sys/printk.h>

#include "check.h"
#include "gallery.h"
#include "game.h"
#include "layout.h"
#include "model.h"
#include "port.h"
#include "strokes.h"
#include "tour.h"
#include "ui.h"

/* New ink waits for one slice of the work on a guess, and for the step that crosses its end. */
#define GUESS_SLICE_US   8000
#define PICTURE_SLICE_US 40000

#define DEMO_FACTS_US 8000000
#define DEMO_STEP_US  20000
#define DEMO_LOOK_US  2000000
#define REST_MS       60000

extern const uint8_t doodle_weights[], doodle_weights_end[];
extern const uint8_t doodle_samples[], doodle_samples_end[];
extern const uint8_t doodle_tour_samples[], doodle_tour_samples_end[];
extern const uint8_t doodle_pictures[], doodle_pictures_end[];
extern const char doodle_fingers[], doodle_fingers_end[];

static struct doodle_net net;
/* The network and the painter read and write this memory at every place, so it is the fast one. */
static __dtcm_bss_section struct doodle_model_memory memory;
static __dtcm_bss_section struct doodle_gallery gallery;
static struct doodle_game game;
static const struct doodle_area corners[] = DOODLE_SMALL_CORNERS;
static int64_t lifted;
/* The next line of the drawing to print, or -1 when nothing waits. */
static int32_t told = -1;
static uint32_t guess_count;
static uint32_t guess_total_ms;

/* The demo that a held button or a minute of rest starts: facts about the networks, then stored
 * drawings for ever. */
static struct {
	struct doodle_tour tour;
	enum {
		DEMO_OFF,
		DEMO_FACTS,
		DEMO_DRAW,
		DEMO_LOOK
	} state;
	int64_t due;
} demo;

static int64_t now_us(void)
{
	return (int64_t)k_ticks_to_us_floor64((uint64_t)k_uptime_ticks());
}

static uint32_t elapsed_ms(int64_t from)
{
	return (uint32_t)((now_us() - from) / 1000);
}

static void stop(const char *problem)
{
	printk("doodle: stopped: %s\n", problem);
	for (;;) {
		k_msleep(1000);
	}
}

static void changed(void)
{
	doodle_gallery_stop(&gallery);
	told = -1;
}

static void take_finger(const struct doodle_point *at)
{
	const struct doodle_news news = doodle_game_touch(&game, at);

	if (news.change == DOODLE_INK) {
		changed();
		ui_ink(news.from, news.to);
	} else if (news.change == DOODLE_CLEARED) {
		changed();
		ui_clear();
		printk("doodle: cleared\n");
	}
}

static void start_over(void)
{
	doodle_game_reset(&game);
	changed();
	ui_clear();
}

static bool stop_demo(void)
{
	if (demo.state == DEMO_OFF) {
		return false;
	}
	demo.state = DEMO_OFF;
	take_finger(NULL);
	start_over();
	printk("doodle: demo stopped\n");
	return true;
}

static void on_finger(const struct doodle_point *at)
{
	if (demo.state == DEMO_OFF) {
		take_finger(at);
	} else if (at != NULL && stop_demo()) {
		doodle_game_wake(&game, *at);
	}
}

static void on_clear(void)
{
	(void)stop_demo();
	start_over();
	printk("doodle: cleared\n");
}

static void count_guess(uint32_t took)
{
	guess_count += 1;
	guess_total_ms += took;
}

/* Nobody drew yet, so the first drawing of the demo gives the time of a guess. */
static void time_first_guess(void)
{
	enum doodle_tour_move move;
	struct doodle_point at;
	int64_t start;

	(void)doodle_tour_load(&demo.tour);
	while ((move = doodle_tour_move(&demo.tour, &at)) != DOODLE_TOUR_DONE) {
		doodle_game_touch(&game, move == DOODLE_TOUR_INK ? &at : NULL);
	}
	start = now_us();
	while (!doodle_game_step(&game)) {
	}
	count_guess(elapsed_ms(start));
	doodle_game_reset(&game);
}

static void begin_tour(void)
{
	doodle_tour_begin(&demo.tour, doodle_tour_samples,
			  (size_t)(doodle_tour_samples_end - doodle_tour_samples),
			  DOODLE_CANVAS_WIDTH, DOODLE_CANVAS_HEIGHT);
}

static void start_demo(void)
{
	struct ui_facts facts = {
		.names = DOODLE_MODEL_NAMES,
		.pictures = (uint32_t)gallery.pack.count,
		.network_bytes = (uint32_t)net.weight_bytes,
		.painter_bytes = (uint32_t)(doodle_pictures_end - doodle_pictures),
	};

	if (guess_count == 0) {
		begin_tour();
		time_first_guess();
	}
	facts.guess_ms = guess_total_ms / guess_count;
	begin_tour();
	ui_facts(&facts);
	demo.state = DEMO_FACTS;
	demo.due = now_us() + DEMO_FACTS_US;
	printk("doodle: demo starts, %u ms for a guess on average\n", (unsigned int)facts.guess_ms);
}

/* Nobody touched the screen for a while, so the drawing goes and the demo begins. */
static void on_rest(void)
{
	start_over();
	printk("doodle: no touch for %u s\n", REST_MS / 1000U);
	start_demo();
}

/* Works on the guess for one slice of time. It returns true when the guess is complete. */
static bool guess(void)
{
	const int64_t end = now_us() + GUESS_SLICE_US;

	while (now_us() < end) {
		if (doodle_game_step(&game)) {
			return true;
		}
	}
	return false;
}

static void show_guess(void)
{
	const struct doodle_guess *best = game.guesses;
	const uint32_t took = elapsed_ms(lifted);
	const struct doodle_drawing drawing = doodle_sketch_drawing(&game.sketch);
	enum doodle_show show = DOODLE_SHOW_NONE;

	count_guess(took);
	ui_guess(best, took);
	printk("doodle: %s, %s, %s in %u ms\n", doodle_model_names[best[0].class],
	       doodle_model_names[best[1].class], doodle_model_names[best[2].class],
	       (unsigned int)took);
	if (doodle_scores_sure(best)) {
		show = doodle_gallery_start(&gallery, doodle_model_names[best[0].class],
					    best[0].per_mille);
	} else {
		doodle_gallery_stop(&gallery);
		printk("doodle: not sure\n");
	}
	ui_picture_begin(show, doodle_gallery_free_corner(&drawing, corners, ARRAY_SIZE(corners),
							  DOODLE_BRUSH));
	if (IS_ENABLED(CONFIG_DOODLE_PRINT_INK)) {
		told = 0;
	}
}

/* Paints the picture of the guess for one slice of time. It returns false when none is in work. */
static bool grow(void)
{
	const int64_t end = now_us() + PICTURE_SLICE_US;
	struct doodle_rows rows;
	struct doodle_rows more;

	if (!doodle_gallery_more(&gallery, &rows)) {
		return false;
	}
	while (now_us() < end && doodle_gallery_more(&gallery, &more)) {
		rows.count += more.count;
	}
	ui_picture_rows(rows);
	if (!doodle_gallery_painting(&gallery)) {
		printk("doodle: its picture is complete after %u ms\n",
		       (unsigned int)elapsed_ms(lifted));
	}
	return true;
}

/* Prints one line of the drawing of the last guess. It returns false when nothing waits. */
static bool tell(void)
{
	char line[DOODLE_SKETCH_LINE_BYTES];
	uint16_t next;

	if (told < 0) {
		return false;
	}
	next = (uint16_t)told;
	if (doodle_sketch_line(&game.sketch, &next, line) != 0) {
		printk("doodle: ink %s\n", line);
		told = next;
	} else {
		printk("doodle: ink end\n");
		told = -1;
	}
	return true;
}

/* True until the guess, its picture and the lines about them are complete. */
static bool busy(void)
{
	return doodle_game_guessing(&game) || !game.guessed || doodle_gallery_painting(&gallery) ||
	       told >= 0;
}

static void demo_step(void)
{
	struct doodle_point at;

	if (demo.state == DEMO_LOOK && busy()) {
		demo.due = now_us() + DEMO_LOOK_US;
	}
	if (demo.state == DEMO_OFF || now_us() < demo.due) {
		return;
	}
	if (demo.state != DEMO_DRAW) {
		/* The start of the app read every drawing once, so this one is whole. */
		(void)doodle_tour_load(&demo.tour);
		start_over();
		demo.state = DEMO_DRAW;
		return;
	}
	demo.due = now_us() + DEMO_STEP_US;
	switch (doodle_tour_move(&demo.tour, &at)) {
	case DOODLE_TOUR_INK:
		take_finger(&at);
		return;
	case DOODLE_TOUR_LIFT:
		take_finger(NULL);
		return;
	case DOODLE_TOUR_DONE:
		demo.state = DEMO_LOOK;
		return;
	}
}

#ifdef CONFIG_DOODLE_SELF_CHECK
static void self_check(void)
{
	static __dtcm_bss_section struct doodle_check checking;
	const struct doodle_net_buffers buffers = doodle_model_buffers(&memory);
	const int64_t start = now_us();
	int64_t busy = 0;
	uint32_t slowest = 0;
	unsigned int equal = 0;
	size_t unused = 0;

	doodle_check_begin(&checking, doodle_samples,
			   (size_t)(doodle_samples_end - doodle_samples));
	for (;;) {
		const int64_t from = now_us();

		if (!doodle_check_step(&checking, &net, doodle_weights, &buffers)) {
			break;
		}
		busy += now_us() - from;
		/* The other threads need a turn between two drawings. */
		k_msleep(1);
	}
	if (checking.left != 0) {
		printk("doodle: data/samples.bin: a stored drawing is cut. Build the image again "
		       "from "
		       "the file of the repository\n");
	}
	printk("doodle: check " DOODLE_CHECK_REPORT "\n", (unsigned int)checking.report.drawings,
	       (unsigned int)checking.report.first, (unsigned int)checking.report.third,
	       (unsigned int)checking.report.digest);
	printk("doodle: %u us for each drawing, %u ms for all\n",
	       (unsigned int)(busy / MAX(checking.report.drawings, 1)),
	       (unsigned int)elapsed_ms(start));

	for (size_t index = 0; index < gallery.pack.count; index++) {
		const int64_t from = now_us();

		equal += doodle_gallery_as_trained(&gallery, index);
		slowest = MAX(slowest, elapsed_ms(from));
		k_msleep(1);
	}
	printk("doodle: " DOODLE_GALLERY_REPORT ", %u ms for the slowest\n", equal,
	       (unsigned int)gallery.pack.count, (unsigned int)slowest);
	k_thread_stack_space_get(k_current_get(), &unused);
	printk("doodle: main left %u of %u bytes of its stack unused\n", (unsigned int)unused,
	       (unsigned int)CONFIG_MAIN_STACK_SIZE);
}
#endif

#ifdef CONFIG_DOODLE_SCRIPT
/*
 * After the drawings the finger holds the button. It ends the demo with a tap on the canvas, rests
 * until the demo starts by itself, ends it with a stroke, holds the button again and ends the demo
 * with a short press. A minute later the demo starts by itself and goes on.
 */
static const struct {
	enum {
		HAND_DOWN,
		HAND_UP,
		HAND_PRINT
	} act;
	int16_t x;
	int16_t y;
	uint16_t wait_ms;
} hands[] = {
	{HAND_DOWN, 234, 429, 3500}, {HAND_UP, 234, 429, 1000}, {HAND_PRINT, 0, 0, 10500},
	{HAND_DOWN, 100, 300, 100},  {HAND_UP, 100, 300, 500},  {HAND_PRINT, 0, 0, 61500},
	{HAND_PRINT, 0, 0, 10500},   {HAND_DOWN, 140, 180, 50}, {HAND_DOWN, 200, 260, 50},
	{HAND_DOWN, 300, 340, 50},   {HAND_UP, 300, 340, 1500}, {HAND_PRINT, 0, 0, 100},
	{HAND_DOWN, 234, 429, 3500}, {HAND_UP, 234, 429, 9500}, {HAND_DOWN, 234, 429, 100},
	{HAND_UP, 234, 429, 500},    {HAND_PRINT, 0, 0, 0},
};

/* Draws the files of data/fingers through the touch input, one point in each turn of the loop. */
static struct {
	const char *text;
	struct doodle_point points[DOODLE_GAME_POINTS];
	uint16_t ends[DOODLE_GAME_STROKES];
	struct doodle_drawing drawing;
	size_t point;
	size_t stroke;
	size_t hand;
	enum {
		SCRIPT_NEXT,
		SCRIPT_DRAW,
		SCRIPT_WAIT,
		SCRIPT_HANDS,
		SCRIPT_DONE
	} state;
	int64_t due;
} script;

static void script_step(void)
{
	struct port_updates sent;
	const char *wrong;

	if (script.state == SCRIPT_DONE || now_us() < script.due) {
		return;
	}
	script.due = now_us() + 12000;
	switch (script.state) {
	case SCRIPT_NEXT:
		if (script.text == NULL) {
			script.text = doodle_fingers;
		}
		if (script.text >= doodle_fingers_end) {
			script.state = SCRIPT_HANDS;
			return;
		}
		wrong = doodle_strokes_parse(script.text, strlen(script.text), script.points,
					     DOODLE_GAME_POINTS, script.ends, DOODLE_GAME_STROKES,
					     &script.drawing);
		script.text += strlen(script.text) + 1;
		if (wrong != NULL) {
			printk("doodle: data/fingers: %s. Correct the file of this drawing\n",
			       wrong);
			return;
		}
		on_clear();
		lv_refr_now(NULL);
		(void)port_updates_take();
		script.point = 0;
		script.stroke = 0;
		script.state = SCRIPT_DRAW;
		return;
	case SCRIPT_DRAW:
		if (script.stroke == script.drawing.stroke_count) {
			script.state = SCRIPT_WAIT;
			return;
		}
		if (script.point == script.ends[script.stroke]) {
			port_touch(script.points[script.point - 1].x + DOODLE_CANVAS_X,
				   script.points[script.point - 1].y + DOODLE_CANVAS_Y, false);
			script.stroke += 1;
			return;
		}
		port_touch(script.points[script.point].x + DOODLE_CANVAS_X,
			   script.points[script.point].y + DOODLE_CANVAS_Y, true);
		script.point += 1;
		return;
	case SCRIPT_WAIT:
		if (!port_touch_idle() || busy()) {
			return;
		}
		/* One more refresh, so the last rows of the picture are on the panel. */
		lv_refr_now(NULL);
		sent = port_updates_take();
		printk("doodle: the panel took %u parts with %u pixels in %u ms, %u us for the "
		       "longest\n",
		       (unsigned int)sent.parts, (unsigned int)sent.pixels,
		       (unsigned int)(sent.microseconds / 1000), (unsigned int)sent.longest);
		port_print_screen();
		script.due = now_us() + 1500000;
		script.state = SCRIPT_NEXT;
		return;
	case SCRIPT_HANDS:
		if (script.hand == ARRAY_SIZE(hands)) {
			printk("doodle: script done\n");
			script.state = SCRIPT_DONE;
			return;
		}
		if (hands[script.hand].act == HAND_PRINT) {
			lv_refr_now(NULL);
			port_print_screen();
		} else {
			port_touch(hands[script.hand].x, hands[script.hand].y,
				   hands[script.hand].act == HAND_DOWN);
		}
		script.due = now_us() + hands[script.hand].wait_ms * 1000;
		script.hand += 1;
		return;
	default:
		return;
	}
}
#endif

int main(void)
{
	static const struct ui_events events = {
		.finger = on_finger, .clear = on_clear, .hold = start_demo};
	const char *wrong;
	int mode;

	mode = apollo5x_set_performance_mode(AMBIQ_POWER_MODE_HIGH_PERFORMANCE);
	wrong = port_start();
	if (wrong == NULL) {
		ui_start(&events);
		lv_timer_handler();
	}
	if (IS_ENABLED(CONFIG_DOODLE_SELF_CHECK) || IS_ENABLED(CONFIG_DOODLE_SCRIPT)) {
		/* The serial port of the debug probe loses the first lines after a reset. */
		k_msleep(4000);
	}
	printk("doodle: start, high performance mode result %d\n", mode);
	if (wrong != NULL) {
		stop(wrong);
	}
	wrong = doodle_model_plan(&net);
	if (wrong != NULL) {
		stop(wrong);
	}
	if ((size_t)(doodle_weights_end - doodle_weights) != net.weight_bytes) {
		stop("data/weights.bin does not fit the network of src/doodle/model.c. Build the "
		     "image "
		     "again from the file of the repository");
	}
	if (!doodle_gallery_init(&gallery, doodle_pictures,
				 (size_t)(doodle_pictures_end - doodle_pictures), ui_whole_frame(),
				 ui_small_frame())) {
		stop("data/pictures.bin is no pack of pictures. Build the image again from the "
		     "file of "
		     "the repository");
	}
	doodle_game_init(&game, &net, doodle_weights, doodle_model_buffers(&memory),
			 DOODLE_CANVAS_WIDTH, DOODLE_CANVAS_HEIGHT);
	game.one_line = DOODLE_MODEL_ZERO;
	begin_tour();
	do {
		if (!doodle_tour_load(&demo.tour)) {
			stop("data/tour.bin has a cut drawing. Build the image again from the "
			     "file of the repository");
		}
	} while (demo.tour.next != demo.tour.size);
#ifdef CONFIG_DOODLE_SELF_CHECK
	self_check();
#endif
	printk("doodle: ready, %u names, %u pictures\n", (unsigned int)DOODLE_MODEL_NAMES,
	       (unsigned int)gallery.pack.count);
	lifted = now_us();
	/* The self-check takes longer than the minute of rest. */
	lv_display_trigger_activity(NULL);
	for (;;) {
		const bool was_guessing = doodle_game_guessing(&game);
		const uint32_t wait = lv_timer_handler();

#ifdef CONFIG_DOODLE_SCRIPT
		script_step();
#endif
		if (demo.state == DEMO_OFF && lv_display_get_inactive_time(NULL) >= REST_MS) {
			on_rest();
		}
		demo_step();
		if (!doodle_game_guessing(&game)) {
			/* A line of the drawing and a slice of the picture share each turn, so the
			 * printing does not delay the picture.
			 */
			const bool printed = tell();
			const bool painted = grow();

			if (!printed && !painted) {
				k_msleep(MIN(wait, 2));
			}
			continue;
		}
		if (!was_guessing) {
			lifted = now_us();
		}
		if (guess()) {
			show_guess();
		}
	}
	return 0;
}
