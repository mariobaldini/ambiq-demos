#include "lines.h"

#include <stdbool.h>
#include <stdint.h>

/* Shares of a length in percent: the shortest line of a drawing, and how far a line may bend. */
#define LEAST 35
#define BEND  12

static int64_t square(int64_t value)
{
	return value * value;
}

static int64_t apart(struct doodle_point from, struct doodle_point to)
{
	return square((int64_t)to.x - from.x) + square((int64_t)to.y - from.y);
}

/* The square of the diagonal of the drawing. */
static int64_t size(const struct doodle_drawing *drawing)
{
	struct doodle_point low = drawing->points[0];
	struct doodle_point high = drawing->points[0];

	for (size_t at = 1; at < drawing->point_count; at++) {
		const struct doodle_point point = drawing->points[at];

		low.x = point.x < low.x ? point.x : low.x;
		low.y = point.y < low.y ? point.y : low.y;
		high.x = point.x > high.x ? point.x : high.x;
		high.y = point.y > high.y ? point.y : high.y;
	}
	return apart(low, high);
}

static bool straight(const struct doodle_point *points, size_t count, int64_t least)
{
	const struct doodle_point first = points[0];
	const int64_t across = (int64_t)points[count - 1].x - first.x;
	const int64_t down = (int64_t)points[count - 1].y - first.y;
	const int64_t chord = square(across) + square(down);

	if (chord * square(100) < least * square(LEAST) || chord == 0) {
		return false;
	}
	for (size_t at = 1; at < count; at++) {
		const int64_t aside = across * ((int64_t)points[at].y - first.y) -
				      down * ((int64_t)points[at].x - first.x);

		if ((aside < 0 ? -aside : aside) * 100 > chord * BEND) {
			return false;
		}
	}
	return true;
}

size_t doodle_lines_count(const struct doodle_drawing *drawing)
{
	size_t count = 0;
	size_t first = 0;
	int64_t least;

	if (drawing->stroke_count < 2 || drawing->point_count == 0) {
		return 0;
	}
	least = size(drawing);
	for (size_t stroke = 0; stroke < drawing->stroke_count; stroke++) {
		const size_t end = drawing->ends[stroke];

		if (end > first && straight(&drawing->points[first], end - first, least)) {
			count += 1;
		}
		first = end;
	}
	return count;
}
