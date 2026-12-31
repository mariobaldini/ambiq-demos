#include "kernels.h"
#include "test.h"

/*
 * Two memories for the blocks whose last byte is the last one that may be read. The checked build
 * of the PC stops at a read past an array. The emulated board (tests/qemu) names the ends of two of
 * its own memories instead, where a read past the end stops the processor.
 */
#ifndef KERNEL_TEST_ENDS
static int8_t first_memory[40000];
static int8_t second_memory[40000];
#define KERNEL_TEST_ENDS                                                                           \
	{first_memory + sizeof(first_memory), second_memory + sizeof(second_memory)}
#endif

static int8_t *block_at_end(size_t memory, size_t size)
{
	int8_t *const ends[2] = KERNEL_TEST_ENDS;

	return ends[memory] - size;
}

static void plane_equals_plain_sum(void)
{
	static int8_t input[23 * 23 * 20];
	static int8_t kernel[9 * 20];
	static int8_t kept[12 * 12 * 3];
	static int8_t expected[12 * 12 * 3];
	static int8_t actual[12 * 12 * 3];
	size_t clamped[3] = {0, 0, 0};
	uint64_t seed = 5;

	for (int round = 0; round < 400; round++) {
		uint32_t side = (uint32_t)test_between(&seed, 1, 10);
		uint32_t step = (uint32_t)test_between(&seed, 1, 2);
		uint32_t channels = (uint32_t)test_between(&seed, 1, 20);
		uint32_t outputs = (uint32_t)test_between(&seed, 1, 3);
		uint32_t channel = (uint32_t)test_between(&seed, 0, outputs - 1);

		for (size_t at = 0; at < sizeof(input); at++) {
			input[at] = (int8_t)test_random(&seed);
		}
		for (size_t at = 0; at < sizeof(kernel); at++) {
			kernel[at] = (int8_t)test_random(&seed);
		}
		for (size_t at = 0; at < sizeof(kept); at++) {
			kept[at] = (int8_t)test_random(&seed);
		}
		memset(expected, 77, sizeof(expected));
		memset(actual, 77, sizeof(actual));

		struct doodle_plane plane = {
			.input = input,
			.kernel = kernel,
			.kept = round % 3 == 0 ? kept + channel : NULL,
			.output = expected + channel,
			.channels = channels,
			.in_stride = (side * step + 2) * channels,
			.step = step,
			.side = side,
			.out_step = outputs,
			.out_stride = (side + 2) * outputs,
			.start = (int32_t)test_between(&seed, -200000, 200000),
			.multiplier = (int32_t)test_between(&seed, 1 << 20, 1 << 23),
			.shift = 31,
			.kept_multiplier = test_between(&seed, 1 << 29, (int64_t)1 << 31),
		};

		doodle_convolve_plain(&plane);
		plane.output = actual + channel;
		doodle_convolve(&plane);
		CHECK_BYTES(expected, actual, sizeof(expected));
		for (uint32_t y = 0; y < side; y++) {
			for (uint32_t x = 0; x < side; x++) {
				int8_t value = expected[channel + y * plane.out_stride +
							x * plane.out_step];

				clamped[value == -128 ? 0 : value == 127 ? 2 : 1] += 1;
			}
		}
	}
	/* The test means little unless its values reach both limits and the range between them. */
	for (size_t kind = 0; kind < 3; kind++) {
		CHECK(clamped[kind] > 500);
	}
}

static void plain_sum_of_one_place(void)
{
	/* One place, one channel: the ring holds -128 and the middle holds 72, which is the value
	 * 200. */
	int8_t input[9];
	int8_t kernel[9] = {1, 2, 3, 4, 5, 6, 7, 8, 9};
	int8_t output[1] = {0};
	struct doodle_plane plane = {
		.input = input,
		.kernel = kernel,
		.output = output,
		.channels = 1,
		.in_stride = 3,
		.step = 1,
		.side = 1,
		.out_step = 1,
		.out_stride = 3,
		/* 128 times the sum of the weights makes up for the stored values. */
		.start = 128 * 45,
		.multiplier = 1 << 20,
		.shift = 23,
	};

	memset(input, -128, sizeof(input));
	input[4] = 72;
	doodle_convolve_plain(&plane);
	/* 200 times the weight 5 is 1000, and an eighth of it is 125. */
	CHECK_EQUAL(125 - 128, output[0]);
}

static void dense_adds_each_row(void)
{
	static int8_t weights[40 * 70];
	int8_t values[70];
	uint64_t seed = 8;

	for (int round = 0; round < 200; round++) {
		uint32_t inputs = (uint32_t)test_between(&seed, 1, 70);
		uint32_t outputs = (uint32_t)test_between(&seed, 1, 40);
		int32_t expected[40];
		int32_t starts[40];
		int32_t actual[40];

		for (size_t at = 0; at < sizeof(weights); at++) {
			weights[at] = (int8_t)test_random(&seed);
		}
		for (size_t at = 0; at < sizeof(values); at++) {
			values[at] = (int8_t)test_random(&seed);
		}
		for (size_t at = 0; at < 40; at++) {
			actual[at] = 77;
		}
		for (uint32_t output = 0; output < outputs; output++) {
			starts[output] = (int32_t)test_between(&seed, -1000000, 1000000);
			expected[output] = starts[output];
			for (uint32_t at = 0; at < inputs; at++) {
				expected[output] += weights[output * inputs + at] * values[at];
			}
		}

		struct doodle_dense layer = {
			.weights = weights,
			.values = values,
			.starts = starts,
			.sums = actual,
			.inputs = inputs,
			.outputs = outputs,
		};

		doodle_dense(&layer);
		for (uint32_t output = 0; output < outputs; output++) {
			CHECK_EQUAL(expected[output], actual[output]);
		}
		if (outputs != 40) {
			CHECK_EQUAL(77, actual[outputs]);
		}
	}
}

static void plane_adds_every_count_to_its_end(void)
{
	enum {
		side = 5,
		ring = side + 2,
	};
	static int8_t kept[ring * ring];
	static int8_t expected[ring * ring];
	static int8_t actual[ring * ring];
	size_t between = 0;
	uint32_t root = 1;
	uint64_t seed = 13;

	for (uint32_t channels = 1; channels <= 256; channels++) {
		root += (root + 1) * (root + 1) <= channels;
		for (uint32_t step = 1; step <= 2; step++) {
			const size_t row = (size_t)3 * channels;
			const size_t advance = (size_t)step * channels;
			const size_t down = (size_t)(side * step + 2) * channels;
			/* The last place of the last row that a plane reads ends the input. */
			const size_t cells =
				((side - 1) * step + 2) * down + (side - 1) * advance + row;
			int8_t *input = block_at_end(0, cells);
			int8_t *kernel = block_at_end(1, 3 * row);
			struct doodle_plane plane = {
				.input = input,
				.kernel = kernel,
				.output = actual,
				.channels = channels,
				.in_stride = (uint32_t)down,
				.step = step,
				.side = side,
				.out_step = 1,
				.out_stride = ring,
				.multiplier = 1,
			};

			for (size_t at = 0; at < cells; at++) {
				input[at] = (int8_t)test_random(&seed);
			}
			for (size_t at = 0; at < 3 * row; at++) {
				kernel[at] = (int8_t)test_random(&seed);
			}
			for (size_t at = 0; at < sizeof(kept); at++) {
				kept[at] = (int8_t)test_random(&seed);
			}
			for (uint32_t y = 0; y < side; y++) {
				for (uint32_t x = 0; x < side; x++) {
					const int8_t *window =
						input + (size_t)y * step * down + x * advance;
					int32_t sum = 0;

					for (size_t line = 0; line < 3; line++) {
						for (size_t tap = 0; tap < row; tap++) {
							sum += kernel[line * row + tap] *
							       window[line * down + tap];
						}
					}
					/* Without a scale, only an exact sum gives this value. */
					plane.start = 100 - sum;
					memset(actual, 77, sizeof(actual));
					doodle_convolve(&plane);
					if (actual[y * ring + x] != 100 - 128) {
						printf("%" PRIu32 " channels, step %" PRIu32
						       ", place %" PRIu32 " of row %" PRIu32 ":\n",
						       channels, step, x, y);
					}
					CHECK_EQUAL(100 - 128, actual[y * ring + x]);
				}
			}

			/*
			 * A sum spreads with the root of its count, and this scale keeps most
			 * values between the limits.
			 */
			plane.start = (int32_t)(32768 * root) +
				      (int32_t)test_between(&seed, -20000, 20000);
			plane.multiplier = (int32_t)((1 << 23) / root);
			plane.shift = 31;
			plane.kept = channels % 2 == 0 ? kept : NULL;
			plane.kept_multiplier = test_between(&seed, 1 << 28, 1 << 30);
			memset(expected, 77, sizeof(expected));
			memset(actual, 77, sizeof(actual));
			plane.output = expected;
			doodle_convolve_plain(&plane);
			plane.output = actual;
			doodle_convolve(&plane);
			if (memcmp(expected, actual, sizeof(expected)) != 0) {
				printf("%" PRIu32 " channels, step %" PRIu32 ":\n", channels, step);
			}
			CHECK_BYTES(expected, actual, sizeof(expected));
			for (uint32_t y = 0; y < side; y++) {
				for (uint32_t x = 0; x < side; x++) {
					int8_t value = expected[y * ring + x];

					between += value != -128 && value != 127;
				}
			}
		}
	}
	/* The comparison means little unless most values stay between the limits. */
	CHECK(between > 256 * 2 * side * side / 2);
}

static void dense_adds_every_count_to_its_end(void)
{
	enum {
		outputs = 3,
	};
	uint64_t seed = 34;

	for (uint32_t inputs = 1; inputs <= 300; inputs++) {
		int8_t *weights = block_at_end(0, (size_t)outputs * inputs);
		int8_t *values = block_at_end(1, inputs);
		int32_t expected[outputs];
		int32_t starts[outputs];
		int32_t actual[outputs];
		struct doodle_dense layer = {
			.weights = weights,
			.values = values,
			.starts = starts,
			.sums = actual,
			.inputs = inputs,
			.outputs = outputs,
		};

		for (size_t at = 0; at < (size_t)outputs * inputs; at++) {
			weights[at] = (int8_t)test_random(&seed);
		}
		for (size_t at = 0; at < inputs; at++) {
			values[at] = (int8_t)test_random(&seed);
		}
		for (uint32_t output = 0; output < outputs; output++) {
			starts[output] = (int32_t)test_between(&seed, -1000000, 1000000);
			expected[output] = starts[output];
			for (uint32_t at = 0; at < inputs; at++) {
				expected[output] += weights[output * inputs + at] * values[at];
			}
		}
		doodle_dense(&layer);
		for (uint32_t output = 0; output < outputs; output++) {
			if (expected[output] != actual[output]) {
				printf("%" PRIu32 " inputs, output %" PRIu32 ":\n", inputs, output);
			}
			CHECK_EQUAL(expected[output], actual[output]);
		}
	}
}

static void kernel_tests(void)
{
	RUN(plain_sum_of_one_place,
	    "the plain sum of one place is its weights times its values, scaled");
	RUN(plane_equals_plain_sum,
	    "a plane gives the values of the plain sum for every side, step and channel count");
	RUN(plane_adds_every_count_to_its_end, "a plane adds exactly the products of its places, "
					       "from 3 to 768 for each row, and reads "
					       "no byte past its input and its weights");
	RUN(dense_adds_each_row,
	    "a dense layer adds each row of weights times the values to its sum, for every count");
	RUN(dense_adds_every_count_to_its_end,
	    "a dense layer reads no byte past its weights and its values, for every count");
}

/* The emulated board runs these tests from its own main, after the tests of its memories. */
#ifndef KERNEL_TESTS_WITHOUT_MAIN
int main(void)
{
	kernel_tests();
	return test_result("kernels");
}
#endif
