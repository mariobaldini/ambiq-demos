#include "test.h"

#include "tour.h"

#define WIDTH  392
#define HEIGHT 242

static struct doodle_tour tour;
static uint8_t bytes[4096];
static size_t size;

static void store(uint16_t class, const struct doodle_point *points, size_t count,
		  const uint16_t *ends, size_t strokes)
{
	const struct doodle_drawing drawing = {points, count, ends, strokes};
	const size_t stored =
		doodle_check_store(bytes + size, sizeof(bytes) - size, class, &drawing);

	if (stored == 0) {
		printf("%s:%d: the drawing of the test does not fit\n", __FILE__, __LINE__);
		exit(1);
	}
	size += stored;
}

static void begin(void)
{
	doodle_tour_begin(&tour, bytes, size, WIDTH, HEIGHT);
}

static void drawing_fills_the_middle(void)
{
	/* 100 wide and 50 high: 344 pixels of width set the scale, and 172 rows are left. */
	const struct doodle_point points[] = {{100, 60}, {200, 60}, {200, 110}, {100, 110}};
	const uint16_t ends[] = {4};
	struct doodle_point at = {0, 0};
	struct doodle_point low = {INT16_MAX, INT16_MAX};
	struct doodle_point high = {INT16_MIN, INT16_MIN};

	size = 0;
	store(7, points, 4, ends, 1);
	begin();
	CHECK(doodle_tour_load(&tour));
	CHECK_EQUAL(7, tour.sample.class);
	while (doodle_tour_move(&tour, &at) == DOODLE_TOUR_INK) {
		low.x = at.x < low.x ? at.x : low.x;
		low.y = at.y < low.y ? at.y : low.y;
		high.x = at.x > high.x ? at.x : high.x;
		high.y = at.y > high.y ? at.y : high.y;
	}
	CHECK_EQUAL(24, low.x);
	CHECK_EQUAL(368, high.x);
	CHECK_EQUAL(35, low.y);
	CHECK_EQUAL(207, high.y);
}

static void high_drawing_keeps_its_shape(void)
{
	/* 10 wide and 100 high: 194 rows set the scale, and 19 pixels of width are left. */
	const struct doodle_point points[] = {{0, 0}, {10, 100}};
	const uint16_t ends[] = {2};
	struct doodle_point first;
	struct doodle_point last;

	size = 0;
	store(0, points, 2, ends, 1);
	begin();
	CHECK(doodle_tour_load(&tour));
	CHECK_EQUAL(DOODLE_TOUR_INK, doodle_tour_move(&tour, &first));
	last = first;
	while (doodle_tour_move(&tour, &last) == DOODLE_TOUR_INK) {
	}
	CHECK_EQUAL(186, first.x);
	CHECK_EQUAL(24, first.y);
	CHECK_EQUAL(205, last.x);
	CHECK_EQUAL(218, last.y);
}

static void dot_is_in_the_middle(void)
{
	const struct doodle_point points[] = {{3, 250}};
	const uint16_t ends[] = {1};
	struct doodle_point at;

	size = 0;
	store(0, points, 1, ends, 1);
	begin();
	CHECK(doodle_tour_load(&tour));
	CHECK_EQUAL(DOODLE_TOUR_INK, doodle_tour_move(&tour, &at));
	CHECK_EQUAL(WIDTH / 2, at.x);
	CHECK_EQUAL(HEIGHT / 2, at.y);
	CHECK_EQUAL(DOODLE_TOUR_LIFT, doodle_tour_move(&tour, &at));
	CHECK_EQUAL(DOODLE_TOUR_DONE, doodle_tour_move(&tour, &at));
}

static void finger_goes_in_small_steps_through_every_point(void)
{
	const struct doodle_point points[] = {{0, 0}, {255, 0}, {13, 140}, {90, 20}, {91, 21}};
	const uint16_t ends[] = {3, 5};
	size_t reached = 0;
	size_t lifts = 0;
	bool down = false;
	struct doodle_point last = {0, 0};
	enum doodle_tour_move move;

	size = 0;
	store(0, points, 5, ends, 2);
	begin();
	CHECK(doodle_tour_load(&tour));
	for (;;) {
		struct doodle_point at = {-1, -1};

		move = doodle_tour_move(&tour, &at);
		if (move == DOODLE_TOUR_DONE) {
			break;
		}
		if (move == DOODLE_TOUR_LIFT) {
			CHECK_EQUAL(ends[lifts], reached);
			lifts += 1;
			down = false;
			continue;
		}
		if (down) {
			const int across = at.x - last.x;
			const int along = at.y - last.y;

			/* A place is a whole pixel, so a step may be one pixel longer. */
			CHECK(across * across + along * along <=
			      (DOODLE_TOUR_STEP + 1) * (DOODLE_TOUR_STEP + 1));
			CHECK(across != 0 || along != 0);
		}
		if (reached < 5 && at.x == tour.points[reached].x &&
		    at.y == tour.points[reached].y) {
			reached += 1;
		}
		last = at;
		down = true;
	}
	CHECK_EQUAL(2, lifts);
	CHECK_EQUAL(5, reached);
	CHECK_EQUAL(DOODLE_TOUR_DONE, doodle_tour_move(&tour, &last));
}

static void first_drawing_follows_the_last(void)
{
	const struct doodle_point points[] = {{0, 0}, {9, 9}};
	const uint16_t ends[] = {2};

	size = 0;
	store(5, points, 2, ends, 1);
	store(6, points, 2, ends, 1);
	begin();
	for (size_t round = 0; round < 3; round++) {
		CHECK(doodle_tour_load(&tour));
		CHECK_EQUAL(5, tour.sample.class);
		CHECK(doodle_tour_load(&tour));
		CHECK_EQUAL(6, tour.sample.class);
	}
}

static void new_drawing_starts_from_its_first_point(void)
{
	const struct doodle_point points[] = {{0, 0}, {100, 100}};
	const uint16_t ends[] = {2};
	struct doodle_point first;
	struct doodle_point again;

	size = 0;
	store(5, points, 2, ends, 1);
	begin();
	CHECK(doodle_tour_load(&tour));
	CHECK_EQUAL(DOODLE_TOUR_INK, doodle_tour_move(&tour, &first));
	CHECK_EQUAL(DOODLE_TOUR_INK, doodle_tour_move(&tour, &again));
	CHECK(doodle_tour_load(&tour));
	CHECK_EQUAL(DOODLE_TOUR_INK, doodle_tour_move(&tour, &again));
	CHECK_EQUAL(first.x, again.x);
	CHECK_EQUAL(first.y, again.y);
}

static void cut_samples_are_refused(void)
{
	const struct doodle_point points[] = {{0, 0}, {9, 9}};
	const uint16_t ends[] = {2};

	size = 0;
	begin();
	CHECK(!doodle_tour_load(&tour));
	store(5, points, 2, ends, 1);
	size -= 1;
	begin();
	CHECK(!doodle_tour_load(&tour));
}

int main(void)
{
	RUN(drawing_fills_the_middle, "a wide drawing gets the middle of the canvas and its width");
	RUN(high_drawing_keeps_its_shape, "a high drawing gets the height and keeps its shape");
	RUN(dot_is_in_the_middle, "a drawing of one point is a dot in the middle");
	RUN(finger_goes_in_small_steps_through_every_point,
	    "the finger goes in small steps through every point and lifts after each stroke");
	RUN(first_drawing_follows_the_last, "the first drawing follows the last");
	RUN(new_drawing_starts_from_its_first_point,
	    "a new drawing starts from its first point, also when the one before was not finished");
	RUN(cut_samples_are_refused, "samples that are empty or cut are refused");
	return test_result("tour");
}
