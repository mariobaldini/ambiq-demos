#include "sketch.h"

/*
 * The longest line: a stroke number of five digits and a colon, then a space, a comma and two
 * numbers of six characters for each point, then the zero byte.
 */
_Static_assert(5 + 1 + DOODLE_SKETCH_LINE_POINTS * (1 + 6 + 1 + 6) + 1 <= DOODLE_SKETCH_LINE_BYTES,
	       "sketch.h: DOODLE_SKETCH_LINE_BYTES must hold the longest line");

void doodle_sketch_init(struct doodle_sketch *sketch, struct doodle_point *points,
			uint16_t point_limit, uint16_t *ends, uint16_t stroke_limit)
{
	*sketch = (struct doodle_sketch){
		.points = points,
		.ends = ends,
		.point_limit = point_limit,
		.stroke_limit = stroke_limit,
	};
}

bool doodle_sketch_add(struct doodle_sketch *sketch, struct doodle_point point)
{
	if (sketch->count == sketch->point_limit) {
		return false;
	}
	if (sketch->open) {
		const struct doodle_point last = sketch->points[sketch->count - 1];
		const int32_t across = (int32_t)point.x - last.x;
		const int32_t down = (int32_t)point.y - last.y;

		if (across > -2 && across < 2 && down > -2 && down < 2) {
			return false;
		}
	} else {
		if (sketch->strokes == sketch->stroke_limit) {
			return false;
		}
		sketch->strokes++;
		sketch->open = true;
	}
	sketch->points[sketch->count] = point;
	sketch->count++;
	sketch->ends[sketch->strokes - 1] = sketch->count;
	return true;
}

void doodle_sketch_lift(struct doodle_sketch *sketch)
{
	sketch->open = false;
}

bool doodle_sketch_full(const struct doodle_sketch *sketch)
{
	return sketch->count == sketch->point_limit || sketch->strokes == sketch->stroke_limit;
}

void doodle_sketch_clear(struct doodle_sketch *sketch)
{
	sketch->count = 0;
	sketch->strokes = 0;
	sketch->open = false;
}

struct doodle_drawing doodle_sketch_drawing(const struct doodle_sketch *sketch)
{
	return (struct doodle_drawing){
		.points = sketch->points,
		.point_count = sketch->count,
		.ends = sketch->ends,
		.stroke_count = sketch->strokes,
	};
}

static size_t put_number(char *text, int32_t number)
{
	char digits[5];
	size_t count = 0;
	size_t used = 0;
	uint32_t rest = number < 0 ? (uint32_t)-number : (uint32_t)number;

	if (number < 0) {
		text[used++] = '-';
	}
	do {
		digits[count++] = (char)('0' + rest % 10);
		rest /= 10;
	} while (rest != 0);
	while (count != 0) {
		text[used++] = digits[--count];
	}
	return used;
}

size_t doodle_sketch_line(const struct doodle_sketch *sketch, uint16_t *told,
			  char buffer[DOODLE_SKETCH_LINE_BYTES])
{
	size_t stroke = 0;
	size_t used;
	size_t last;

	if (*told >= sketch->count) {
		buffer[0] = '\0';
		return 0;
	}
	while (sketch->ends[stroke] <= *told) {
		stroke++;
	}
	last = (size_t)*told + DOODLE_SKETCH_LINE_POINTS;
	if (last > sketch->ends[stroke]) {
		last = sketch->ends[stroke];
	}
	used = put_number(buffer, (int32_t)stroke);
	buffer[used++] = ':';
	for (size_t point = *told; point < last; point++) {
		buffer[used++] = ' ';
		used += put_number(buffer + used, sketch->points[point].x);
		buffer[used++] = ',';
		used += put_number(buffer + used, sketch->points[point].y);
	}
	buffer[used] = '\0';
	*told = (uint16_t)last;
	return used;
}
