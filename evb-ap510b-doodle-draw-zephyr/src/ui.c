#include "ui.h"

#include <lvgl.h>
#include <stdio.h>
#include <string.h>
#include <zephyr/sys/util.h>

#include "layout.h"
#include "model.h"

#define BACKGROUND 0x0a0f16
#define PAPER      0x17212e
#define BRIGHT     0xf6f2e6
#define QUIET      0x8294a6
#define TRACK      0x1f2b39
#define ACCENT     0xffb347

#define TITLE_WIDTH    280
/* Letters such as g reach below the line, and the canvas starts below them. */
#define TITLE_BASELINE (DOODLE_CANVAS_Y - 15)
#define NOTE_WIDTH     150
#define NOTE_BASELINE  29
#define ROWS_TOP       (DOODLE_CANVAS_Y + DOODLE_CANVAS_HEIGHT + 6)
#define ROW_HEIGHT     22
#define NAME_LEFT      92
#define NAME_WIDTH     188
#define BAR_LEFT       (NAME_LEFT + NAME_WIDTH + 8)
#define BAR_WIDTH      88
#define BAR_HEIGHT     12
#define BUTTON_WIDTH   138
#define BUTTON_HEIGHT  42
#define BUTTON_TOP     408
#define HOLD_MS        3000
#define FACTS_TOP      (DOODLE_CANVAS_Y + 46)
#define FACTS_PITCH    42
#define FACTS_MIDDLE   186

LV_DRAW_BUF_DEFINE_STATIC(sheet, DOODLE_CANVAS_WIDTH, DOODLE_CANVAS_HEIGHT, LV_COLOR_FORMAT_RGB565);
LV_DRAW_BUF_DEFINE_STATIC(over, DOODLE_CANVAS_WIDTH, DOODLE_CANVAS_HEIGHT, LV_COLOR_FORMAT_RGB565);
LV_DRAW_BUF_DEFINE_STATIC(corner, DOODLE_SMALL_SIDE, DOODLE_SMALL_SIDE, LV_COLOR_FORMAT_RGB565);

/* The painter writes rows without a gap between them, as LVGL keeps them with this setting. */
BUILD_ASSERT(CONFIG_LV_DRAW_BUF_STRIDE_ALIGN == 1);
/*
 * LVGL writes two and four bytes of a pixel at once. Without this setting the three pictures below
 * start at odd addresses, and the first line of ink stops the processor.
 */
BUILD_ASSERT(
	CONFIG_LV_ATTRIBUTE_MEM_ALIGN_SIZE >= CONFIG_LV_DRAW_BUF_ALIGN,
	"prj.conf: set CONFIG_LV_ATTRIBUTE_MEM_ALIGN_SIZE to CONFIG_LV_DRAW_BUF_ALIGN or more");

static const struct doodle_area corners[] = DOODLE_SMALL_CORNERS;

static struct ui_events events;
static lv_obj_t *title;
static lv_obj_t *note;
static lv_obj_t *canvas;
static lv_obj_t *whole;
static lv_obj_t *small;
static lv_obj_t *numbers;
static lv_obj_t *meanings;
static lv_obj_t *names[3];
static lv_obj_t *bars[3];
/* The picture that is on the screen or grows, and the place of a small one. */
static enum doodle_show picture;
static struct doodle_area place;
static bool inked;
static bool guessed;

/* The round glass is narrower at the top of taller letters, so a long name takes a smaller font. */
static const struct {
	const lv_font_t *font;
	int32_t width;
} title_fonts[] = {
	{&lv_font_montserrat_36, 214},
	{&lv_font_montserrat_28, 262},
	{&lv_font_montserrat_20, TITLE_WIDTH},
};

/*
 * LVGL cuts a colour to the 16 bits of a pixel, and the pictures of the painter are rounded to
 * them. A colour that is rounded first gives the same pixel in both, so the paper around a small
 * picture has no edge.
 */
static lv_color_t tone(uint32_t color)
{
	const uint32_t red = (((color >> 16) & 0xff) * 31 + 127) / 255;
	const uint32_t green = (((color >> 8) & 0xff) * 63 + 127) / 255;
	const uint32_t blue = ((color & 0xff) * 31 + 127) / 255;

	return lv_color_make((uint8_t)(red << 3), (uint8_t)(green << 2), (uint8_t)(blue << 3));
}

static int32_t top_of(const lv_font_t *font, int32_t baseline)
{
	return baseline - (font->line_height - font->base_line);
}

static void set_title(const char *text, uint32_t color)
{
	const lv_font_t *font = title_fonts[ARRAY_SIZE(title_fonts) - 1].font;

	for (size_t choice = 0; choice < ARRAY_SIZE(title_fonts); choice++) {
		lv_point_t size;

		lv_text_get_size(&size, text, title_fonts[choice].font, 0, 0, LV_COORD_MAX,
				 LV_TEXT_FLAG_NONE);
		if (size.x <= title_fonts[choice].width) {
			font = title_fonts[choice].font;
			break;
		}
	}
	lv_obj_set_style_text_font(title, font, 0);
	lv_obj_set_style_text_color(title, tone(color), 0);
	lv_obj_set_size(title, TITLE_WIDTH, font->line_height);
	lv_obj_set_pos(title, (DOODLE_SCREEN_SIDE - TITLE_WIDTH) / 2, top_of(font, TITLE_BASELINE));
	lv_label_set_text(title, text);
}

static void set_hidden(lv_obj_t *object, bool hidden)
{
	if (hidden) {
		lv_obj_add_flag(object, LV_OBJ_FLAG_HIDDEN);
	} else {
		lv_obj_remove_flag(object, LV_OBJ_FLAG_HIDDEN);
	}
}

static void hide_picture(void)
{
	picture = DOODLE_SHOW_NONE;
	set_hidden(whole, true);
	set_hidden(small, true);
}

static void hide_guess(void)
{
	guessed = false;
	set_hidden(note, true);
	for (size_t row = 0; row < 3; row++) {
		set_hidden(names[row], true);
		set_hidden(bars[row], true);
	}
}

static lv_obj_t *label(lv_obj_t *parent, int32_t left, int32_t width, int32_t baseline,
		       lv_text_align_t align, uint32_t color)
{
	const lv_font_t *font = &lv_font_montserrat_16;
	lv_obj_t *made = lv_label_create(parent);

	lv_label_set_long_mode(made, LV_LABEL_LONG_MODE_CLIP);
	lv_obj_set_style_text_font(made, font, 0);
	lv_obj_set_style_text_align(made, align, 0);
	lv_obj_set_style_text_color(made, tone(color), 0);
	lv_obj_set_size(made, width, font->line_height);
	lv_obj_set_pos(made, left, top_of(font, baseline));
	lv_label_set_text(made, "");
	return made;
}

/* One column of the facts. The lines of both have the same distance, whatever their fonts are. */
static lv_obj_t *column(lv_obj_t *parent, int32_t left, int32_t width, lv_text_align_t align,
			const lv_font_t *font, uint32_t color)
{
	lv_obj_t *made = label(parent, left, width, 0, align, color);

	lv_obj_set_style_text_font(made, font, 0);
	lv_obj_set_style_text_line_space(made, FACTS_PITCH - font->line_height, 0);
	lv_obj_set_height(made, LV_SIZE_CONTENT);
	lv_obj_set_y(made, top_of(font, FACTS_TOP));
	return made;
}

static lv_obj_t *image(lv_obj_t *parent, lv_draw_buf_t *pixels, int32_t radius)
{
	lv_obj_t *made = lv_image_create(parent);

	lv_image_set_src(made, pixels);
	lv_obj_set_style_radius(made, radius, 0);
	lv_obj_add_flag(made, LV_OBJ_FLAG_HIDDEN);
	return made;
}

/* Every touch outside the button comes here, so a finger that slides onto the canvas draws. */
static void on_screen(lv_event_t *event)
{
	lv_point_t at;
	struct doodle_point point;

	if (lv_event_get_code(event) != LV_EVENT_PRESSING) {
		events.finger(NULL);
		return;
	}
	lv_indev_get_point(lv_indev_active(), &at);
	point.x = (int16_t)(at.x - DOODLE_CANVAS_X);
	point.y = (int16_t)(at.y - DOODLE_CANVAS_Y);
	events.finger(&point);
}

static void on_button(lv_event_t *event)
{
	LV_UNUSED(event);
	events.clear();
}

static void on_hold(lv_event_t *event)
{
	LV_UNUSED(event);
	events.hold();
}

void ui_start(const struct ui_events *callbacks)
{
	lv_obj_t *screen = lv_screen_active();
	lv_obj_t *button;
	lv_obj_t *text;

	events = *callbacks;
	LV_DRAW_BUF_INIT_STATIC(sheet);
	LV_DRAW_BUF_INIT_STATIC(over);
	LV_DRAW_BUF_INIT_STATIC(corner);

	lv_obj_set_style_bg_color(screen, tone(BACKGROUND), 0);
	lv_obj_set_style_bg_opa(screen, LV_OPA_COVER, 0);
	lv_obj_remove_flag(screen, LV_OBJ_FLAG_SCROLLABLE);
	lv_obj_add_event_cb(screen, on_screen, LV_EVENT_PRESSING, NULL);
	lv_obj_add_event_cb(screen, on_screen, LV_EVENT_RELEASED, NULL);

	title = lv_label_create(screen);
	lv_label_set_long_mode(title, LV_LABEL_LONG_MODE_CLIP);
	lv_obj_set_style_text_align(title, LV_TEXT_ALIGN_CENTER, 0);
	note = label(screen, (DOODLE_SCREEN_SIDE - NOTE_WIDTH) / 2, NOTE_WIDTH, NOTE_BASELINE,
		     LV_TEXT_ALIGN_CENTER, ACCENT);

	canvas = lv_canvas_create(screen);
	lv_canvas_set_draw_buf(canvas, &sheet);
	lv_obj_set_pos(canvas, DOODLE_CANVAS_X, DOODLE_CANVAS_Y);
	lv_obj_set_style_radius(canvas, DOODLE_CANVAS_CORNER, 0);
	whole = image(screen, &over, DOODLE_CANVAS_CORNER);
	lv_obj_set_pos(whole, DOODLE_CANVAS_X, DOODLE_CANVAS_Y);
	small = image(screen, &corner, 0);
	numbers = column(screen, DOODLE_CANVAS_X, FACTS_MIDDLE - DOODLE_CANVAS_X,
			 LV_TEXT_ALIGN_RIGHT, &lv_font_montserrat_28, ACCENT);
	meanings = column(screen, FACTS_MIDDLE + 14,
			  DOODLE_CANVAS_X + DOODLE_CANVAS_WIDTH - FACTS_MIDDLE - 14,
			  LV_TEXT_ALIGN_LEFT, &lv_font_montserrat_20, BRIGHT);

	for (size_t row = 0; row < 3; row++) {
		const int32_t top = ROWS_TOP + (int32_t)row * ROW_HEIGHT;
		const uint32_t color = row == 0 ? BRIGHT : QUIET;

		names[row] =
			label(screen, NAME_LEFT, NAME_WIDTH, top + 16, LV_TEXT_ALIGN_RIGHT, color);
		bars[row] = lv_bar_create(screen);
		/* A finger that starts on a bar belongs to the screen, like one beside it. */
		lv_obj_remove_flag(bars[row], LV_OBJ_FLAG_CLICKABLE);
		lv_obj_set_pos(bars[row], BAR_LEFT, top + 5);
		lv_obj_set_size(bars[row], BAR_WIDTH, BAR_HEIGHT);
		lv_bar_set_range(bars[row], 0, BAR_WIDTH);
		lv_obj_set_style_radius(bars[row], LV_RADIUS_CIRCLE, LV_PART_MAIN);
		lv_obj_set_style_bg_color(bars[row], tone(TRACK), LV_PART_MAIN);
		lv_obj_set_style_bg_opa(bars[row], LV_OPA_COVER, LV_PART_MAIN);
		lv_obj_set_style_radius(bars[row], LV_RADIUS_CIRCLE, LV_PART_INDICATOR);
		lv_obj_set_style_bg_color(bars[row], tone(row == 0 ? ACCENT : QUIET),
					  LV_PART_INDICATOR);
		lv_obj_set_style_bg_opa(bars[row], LV_OPA_COVER, LV_PART_INDICATOR);
	}

	button = lv_button_create(screen);
	lv_obj_set_pos(button, (DOODLE_SCREEN_SIDE - BUTTON_WIDTH) / 2, BUTTON_TOP);
	lv_obj_set_size(button, BUTTON_WIDTH, BUTTON_HEIGHT);
	lv_obj_set_style_radius(button, LV_RADIUS_CIRCLE, 0);
	lv_obj_set_style_bg_color(button, tone(TRACK), 0);
	lv_obj_set_style_bg_opa(button, LV_OPA_COVER, 0);
	lv_obj_set_style_bg_color(button, tone(QUIET), LV_STATE_PRESSED);
	/* The glass is narrow at its lower end, so the button takes touches around it too. */
	lv_obj_set_ext_click_area(button, 20);
	lv_obj_add_event_cb(button, on_button, LV_EVENT_PRESSED, NULL);
	lv_obj_add_event_cb(button, on_hold, LV_EVENT_LONG_PRESSED, NULL);
	lv_indev_set_long_press_time(lv_indev_get_next(NULL), HOLD_MS);
	text = lv_label_create(button);
	lv_obj_set_style_text_font(text, &lv_font_montserrat_32, 0);
	lv_obj_set_style_text_color(text, tone(BRIGHT), 0);
	lv_label_set_text(text, "clear");
	lv_obj_center(text);

	ui_clear();
}

static struct doodle_frame frame_of(const lv_draw_buf_t *pixels)
{
	return (struct doodle_frame){pixels->data, (uint16_t)pixels->header.w,
				     (uint16_t)pixels->header.h};
}

struct doodle_frame ui_whole_frame(void)
{
	return frame_of(&over);
}

struct doodle_frame ui_small_frame(void)
{
	return frame_of(&corner);
}

void ui_ink(struct doodle_point from, struct doodle_point to)
{
	const int32_t reach = DOODLE_BRUSH + 1;
	const lv_area_t changed = {
		.x1 = DOODLE_CANVAS_X + LV_MIN(from.x, to.x) - reach,
		.y1 = DOODLE_CANVAS_Y + LV_MIN(from.y, to.y) - reach,
		.x2 = DOODLE_CANVAS_X + LV_MAX(from.x, to.x) + reach,
		.y2 = DOODLE_CANVAS_Y + LV_MAX(from.y, to.y) + reach,
	};
	lv_layer_t layer;

	lv_canvas_init_layer(canvas, &layer);
	if (from.x == to.x && from.y == to.y) {
		/* LVGL draws nothing for a line without length, and a tap must leave a dot. */
		lv_draw_rect_dsc_t dot;
		const lv_area_t around = {to.x - DOODLE_BRUSH, to.y - DOODLE_BRUSH,
					  to.x + DOODLE_BRUSH, to.y + DOODLE_BRUSH};

		lv_draw_rect_dsc_init(&dot);
		dot.bg_color = tone(BRIGHT);
		dot.radius = LV_RADIUS_CIRCLE;
		lv_draw_rect(&layer, &dot, &around);
	} else {
		lv_draw_line_dsc_t line;

		lv_draw_line_dsc_init(&line);
		line.color = tone(BRIGHT);
		line.width = 2 * DOODLE_BRUSH + 1;
		line.round_start = 1;
		line.round_end = 1;
		line.p1.x = from.x;
		line.p1.y = from.y;
		line.p2.x = to.x;
		line.p2.y = to.y;
		lv_draw_line(&layer, &line);
	}
	/* The canvas asks for its whole area again after each drawing, and only the new line
	 * changed. */
	lv_display_enable_invalidation(NULL, false);
	lv_canvas_finish_layer(canvas, &layer);
	lv_display_enable_invalidation(NULL, true);
	lv_obj_invalidate_area(canvas, &changed);

	hide_picture();
	if (!inked && !guessed) {
		set_title("...", QUIET);
	}
	inked = true;
}

void ui_clear(void)
{
	lv_canvas_fill_bg(canvas, tone(PAPER), LV_OPA_COVER);
	hide_picture();
	hide_guess();
	set_hidden(numbers, true);
	set_hidden(meanings, true);
	inked = false;
	set_title("draw something", QUIET);
}

void ui_facts(const struct ui_facts *facts)
{
	const uint32_t network = (facts->network_bytes + 5000) / 10000;
	const uint32_t painter = (facts->painter_bytes + 5000) / 10000;
	char text[80];

	ui_clear();
	set_title("neural network", BRIGHT);
	snprintf(text, sizeof(text), "%u\n%u\n%u.%02u MB\n%u.%02u MB\n%u ms",
		 (unsigned int)facts->names, (unsigned int)facts->pictures,
		 (unsigned int)(network / 100), (unsigned int)(network % 100),
		 (unsigned int)(painter / 100), (unsigned int)(painter % 100),
		 (unsigned int)facts->guess_ms);
	lv_label_set_text(numbers, text);
	lv_label_set_text(meanings, "objects recognized\npictures drawn\nto recognize\nto draw\n"
				    "average guess");
	set_hidden(numbers, false);
	set_hidden(meanings, false);
}

void ui_guess(const struct doodle_guess guesses[3], uint32_t milliseconds)
{
	char text[24];

	/* The note is as narrow as the top of the round glass, so a long time counts in seconds. */
	if (milliseconds < 10000) {
		snprintf(text, sizeof(text), "took %u ms", (unsigned int)milliseconds);
	} else {
		snprintf(text, sizeof(text), "took %u s",
			 (unsigned int)LV_MIN(milliseconds / 1000, 99999));
	}
	lv_label_set_text(note, text);
	set_hidden(note, false);
	if (doodle_scores_sure(guesses)) {
		set_title(doodle_model_names[guesses[0].class], BRIGHT);
	} else {
		set_title("not sure", QUIET);
	}
	for (size_t row = 0; row < 3; row++) {
		lv_label_set_text(names[row], doodle_model_names[guesses[row].class]);
		/* A share of nothing still shows the round end of its bar. */
		lv_bar_set_value(bars[row],
				 LV_MAX(BAR_HEIGHT, guesses[row].per_mille * BAR_WIDTH / 1000),
				 LV_ANIM_OFF);
		set_hidden(names[row], false);
		set_hidden(bars[row], false);
	}
	guessed = true;
}

void ui_picture_begin(enum doodle_show show, size_t at)
{
	hide_picture();
	picture = show;
	if (show == DOODLE_SHOW_WHOLE) {
		memcpy(over.data, sheet.data, (size_t)sheet.header.stride * sheet.header.h);
	} else if (show == DOODLE_SHOW_SMALL) {
		place = corners[at];
		for (size_t row = 0; row < DOODLE_SMALL_SIDE; row++) {
			memcpy(corner.data + row * corner.header.stride,
			       sheet.data + ((size_t)place.y + row) * sheet.header.stride +
				       (size_t)place.x * 2,
			       DOODLE_SMALL_SIDE * 2);
		}
		lv_obj_set_pos(small, DOODLE_CANVAS_X + place.x, DOODLE_CANVAS_Y + place.y);
		/* LVGL moves a widget at its next refresh, and the first rows may come before it.
		 */
		lv_obj_update_layout(small);
	}
}

void ui_picture_rows(struct doodle_rows rows)
{
	lv_obj_t *shown = picture == DOODLE_SHOW_WHOLE ? whole : small;
	lv_area_t changed;

	if (picture == DOODLE_SHOW_NONE) {
		return;
	}
	set_hidden(shown, false);
	lv_obj_get_coords(shown, &changed);
	changed.y1 += (int32_t)rows.first;
	changed.y2 = changed.y1 + (int32_t)rows.count - 1;
	lv_obj_invalidate_area(shown, &changed);
}
