#include "tour.h"

#include <math.h>

void doodle_tour_begin(struct doodle_tour *tour, const uint8_t *samples, size_t size,
		       uint16_t width, uint16_t height)
{
	*tour = (struct doodle_tour){
		.samples = samples, .size = size, .width = width, .height = height};
}

static void fit(struct doodle_tour *tour)
{
	struct doodle_point *points = tour->points;
	const size_t count = tour->sample.drawing.point_count;
	const int32_t room_x = tour->width - 2 * DOODLE_TOUR_BORDER;
	const int32_t room_y = tour->height - 2 * DOODLE_TOUR_BORDER;
	int32_t low_x = INT16_MAX;
	int32_t low_y = INT16_MAX;
	int32_t wide = 0;
	int32_t high = 0;
	int32_t part = 0;
	int32_t whole = 1;

	for (size_t at = 0; at < count; at++) {
		low_x = points[at].x < low_x ? points[at].x : low_x;
		low_y = points[at].y < low_y ? points[at].y : low_y;
	}
	for (size_t at = 0; at < count; at++) {
		wide = points[at].x - low_x > wide ? points[at].x - low_x : wide;
		high = points[at].y - low_y > high ? points[at].y - low_y : high;
	}
	if (wide * room_y > high * room_x) {
		part = room_x;
		whole = wide;
	} else if (high > 0) {
		part = room_y;
		whole = high;
	}
	for (size_t at = 0; at < count; at++) {
		points[at].x = (int16_t)((tour->width - wide * part / whole) / 2 +
					 (points[at].x - low_x) * part / whole);
		points[at].y = (int16_t)((tour->height - high * part / whole) / 2 +
					 (points[at].y - low_y) * part / whole);
	}
}

bool doodle_tour_load(struct doodle_tour *tour)
{
	if (tour->next == tour->size) {
		tour->next = 0;
	}
	if (!doodle_check_load(tour->samples + tour->next, tour->size - tour->next, tour->points,
			       tour->ends, &tour->sample)) {
		return false;
	}
	tour->next += tour->sample.size;
	tour->stroke = 0;
	tour->target = 0;
	tour->down = false;
	fit(tour);
	return true;
}

enum doodle_tour_move doodle_tour_move(struct doodle_tour *tour, struct doodle_point *at)
{
	struct doodle_point target;
	int32_t across;
	int32_t along;
	int32_t square;

	if (tour->stroke == tour->sample.drawing.stroke_count) {
		return DOODLE_TOUR_DONE;
	}
	if (tour->target == tour->ends[tour->stroke]) {
		tour->stroke += 1;
		tour->down = false;
		return DOODLE_TOUR_LIFT;
	}
	target = tour->points[tour->target];
	across = target.x - tour->finger.x;
	along = target.y - tour->finger.y;
	square = across * across + along * along;
	if (tour->down && square > DOODLE_TOUR_STEP * DOODLE_TOUR_STEP) {
		const float share = DOODLE_TOUR_STEP / sqrtf((float)square);

		tour->finger.x = (int16_t)(tour->finger.x + lroundf((float)across * share));
		tour->finger.y = (int16_t)(tour->finger.y + lroundf((float)along * share));
	} else {
		tour->finger = target;
		tour->down = true;
		tour->target += 1;
	}
	*at = tour->finger;
	return DOODLE_TOUR_INK;
}
