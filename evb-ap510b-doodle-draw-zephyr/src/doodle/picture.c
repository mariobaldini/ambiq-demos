#include "picture.h"

#include <string.h>

#define FINE        4
#define GRID        (DOODLE_PICTURE_SIDE * FINE)
#define BOX         240
#define MARGIN      ((GRID - BOX) / 2)
#define REACH       3
#define BRUSH_LIMIT 10

_Static_assert(DOODLE_SCRATCH_BYTES == GRID * GRID / 8,
	       "picture.h: DOODLE_SCRATCH_BYTES must give one bit to each cell of the fine grid");
/* The cells of one pixel in a row then lie in one byte. */
_Static_assert(8 % FINE == 0, "picture.c: FINE must divide 8");

struct axis {
	int32_t low;
	int32_t start;
};

static int32_t smaller(int32_t a, int32_t b)
{
	return a < b ? a : b;
}

static int32_t larger(int32_t a, int32_t b)
{
	return a > b ? a : b;
}

static uint32_t bit_count(uint32_t bits)
{
	uint32_t count = 0;

	for (; bits != 0; bits &= bits - 1) {
		count += 1;
	}
	return count;
}

static void shrink(const uint8_t *scratch, uint8_t *out)
{
	for (size_t pixel = 0; pixel < DOODLE_PICTURE_BYTES; pixel++) {
		const size_t top = pixel / DOODLE_PICTURE_SIDE * FINE;
		const size_t left = pixel % DOODLE_PICTURE_SIDE * FINE;
		uint32_t covered = 0;

		for (size_t row = 0; row < FINE; row++) {
			const size_t cell = (top + row) * GRID + left;

			covered += bit_count((uint32_t)(scratch[cell / 8] >> (cell % 8)) &
					     ((1u << FINE) - 1));
		}
		out[pixel] = (uint8_t)((covered * 255 + FINE * FINE / 2) / (FINE * FINE));
	}
}

/*
 * The pictures of the training round the divisions of an axis down. C rounds toward zero, which is
 * the same here: a length is from 0 to the extent, so no numerator is negative and a scale is from
 * 0 to BOX.
 */
static int32_t scale(int32_t length, int32_t extent)
{
	return (length * 2 * BOX + extent) / (2 * extent);
}

static struct axis axis_init(int32_t low, int32_t high, int32_t extent)
{
	return (struct axis){
		.low = low,
		.start = MARGIN + (BOX - scale(high - low, extent)) / 2,
	};
}

static int32_t place(struct axis axis, int32_t value, int32_t extent)
{
	return axis.start + scale(value - axis.low, extent);
}

static void stamp(uint8_t *scratch, int32_t x, int32_t y)
{
	for (int32_t dy = -REACH; dy <= REACH; dy++) {
		for (int32_t dx = -REACH; dx <= REACH; dx++) {
			if (dx * dx + dy * dy <= BRUSH_LIMIT) {
				const size_t cell = (size_t)((y + dy) * GRID + x + dx);

				scratch[cell / 8] |= (uint8_t)(1u << (cell % 8));
			}
		}
	}
}

static void line(uint8_t *scratch, int32_t from_x, int32_t from_y, int32_t to_x, int32_t to_y)
{
	const int32_t run = to_x > from_x ? to_x - from_x : from_x - to_x;
	const int32_t fall = to_y > from_y ? from_y - to_y : to_y - from_y;
	const int32_t step_x = from_x < to_x ? 1 : -1;
	const int32_t step_y = from_y < to_y ? 1 : -1;
	int32_t x = from_x;
	int32_t y = from_y;
	int32_t drift = run + fall;

	while (x != to_x || y != to_y) {
		const int32_t twice = 2 * drift;

		if (twice >= fall) {
			drift += fall;
			x += step_x;
		}
		if (twice <= run) {
			drift += run;
			y += step_y;
		}
		stamp(scratch, x, y);
	}
}

static void trace(const struct doodle_drawing *drawing, uint8_t *scratch)
{
	const struct doodle_point *points = drawing->points;
	int32_t left = points[0].x;
	int32_t right = left;
	int32_t top = points[0].y;
	int32_t bottom = top;
	size_t first = 0;

	for (size_t point = 0; point < drawing->point_count; point++) {
		left = smaller(left, points[point].x);
		right = larger(right, points[point].x);
		top = smaller(top, points[point].y);
		bottom = larger(bottom, points[point].y);
	}

	const int32_t extent = larger(larger(right - left, bottom - top), 1);
	const struct axis across = axis_init(left, right, extent);
	const struct axis down = axis_init(top, bottom, extent);

	for (size_t stroke = 0; stroke < drawing->stroke_count; stroke++) {
		const size_t end = drawing->ends[stroke];

		if (first == end) {
			continue;
		}

		int32_t x = place(across, points[first].x, extent);
		int32_t y = place(down, points[first].y, extent);

		stamp(scratch, x, y);
		for (size_t point = first + 1; point < end; point++) {
			const int32_t next_x = place(across, points[point].x, extent);
			const int32_t next_y = place(down, points[point].y, extent);

			line(scratch, x, y, next_x, next_y);
			x = next_x;
			y = next_y;
		}
		first = end;
	}
}

void doodle_picture_render(const struct doodle_drawing *drawing,
			   uint8_t scratch[DOODLE_SCRATCH_BYTES], uint8_t out[DOODLE_PICTURE_BYTES])
{
	memset(scratch, 0, DOODLE_SCRATCH_BYTES);
	if (drawing->point_count != 0) {
		trace(drawing, scratch);
	}
	shrink(scratch, out);
}
