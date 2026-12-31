#ifndef DOODLE_PICTURE_H
#define DOODLE_PICTURE_H

#include <stddef.h>
#include <stdint.h>

#define DOODLE_PICTURE_SIDE  64
#define DOODLE_PICTURE_BYTES (DOODLE_PICTURE_SIDE * DOODLE_PICTURE_SIDE)
/* One bit for each cell of a grid that is four times as fine as the picture. */
#define DOODLE_SCRATCH_BYTES (DOODLE_PICTURE_SIDE * 4 * DOODLE_PICTURE_SIDE * 4 / 8)

struct doodle_point {
	int16_t x;
	int16_t y;
};

/* `ends[i]` is the index one past the last point of stroke `i`. */
struct doodle_drawing {
	const struct doodle_point *points;
	size_t point_count;
	const uint16_t *ends;
	size_t stroke_count;
};

/* The picture that the network sees: the drawing in the middle, as large as the picture allows. */
void doodle_picture_render(const struct doodle_drawing *drawing,
			   uint8_t scratch[DOODLE_SCRATCH_BYTES],
			   uint8_t out[DOODLE_PICTURE_BYTES]);

#endif
