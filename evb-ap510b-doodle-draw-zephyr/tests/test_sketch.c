#include "sketch.h"
#include "test.h"

static struct doodle_point small_points[5];
static uint16_t small_ends[2];
static char text[DOODLE_SKETCH_LINE_BYTES];

static struct doodle_sketch small_sketch(void)
{
	struct doodle_sketch sketch;

	doodle_sketch_init(&sketch, small_points, 5, small_ends, 2);
	return sketch;
}

static bool add(struct doodle_sketch *sketch, int x, int y)
{
	return doodle_sketch_add(sketch, (struct doodle_point){.x = (int16_t)x, .y = (int16_t)y});
}

/* The buffer starts without a zero byte, so the line must bring its own. */
#define CHECK_LINE(expected, sketch, told, buffer)                                                 \
	do {                                                                                       \
		size_t test_length;                                                                \
		memset(buffer, '#', DOODLE_SKETCH_LINE_BYTES);                                     \
		test_length = doodle_sketch_line(sketch, told, buffer);                            \
		CHECK_EQUAL(strlen(expected), test_length);                                        \
		CHECK_EQUAL(0, (buffer)[test_length]);                                             \
		CHECK_TEXT(expected, buffer);                                                      \
	} while (0)

static void points_join_one_stroke(void)
{
	struct doodle_sketch sketch = small_sketch();
	struct doodle_drawing drawing;

	CHECK(add(&sketch, 1, 2));
	CHECK(add(&sketch, 8, 2));
	doodle_sketch_lift(&sketch);
	CHECK(add(&sketch, 3, 9));
	drawing = doodle_sketch_drawing(&sketch);
	CHECK_EQUAL(2, drawing.stroke_count);
	CHECK_EQUAL(2, drawing.ends[0]);
	CHECK_EQUAL(3, drawing.ends[1]);
	CHECK_EQUAL(3, drawing.point_count);
	CHECK_EQUAL(8, drawing.points[1].x);
	CHECK_EQUAL(2, drawing.points[1].y);
	CHECK_EQUAL(3, drawing.points[2].x);
	CHECK_EQUAL(9, drawing.points[2].y);
}

static void resting_finger_adds_nothing(void)
{
	struct doodle_sketch sketch = small_sketch();

	CHECK(add(&sketch, 1, 2));
	CHECK(!add(&sketch, 2, 3));
	CHECK(add(&sketch, 3, 2));
	CHECK_EQUAL(2, doodle_sketch_drawing(&sketch).point_count);
}

static void full_sketch_refuses_more(void)
{
	struct doodle_sketch sketch = small_sketch();
	struct doodle_drawing drawing;

	for (int point = 0; point < 5; point++) {
		CHECK(add(&sketch, point * 10, 0));
	}
	CHECK(!add(&sketch, 90, 0));
	doodle_sketch_lift(&sketch);
	CHECK(doodle_sketch_full(&sketch));
	CHECK(!add(&sketch, 90, 0));
	drawing = doodle_sketch_drawing(&sketch);
	CHECK_EQUAL(1, drawing.stroke_count);
	CHECK_EQUAL(5, drawing.ends[0]);

	doodle_sketch_clear(&sketch);
	CHECK(!doodle_sketch_full(&sketch));
	for (int stroke = 0; stroke < 2; stroke++) {
		CHECK(add(&sketch, stroke * 10, 0));
		doodle_sketch_lift(&sketch);
	}
	CHECK(doodle_sketch_full(&sketch));
	CHECK(!add(&sketch, 90, 0));
	drawing = doodle_sketch_drawing(&sketch);
	CHECK_EQUAL(2, drawing.stroke_count);
	CHECK_EQUAL(1, drawing.ends[0]);
	CHECK_EQUAL(2, drawing.ends[1]);
}

static void clear_starts_again(void)
{
	struct doodle_sketch sketch = small_sketch();
	struct doodle_drawing drawing;

	CHECK(add(&sketch, 1, 2));
	doodle_sketch_clear(&sketch);
	drawing = doodle_sketch_drawing(&sketch);
	CHECK_EQUAL(0, drawing.point_count);
	CHECK_EQUAL(0, drawing.stroke_count);
	CHECK(add(&sketch, 1, 2));
	drawing = doodle_sketch_drawing(&sketch);
	CHECK_EQUAL(1, drawing.stroke_count);
	CHECK_EQUAL(1, drawing.ends[0]);
}

static void console_lines_of_a_drawing(void)
{
	struct doodle_point points[40];
	uint16_t ends[3];
	struct doodle_sketch sketch;
	uint16_t told = 0;

	doodle_sketch_init(&sketch, points, 40, ends, 3);
	for (int point = 0; point < 14; point++) {
		CHECK(add(&sketch, 3 * point, 7));
	}
	doodle_sketch_lift(&sketch);
	CHECK(add(&sketch, 391, 241));
	CHECK_LINE("0: 0,7 3,7 6,7 9,7 12,7 15,7 18,7 21,7 24,7 27,7 30,7 33,7", &sketch, &told,
		   text);
	CHECK_LINE("0: 36,7 39,7", &sketch, &told, text);
	CHECK_LINE("1: 391,241", &sketch, &told, text);
	CHECK_LINE("", &sketch, &told, text);
	CHECK_EQUAL(15, told);
}

static void init_starts_an_empty_sketch(void)
{
	struct doodle_sketch sketch = small_sketch();
	struct doodle_drawing drawing = doodle_sketch_drawing(&sketch);

	CHECK_EQUAL(0, drawing.point_count);
	CHECK_EQUAL(0, drawing.stroke_count);
	CHECK(drawing.points == small_points);
	CHECK(drawing.ends == small_ends);
	CHECK(!doodle_sketch_full(&sketch));

	CHECK(add(&sketch, 1, 2));
	doodle_sketch_init(&sketch, small_points, 5, small_ends, 2);
	CHECK_EQUAL(0, doodle_sketch_drawing(&sketch).point_count);
	/* Only a new stroke takes a point this near to the last one. */
	CHECK(add(&sketch, 2, 3));
	drawing = doodle_sketch_drawing(&sketch);
	CHECK_EQUAL(1, drawing.stroke_count);
	CHECK_EQUAL(1, drawing.ends[0]);
}

static void sketch_without_room_takes_nothing(void)
{
	static const uint16_t limits[3][2] = {{0, 0}, {5, 0}, {0, 2}};

	for (size_t kind = 0; kind < 3; kind++) {
		const uint16_t point_limit = limits[kind][0];
		const uint16_t stroke_limit = limits[kind][1];
		struct doodle_sketch sketch;
		struct doodle_drawing drawing;
		uint16_t told = 0;

		doodle_sketch_init(&sketch, point_limit == 0 ? NULL : small_points, point_limit,
				   stroke_limit == 0 ? NULL : small_ends, stroke_limit);
		CHECK(doodle_sketch_full(&sketch));
		CHECK(!add(&sketch, 1, 2));
		doodle_sketch_lift(&sketch);
		drawing = doodle_sketch_drawing(&sketch);
		CHECK_EQUAL(0, drawing.point_count);
		CHECK_EQUAL(0, drawing.stroke_count);
		CHECK_LINE("", &sketch, &told, text);
		CHECK_EQUAL(0, told);
	}
}

static void two_pixels_away_is_a_new_point(void)
{
	for (int down = -2; down <= 2; down++) {
		for (int across = -2; across <= 2; across++) {
			struct doodle_sketch sketch = small_sketch();
			const bool far = across == -2 || across == 2 || down == -2 || down == 2;

			CHECK(add(&sketch, 10, -10));
			CHECK_EQUAL(far, add(&sketch, 10 + across, -10 + down));
			doodle_sketch_lift(&sketch);
			CHECK(add(&sketch, 10 + across, -10 + down));
			CHECK_EQUAL(2, doodle_sketch_drawing(&sketch).stroke_count);
		}
	}
}

static void lines_give_the_sign_of_a_number(void)
{
	struct doodle_sketch sketch = small_sketch();
	uint16_t told = 0;

	CHECK(add(&sketch, -5, 7));
	CHECK(add(&sketch, 0, INT16_MIN));
	doodle_sketch_lift(&sketch);
	CHECK(add(&sketch, INT16_MAX, -1));
	CHECK_LINE("0: -5,7 0,-32768", &sketch, &told, text);
	CHECK_LINE("1: 32767,-1", &sketch, &told, text);
	CHECK_LINE("", &sketch, &told, text);
}

static void longest_line_fits_its_buffer(void)
{
	static const char longest[] =
		"10000: -32768,-32768 -32766,-32768 -32768,-32768 -32766,-32768"
		" -32768,-32768 -32766,-32768 -32768,-32768 -32766,-32768"
		" -32768,-32768 -32766,-32768 -32768,-32768 -32766,-32768";
	static struct doodle_point points[10012];
	static uint16_t ends[10001];
	struct doodle_sketch sketch;
	uint16_t told = 10000;
	char *exact;
	size_t length;
	bool same;

	doodle_sketch_init(&sketch, points, 10012, ends, 10001);
	for (int stroke = 0; stroke < 10000; stroke++) {
		CHECK(add(&sketch, 0, 0));
		doodle_sketch_lift(&sketch);
	}
	for (int point = 0; point < 12; point++) {
		CHECK(add(&sketch, point % 2 == 0 ? INT16_MIN : INT16_MIN + 2, INT16_MIN));
	}
	/* The address sanitizer sees each byte outside a block of the exact size. */
	exact = malloc(DOODLE_SKETCH_LINE_BYTES);
	CHECK(exact != NULL);
	memset(exact, '#', DOODLE_SKETCH_LINE_BYTES);
	length = doodle_sketch_line(&sketch, &told, exact);
	same = length == sizeof(longest) - 1 && memcmp(longest, exact, sizeof(longest)) == 0;
	free(exact);
	CHECK_EQUAL(DOODLE_SKETCH_LINE_BYTES - 2, length);
	CHECK(same);
	CHECK_EQUAL(10012, told);
}

static void last_points_of_the_largest_sketch(void)
{
	static struct doodle_point points[UINT16_MAX];
	uint16_t ends[1];
	struct doodle_sketch sketch;
	uint16_t told = UINT16_MAX - 5;

	doodle_sketch_init(&sketch, points, UINT16_MAX, ends, 1);
	for (int point = 0; point < UINT16_MAX; point++) {
		CHECK(add(&sketch, point % 2 * 2, 0));
	}
	CHECK(!add(&sketch, 9, 9));
	CHECK(doodle_sketch_full(&sketch));
	CHECK_EQUAL(UINT16_MAX, doodle_sketch_drawing(&sketch).point_count);
	CHECK_EQUAL(UINT16_MAX, ends[0]);
	CHECK_LINE("0: 0,0 2,0 0,0 2,0 0,0", &sketch, &told, text);
	CHECK_EQUAL(UINT16_MAX, told);
	CHECK_LINE("", &sketch, &told, text);
}

int main(void)
{
	RUN(points_join_one_stroke, "points join one stroke until the finger lifts");
	RUN(resting_finger_adds_nothing, "a finger that rests adds no points");
	RUN(full_sketch_refuses_more, "a full sketch keeps its strokes and refuses more");
	RUN(clear_starts_again, "clear starts again, also in the middle of a stroke");
	RUN(console_lines_of_a_drawing, "the console lines of a drawing give the number of each "
					"stroke and its points, twelve on a line");
	RUN(init_starts_an_empty_sketch,
	    "init starts an empty sketch in the memory of the owner, also over a used one");
	RUN(sketch_without_room_takes_nothing,
	    "a sketch without room for a point or a stroke is full and takes nothing");
	RUN(two_pixels_away_is_a_new_point,
	    "a point joins the open stroke when it is two pixels away in one direction");
	RUN(lines_give_the_sign_of_a_number, "the console lines give the sign of a number");
	RUN(longest_line_fits_its_buffer,
	    "the longest line fits its buffer with the zero byte after it");
	RUN(last_points_of_the_largest_sketch,
	    "the largest sketch counts and tells its last points");
	return test_result("sketch");
}
