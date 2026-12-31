#include "lines.h"
#include "test.h"

#define RING                                                                                       \
	{100, 20}, {150, 50}, {170, 110}, {150, 170}, {100, 200}, {50, 170}, {30, 110}, {50, 50},  \
		{98, 22}
#define RING_POINTS 9

static size_t lines(const struct doodle_point *points, size_t count, const uint16_t *ends,
		    size_t strokes)
{
	const struct doodle_drawing drawing = {
		.points = points, .point_count = count, .ends = ends, .stroke_count = strokes};

	return doodle_lines_count(&drawing);
}

static void counts_each_line(void)
{
	static const struct doodle_point points[] = {RING,       {150, 40}, {104, 112},
						     {50, 180},  {52, 44},  {98, 108},
						     {148, 176}, {30, 110}, {172, 112}};
	static const uint16_t ends[] = {RING_POINTS, RING_POINTS + 3, RING_POINTS + 6,
					RING_POINTS + 8};

	CHECK_EQUAL(0, lines(points, RING_POINTS, ends, 1));
	CHECK_EQUAL(1, lines(points, RING_POINTS + 3, ends, 2));
	CHECK_EQUAL(2, lines(points, RING_POINTS + 6, ends, 3));
	CHECK_EQUAL(3, lines(points, RING_POINTS + 8, ends, 4));
}

static void leaves_out_the_rest(void)
{
	/* The ring in two halves, a short dash and a dot. */
	static const struct doodle_point points[] = {
		{100, 20}, {150, 50}, {170, 110}, {150, 170}, {100, 200}, {100, 200}, {50, 170},
		{30, 110}, {50, 50},  {100, 20},  {90, 100},  {110, 120}, {60, 60}};
	static const uint16_t ends[] = {5, 10, 12, 13};

	CHECK_EQUAL(0, lines(points, 13, ends, 4));
}

static void one_stroke_is_no_line(void)
{
	static const struct doodle_point points[] = {{10, 10}, {200, 200}};
	static const uint16_t ends[] = {2};

	CHECK_EQUAL(0, lines(points, 2, ends, 1));
	CHECK_EQUAL(0, lines(points, 0, ends, 0));
}

int main(void)
{
	RUN(counts_each_line, "each long straight stroke through a ring counts");
	RUN(leaves_out_the_rest, "bent, short and lone strokes do not count");
	RUN(one_stroke_is_no_line, "a drawing of one stroke has no line beside it");
	return test_result("lines");
}
