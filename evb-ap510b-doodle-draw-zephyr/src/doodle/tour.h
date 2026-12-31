#ifndef DOODLE_TOUR_H
#define DOODLE_TOUR_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "check.h"
#include "picture.h"

/* Stored drawings that a finger seems to draw, one after the other and round again. */

/* The free border of the canvas around each drawing, and the way of the finger in one step. */
#define DOODLE_TOUR_BORDER 24
#define DOODLE_TOUR_STEP   10

enum doodle_tour_move {
	DOODLE_TOUR_INK,
	DOODLE_TOUR_LIFT,
	DOODLE_TOUR_DONE,
};

struct doodle_tour {
	const uint8_t *samples;
	size_t size;
	size_t next;
	uint16_t width;
	uint16_t height;
	struct doodle_sample sample;
	struct doodle_point points[DOODLE_CHECK_POINTS];
	uint16_t ends[DOODLE_CHECK_STROKES];
	struct doodle_point finger;
	size_t stroke;
	size_t target;
	bool down;
};

/* The samples have the form of data/samples.bin, and the canvas has `width` and `height` pixels. */
void doodle_tour_begin(struct doodle_tour *tour, const uint8_t *samples, size_t size,
		       uint16_t width, uint16_t height);

/*
 * Takes the next drawing and gives it the middle of the canvas, as large as the border allows. The
 * first follows the last. Returns false when the samples are cut.
 */
bool doodle_tour_load(struct doodle_tour *tour);

/* Moves the finger by one step. `at` is its place after DOODLE_TOUR_INK. */
enum doodle_tour_move doodle_tour_move(struct doodle_tour *tour, struct doodle_point *at);

#endif
