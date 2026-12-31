#ifndef DOODLE_SKETCH_H
#define DOODLE_SKETCH_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "picture.h"

/* The strokes of the current drawing, in the pixels of the drawing area. The owner gives the
 * memory. */
struct doodle_sketch {
	struct doodle_point *points;
	uint16_t *ends;
	uint16_t point_limit;
	uint16_t stroke_limit;
	uint16_t count;
	uint16_t strokes;
	bool open;
};

void doodle_sketch_init(struct doodle_sketch *sketch, struct doodle_point *points,
			uint16_t point_limit, uint16_t *ends, uint16_t stroke_limit);

/* Starts a stroke, or continues the open one. False means that the drawing did not change. */
bool doodle_sketch_add(struct doodle_sketch *sketch, struct doodle_point point);
void doodle_sketch_lift(struct doodle_sketch *sketch);
/* True when the drawing takes no stroke more. */
bool doodle_sketch_full(const struct doodle_sketch *sketch);
void doodle_sketch_clear(struct doodle_sketch *sketch);
struct doodle_drawing doodle_sketch_drawing(const struct doodle_sketch *sketch);

#define DOODLE_SKETCH_LINE_POINTS 12
#define DOODLE_SKETCH_LINE_BYTES  (8 + DOODLE_SKETCH_LINE_POINTS * 14)

/*
 * One line of the drawing for the console: the number of a stroke, a colon and up to twelve of its
 * points as " x,y". `told` counts the points that the lines before this one gave. Returns the
 * length of the text in `buffer`, which ends with a zero byte, or 0 when all points are told.
 */
size_t doodle_sketch_line(const struct doodle_sketch *sketch, uint16_t *told,
			  char buffer[DOODLE_SKETCH_LINE_BYTES]);

#endif
