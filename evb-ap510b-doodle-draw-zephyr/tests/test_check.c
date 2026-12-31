#include "check.h"
#include "crc.h"
#include "test.h"

static void stored_drawing_comes_back(void)
{
	static struct doodle_point loaded[DOODLE_CHECK_POINTS];
	static uint16_t loaded_ends[DOODLE_CHECK_STROKES];
	const struct doodle_point points[] = {{0, 255}, {7, 9}, {30, 31}};
	const uint16_t ends[] = {2, 3};
	const struct doodle_drawing drawing = {points, 3, ends, 2};
	const uint8_t expected[] = {44, 1, 2, 2, 0, 7, 255, 9, 1, 30, 31};
	uint8_t bytes[40];
	struct doodle_sample sample;
	size_t size = doodle_check_store(bytes, sizeof(bytes), 300, &drawing);

	CHECK_EQUAL(sizeof(expected), size);
	CHECK_BYTES(expected, bytes, size);
	CHECK(doodle_check_load(bytes, size, loaded, loaded_ends, &sample));
	CHECK_EQUAL(300, sample.class);
	CHECK_EQUAL(size, sample.size);
	CHECK_EQUAL(3, sample.drawing.point_count);
	CHECK_EQUAL(2, sample.drawing.stroke_count);
	for (size_t at = 0; at < 3; at++) {
		CHECK_EQUAL(points[at].x, sample.drawing.points[at].x);
		CHECK_EQUAL(points[at].y, sample.drawing.points[at].y);
	}
	CHECK_EQUAL(2, sample.drawing.ends[0]);
	CHECK_EQUAL(3, sample.drawing.ends[1]);
}

static void unfit_drawing_is_refused(void)
{
	static struct doodle_point loaded[DOODLE_CHECK_POINTS];
	static uint16_t loaded_ends[DOODLE_CHECK_STROKES];
	static struct doodle_point many[256];
	const struct doodle_point points[] = {{0, 255}, {7, 9}};
	const struct doodle_point low[] = {{-1, 0}};
	const struct doodle_point high[] = {{0, 256}};
	const uint16_t two[] = {2};
	const uint16_t one[] = {1};
	const uint16_t long_end[] = {256};
	const struct doodle_drawing drawing = {points, 2, two, 1};
	const struct doodle_drawing below = {low, 1, one, 1};
	const struct doodle_drawing above = {high, 1, one, 1};
	const struct doodle_drawing long_stroke = {many, 256, long_end, 1};
	uint8_t bytes[600];
	struct doodle_sample sample;
	size_t size;

	for (size_t at = 0; at < 256; at++) {
		many[at] = (struct doodle_point){1, 1};
	}
	CHECK_EQUAL(0, doodle_check_store(bytes, 7, 1, &drawing));
	size = doodle_check_store(bytes, sizeof(bytes), 1, &drawing);
	CHECK_EQUAL(8, size);
	for (size_t length = 0; length < size; length++) {
		/* Its own block of exactly this size: a read past the cut is an error of the
		 * checked build. */
		uint8_t *cut = malloc(length + 1);

		memcpy(cut, bytes, length);
		CHECK(!doodle_check_load(cut, length, loaded, loaded_ends, &sample));
		free(cut);
	}
	CHECK_EQUAL(0, doodle_check_store(bytes, sizeof(bytes), 1, &long_stroke));
	CHECK_EQUAL(0, doodle_check_store(bytes, sizeof(bytes), 1, &below));
	CHECK_EQUAL(0, doodle_check_store(bytes, sizeof(bytes), 1, &above));
}

static void too_many_strokes_do_not_load(void)
{
	static struct doodle_point loaded[DOODLE_CHECK_POINTS];
	static uint16_t loaded_ends[DOODLE_CHECK_STROKES];
	uint8_t bytes[3 + 255] = {0, 0, DOODLE_CHECK_STROKES + 1};
	struct doodle_sample sample;

	CHECK(!doodle_check_load(bytes, sizeof(bytes), loaded, loaded_ends, &sample));
	bytes[2] = DOODLE_CHECK_STROKES;
	CHECK(doodle_check_load(bytes, sizeof(bytes), loaded, loaded_ends, &sample));
	CHECK_EQUAL(3 + DOODLE_CHECK_STROKES, sample.size);
}

static void too_many_points_do_not_load(void)
{
	static struct doodle_point loaded[DOODLE_CHECK_POINTS];
	static uint16_t loaded_ends[DOODLE_CHECK_STROKES];
	static uint8_t bytes[3 + 3 * (1 + 2 * 255)];
	struct doodle_sample sample;

	/* Three strokes of 255 points are more than the 512 points of a sample. */
	bytes[2] = 3;
	for (size_t stroke = 0; stroke < 3; stroke++) {
		bytes[3 + stroke * (1 + 2 * 255)] = 255;
	}
	CHECK(!doodle_check_load(bytes, sizeof(bytes), loaded, loaded_ends, &sample));
}

static const struct doodle_layer tiny_layers[] = {
	{.kind = DOODLE_MEAN},
	{.kind = DOODLE_DENSE, .channels = 4},
};

static void report_counts_right_guesses(void)
{
	static struct doodle_check check;
	static struct doodle_check other;
	static struct doodle_net net;
	static uint8_t weights[64];
	static int8_t values[DOODLE_NET_BUFFERS][66 * 66];
	static uint32_t sums[1];
	static int8_t kernel_room[16];
	const struct doodle_net_buffers buffers = {
		.values = {values[0], values[1], values[2]},
		.sums = sums,
		.kernel = kernel_room,
	};
	const int32_t multiplier[] = {1 << 30, 1 << 30, 1 << 30, 1 << 30};
	const uint8_t shift[] = {30, 30, 30, 30};
	const int8_t kernel[] = {0, 0, 0, 0};
	/* Without weights the scores are the biases: class 1 always wins, then 3, then 2, and 0 is
	 * last. */
	const int32_t bias[] = {-5, 9, 3, 4};
	const int32_t other_bias[] = {-5, 9, 3, 5};
	const uint16_t classes[] = {1, 0, 3, 2};
	const struct doodle_point point[] = {{1, 1}};
	const uint16_t end[] = {1};
	const struct doodle_drawing drawing = {point, 1, end, 1};
	uint8_t bytes[100];
	uint8_t expected[4 * 4 * 4];
	size_t size = 0;
	size_t steps = 0;

	CHECK(doodle_net_plan(&net, DOODLE_PICTURE_SIDE, tiny_layers, 2) == NULL);
	CHECK(net.weight_bytes <= sizeof(weights));
	CHECK(net.widest <= sizeof(values[0]));
	CHECK(doodle_net_write_layer(weights, 0, 4, bias, multiplier, shift, NULL, kernel, 4) != 0);
	for (size_t at = 0; at < 4; at++) {
		size_t stored = doodle_check_store(bytes + size, sizeof(bytes) - size, classes[at],
						   &drawing);

		CHECK(stored != 0);
		size += stored;
	}
	doodle_check_begin(&check, bytes, size);
	while (doodle_check_step(&check, &net, weights, &buffers)) {
		steps += 1;
	}
	CHECK_EQUAL(4, steps);
	for (size_t at = 0; at < 16; at++) {
		uint32_t score = (uint32_t)bias[at % 4];

		for (size_t byte = 0; byte < 4; byte++) {
			expected[at * 4 + byte] = (uint8_t)(score >> (8 * byte));
		}
	}
	CHECK_EQUAL(4, check.report.drawings);
	CHECK_EQUAL(1, check.report.first);
	CHECK_EQUAL(3, check.report.third);
	CHECK_EQUAL(doodle_crc32_end(
			    doodle_crc32_update(DOODLE_CRC32_START, expected, sizeof(expected))),
		    check.report.digest);

	CHECK(doodle_net_write_layer(weights, 0, 4, other_bias, multiplier, shift, NULL, kernel,
				     4) != 0);
	doodle_check_begin(&other, bytes, size);
	while (doodle_check_step(&other, &net, weights, &buffers)) {
	}
	CHECK(other.report.digest != check.report.digest);
}

int main(void)
{
	RUN(stored_drawing_comes_back, "a stored drawing comes back as it was");
	RUN(unfit_drawing_is_refused,
	    "a drawing that does not fit is refused, and a cut one does not load");
	RUN(too_many_strokes_do_not_load,
	    "a drawing with more strokes than a sample holds does not load");
	RUN(too_many_points_do_not_load,
	    "a drawing with more points than a sample holds does not load");
	RUN(report_counts_right_guesses,
	    "the report counts right guesses and depends on every score");
	return test_result("check");
}
