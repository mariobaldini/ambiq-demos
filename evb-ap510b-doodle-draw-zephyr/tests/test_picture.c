#include "picture.h"
#include "test.h"

#include <stdbool.h>

#define COUNT(array) (sizeof(array) / sizeof((array)[0]))

#define RENDER(points, ends, out) render(points, COUNT(points), ends, COUNT(ends), out)

static uint8_t scratch[DOODLE_SCRATCH_BYTES];

static void render(const struct doodle_point *points, size_t point_count, const uint16_t *ends,
		   size_t stroke_count, uint8_t *out)
{
	const struct doodle_drawing drawing = {
		.points = points,
		.point_count = point_count,
		.ends = ends,
		.stroke_count = stroke_count,
	};

	/* A picture must not show the ink of the drawing before it, nor its pixels. */
	memset(scratch, 0xff, sizeof(scratch));
	memset(out, 77, DOODLE_PICTURE_BYTES);
	doodle_picture_render(&drawing, scratch, out);
}

static size_t at(size_t row, size_t column)
{
	return row * DOODLE_PICTURE_SIDE + column;
}

static uint32_t checksum(uint32_t sum, const uint8_t *bytes, size_t count)
{
	for (size_t byte = 0; byte < count; byte++) {
		sum = (sum ^ bytes[byte]) * 16777619u;
	}
	return sum;
}

#define CHECKSUM_START 2166136261u

static void empty_drawing_is_black(void)
{
	uint8_t expected[DOODLE_PICTURE_BYTES] = {0};
	uint8_t actual[DOODLE_PICTURE_BYTES];

	render(NULL, 0, NULL, 0, actual);
	CHECK_BYTES(expected, actual, sizeof(expected));
}

static void one_point_is_one_mark(void)
{
	const struct doodle_point points[] = {{300, -20}};
	const uint16_t ends[] = {1};
	uint8_t expected[DOODLE_PICTURE_BYTES] = {0};
	uint8_t actual[DOODLE_PICTURE_BYTES];

	expected[at(31, 31)] = 96;
	expected[at(31, 32)] = 143;
	expected[at(32, 31)] = 143;
	expected[at(32, 32)] = 207;
	RENDER(points, ends, actual);
	CHECK_BYTES(expected, actual, sizeof(expected));
}

static void level_line_fills_the_width(void)
{
	const struct doodle_point points[] = {{0, 0}, {10, 0}};
	const uint16_t ends[] = {2};
	uint8_t expected[DOODLE_PICTURE_BYTES] = {0};
	uint8_t actual[DOODLE_PICTURE_BYTES];

	expected[at(31, 1)] = 96;
	expected[at(32, 1)] = 143;
	for (size_t column = 2; column < 62; column++) {
		expected[at(31, column)] = 191;
		expected[at(32, column)] = 255;
	}
	expected[at(31, 62)] = 143;
	expected[at(32, 62)] = 207;
	RENDER(points, ends, actual);
	CHECK_BYTES(expected, actual, sizeof(expected));
}

static void upright_line_is_level_line_turned(void)
{
	const struct doodle_point across[] = {{0, 0}, {10, 0}};
	const struct doodle_point down[] = {{0, 0}, {0, 10}};
	const uint16_t ends[] = {2};
	uint8_t level[DOODLE_PICTURE_BYTES];
	uint8_t upright[DOODLE_PICTURE_BYTES];

	RENDER(across, ends, level);
	RENDER(down, ends, upright);
	CHECK_EQUAL(191, upright[at(10, 31)]);
	for (size_t row = 0; row < DOODLE_PICTURE_SIDE; row++) {
		for (size_t column = 0; column < DOODLE_PICTURE_SIDE; column++) {
			CHECK_EQUAL(level[at(column, row)], upright[at(row, column)]);
		}
	}
}

static void diagonal_line_covers_by_distance(void)
{
	const struct doodle_point points[] = {{0, 0}, {10, 10}};
	const uint16_t ends[] = {2};
	uint8_t actual[DOODLE_PICTURE_BYTES];

	RENDER(points, ends, actual);
	CHECK_EQUAL(255, actual[at(10, 10)]);
	CHECK_EQUAL(159, actual[at(10, 11)]);
	CHECK_EQUAL(159, actual[at(11, 10)]);
	CHECK_EQUAL(0, actual[at(10, 12)]);
	CHECK_EQUAL(0, actual[at(12, 10)]);
}

static void two_strokes_stay_apart(void)
{
	const struct doodle_point points[] = {{0, 0}, {10, 0}};
	const uint16_t ends[] = {1, 2};
	uint8_t actual[DOODLE_PICTURE_BYTES];

	RENDER(points, ends, actual);
	CHECK_EQUAL(0, actual[at(32, 31)]);
	CHECK_EQUAL(143, actual[at(32, 1)]);
	CHECK_EQUAL(207, actual[at(32, 2)]);
	CHECK_EQUAL(207, actual[at(32, 62)]);
	CHECK_EQUAL(0, actual[at(32, 63)]);
}

static void size_and_place_do_not_matter(void)
{
	const struct doodle_point near[] = {{0, 0}, {7, 3}, {2, 9}};
	const struct doodle_point far[] = {{-500, 40}, {-150, 190}, {-400, 490}};
	const uint16_t ends[] = {2, 3};
	uint8_t small[DOODLE_PICTURE_BYTES];
	uint8_t large[DOODLE_PICTURE_BYTES];

	RENDER(near, ends, small);
	RENDER(far, ends, large);
	CHECK_BYTES(small, large, sizeof(small));
	CHECK(small[at(2, 8)] != 0);
}

static void shorter_side_sits_in_the_middle(void)
{
	const struct doodle_point points[] = {{0, 0}, {10, 0}, {10, 5}, {0, 5}, {0, 0}};
	const uint16_t ends[] = {5};
	const size_t empty[] = {0, 3, 32, 60, 63};
	uint8_t actual[DOODLE_PICTURE_BYTES];

	RENDER(points, ends, actual);
	/* The level sides run on fine rows 68 and 188, the upright sides on fine columns 8 and
	 * 248. */
	for (size_t row = 0; row < DOODLE_PICTURE_SIDE; row++) {
		const int expected = row == 16 || row == 46   ? 191
				     : row == 17 || row == 47 ? 255
							      : 0;

		CHECK_EQUAL(expected, actual[at(row, 32)]);
	}
	for (size_t place = 0; place < COUNT(empty); place++) {
		CHECK_EQUAL(0, actual[at(32, empty[place])]);
	}
	CHECK_EQUAL(191, actual[at(32, 1)]);
	CHECK_EQUAL(255, actual[at(32, 2)]);
	CHECK_EQUAL(191, actual[at(32, 61)]);
	CHECK_EQUAL(255, actual[at(32, 62)]);
}

static void empty_stroke_adds_nothing(void)
{
	const struct doodle_point points[] = {{0, 0}, {7, 3}, {2, 9}};
	const uint16_t plain[] = {2, 3};
	const uint16_t with_empty[] = {0, 2, 2, 3, 3};
	uint8_t expected[DOODLE_PICTURE_BYTES];
	uint8_t actual[DOODLE_PICTURE_BYTES];

	RENDER(points, plain, expected);
	RENDER(points, with_empty, actual);
	CHECK_BYTES(expected, actual, sizeof(expected));
	CHECK(expected[at(2, 8)] != 0);
}

static void limits_of_the_area_stay_inside(void)
{
	/*
	 * The area of the game, a byte and all that a point holds. Each has the checksum of the
	 * picture that the engine of the trainer makes of the same strokes.
	 */
	static const struct {
		int16_t left;
		int16_t top;
		int16_t right;
		int16_t bottom;
		uint32_t sum;
	} areas[] = {
		{0, 0, 391, 241, 205397834u},
		{0, 0, 255, 255, 2075882368u},
		{INT16_MIN, INT16_MIN, INT16_MAX, INT16_MAX, 2075882368u},
	};
	static const uint16_t ends[] = {5, 7, 9, 10};

	for (size_t area = 0; area < COUNT(areas); area++) {
		const int16_t left = areas[area].left;
		const int16_t top = areas[area].top;
		const int16_t right = areas[area].right;
		const int16_t bottom = areas[area].bottom;
		const struct doodle_point points[] = {
			{left, top},    {right, top},    {right, bottom}, {left, bottom},
			{left, top},    {left, top},     {right, bottom}, {right, top},
			{left, bottom}, {right, bottom},
		};
		const struct doodle_drawing drawing = {
			.points = points,
			.point_count = COUNT(points),
			.ends = ends,
			.stroke_count = COUNT(ends),
		};
		/* The address sanitizer sees each step outside a block of the exact size. */
		uint8_t *exact = malloc(DOODLE_SCRATCH_BYTES);
		uint8_t *out = malloc(DOODLE_PICTURE_BYTES);
		bool frame_is_empty = true;
		uint32_t sum = 0;

		if (exact != NULL && out != NULL) {
			doodle_picture_render(&drawing, exact, out);
			sum = checksum(CHECKSUM_START, out, DOODLE_PICTURE_BYTES);
			for (size_t place = 0; place < DOODLE_PICTURE_SIDE; place++) {
				if (out[at(0, place)] != 0 || out[at(place, 0)] != 0 ||
				    out[at(DOODLE_PICTURE_SIDE - 1, place)] != 0 ||
				    out[at(place, DOODLE_PICTURE_SIDE - 1)] != 0) {
					frame_is_empty = false;
				}
			}
		}
		free(exact);
		free(out);
		CHECK_EQUAL(areas[area].sum, sum);
		CHECK(frame_is_empty);
	}
}

static void random_drawings_give_the_pictures_of_the_trainer(void)
{
	/*
	 * The area of the game, a byte, all that a point holds, a few cells and two thin areas.
	 * Each has the checksum of the pictures that the engine of the trainer makes of the same
	 * drawings.
	 */
	static const struct {
		int16_t left;
		int16_t right;
		int16_t top;
		int16_t bottom;
		uint32_t sum;
	} areas[] = {
		{0, 391, 0, 241, 488430030u},
		{0, 255, 0, 255, 2738822779u},
		{INT16_MIN, INT16_MAX, INT16_MIN, INT16_MAX, 1376174427u},
		{-2, 2, -2, 2, 291126175u},
		{INT16_MIN, INT16_MAX, 7, 8, 1706533034u},
		{-3, -2, INT16_MIN, INT16_MAX, 605570114u},
	};
	/* The scratch lies between two guards, so that the fast build also sees a mark outside
	 * it. */
	static uint8_t guarded[3 * DOODLE_SCRATCH_BYTES];
	static uint8_t out[DOODLE_PICTURE_BYTES];
	struct doodle_point points[40];
	uint16_t ends[8];
	uint64_t seed = 11;

	memset(guarded, 0, sizeof(guarded));
	for (size_t area = 0; area < COUNT(areas); area++) {
		uint32_t sum = CHECKSUM_START;

		for (int round = 0; round < 200; round++) {
			struct doodle_drawing drawing = {
				.points = points,
				.point_count = (size_t)test_between(&seed, 1, 40),
				.ends = ends,
				.stroke_count = (size_t)test_between(&seed, 1, 8),
			};
			uint16_t end = 0;

			for (size_t point = 0; point < drawing.point_count; point++) {
				points[point].x = (int16_t)test_between(&seed, areas[area].left,
									areas[area].right);
				points[point].y = (int16_t)test_between(&seed, areas[area].top,
									areas[area].bottom);
			}
			/* Some strokes are empty, and some points lie in no stroke. */
			for (size_t stroke = 0; stroke < drawing.stroke_count; stroke++) {
				end = (uint16_t)test_between(&seed, end,
							     (int64_t)drawing.point_count);
				ends[stroke] = end;
			}
			doodle_picture_render(&drawing, guarded + DOODLE_SCRATCH_BYTES, out);
			sum = checksum(sum, out, sizeof(out));
		}
		CHECK_EQUAL(areas[area].sum, sum);
	}
	for (size_t byte = 0; byte < DOODLE_SCRATCH_BYTES; byte++) {
		CHECK_EQUAL(0, guarded[byte]);
		CHECK_EQUAL(0, guarded[2 * DOODLE_SCRATCH_BYTES + byte]);
	}
}

int main(void)
{
	RUN(empty_drawing_is_black, "an empty drawing gives a black picture");
	RUN(one_point_is_one_mark, "one point becomes one brush mark in the middle");
	RUN(level_line_fills_the_width, "a level line fills the width and stays in the middle row");
	RUN(upright_line_is_level_line_turned, "an upright line is the level line turned");
	RUN(diagonal_line_covers_by_distance, "a diagonal line covers each pixel by its distance");
	RUN(two_strokes_stay_apart, "two strokes stay apart");
	RUN(size_and_place_do_not_matter,
	    "the size and the place of a drawing do not change its picture");
	RUN(shorter_side_sits_in_the_middle, "the shorter side sits in the middle");
	RUN(empty_stroke_adds_nothing, "a stroke without points adds nothing");
	RUN(limits_of_the_area_stay_inside,
	    "strokes at the limits of the drawing area stay inside the scratch and the frame");
	RUN(random_drawings_give_the_pictures_of_the_trainer,
	    "random drawings give the pictures of the trainer's engine");
	return test_result("picture");
}
