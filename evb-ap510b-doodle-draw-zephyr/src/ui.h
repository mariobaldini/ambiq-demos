#ifndef DOODLE_UI_H
#define DOODLE_UI_H

#include <stddef.h>
#include <stdint.h>

#include "gallery.h"
#include "picture.h"
#include "scores.h"

/* The screen of the game, made of LVGL widgets. */

struct ui_events {
	/* The place of the finger in pixels of the canvas, or NULL once it is lifted. */
	void (*finger)(const struct doodle_point *at);
	/* A press of the button that clears the drawing. */
	void (*clear)(void);
	/* The button is down for three seconds. Its press came first. */
	void (*hold)(void);
};

/* Builds the screen: an empty canvas under "draw something". */
void ui_start(const struct ui_events *events);

/* The memory of the picture over the canvas and of the small picture, for the painter. */
struct doodle_frame ui_whole_frame(void);
struct doodle_frame ui_small_frame(void);

/* Draws a line of ink in pixels of the canvas and takes a picture of an older guess away. */
void ui_ink(struct doodle_point from, struct doodle_point to);

/* Empties the canvas and takes the guess away. */
void ui_clear(void);

/* What the screen says about the networks before the demo. */
struct ui_facts {
	uint32_t names;
	uint32_t pictures;
	uint32_t network_bytes;
	uint32_t painter_bytes;
	uint32_t guess_ms;
};

/* Shows the facts in place of a drawing, until ui_clear(). */
void ui_facts(const struct ui_facts *facts);

/* Shows the three names with their shares and the time that the guess took. */
void ui_guess(const struct doodle_guess guesses[3], uint32_t milliseconds);

/*
 * Prepares the place of a picture that will grow: over the canvas, or small in one of the four
 * corners. Rows that are not painted yet show the drawing.
 */
void ui_picture_begin(enum doodle_show show, size_t corner);

/* Shows rows of the picture that the painter completed. */
void ui_picture_rows(struct doodle_rows rows);

#endif
