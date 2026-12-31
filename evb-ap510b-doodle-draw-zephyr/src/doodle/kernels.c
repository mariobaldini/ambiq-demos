#include "kernels.h"

#include <stddef.h>

/*
 * A sum stays far inside 32 bits: at most 9 * 256 products of two bytes, about 38 million, next to
 * its start.
 */
#if defined(__ARM_FEATURE_MVE) && (__ARM_FEATURE_MVE & 1)

#include <arm_mve.h>

/*
 * GCC 12 moves the five loads of a round of `four` in front of its four sums. The kernels keep the
 * order in which they are written, a load and then its sum, as the Cortex-M55 starts a sum while
 * the load before it still runs. In a build for size, which is the default of Zephyr, GCC 12 also
 * works out every address again for each block, and the loop of `four` grows from 10 instructions
 * to more than 30, so the kernels take the level for speed there.
 */
#if defined(__GNUC__) && !defined(__clang__) && defined(__OPTIMIZE_SIZE__)
#define AT_SPEED __attribute__((optimize("O2", "no-schedule-insns", "no-schedule-insns2")))
#elif defined(__GNUC__) && !defined(__clang__)
#define AT_SPEED __attribute__((optimize("no-schedule-insns", "no-schedule-insns2")))
#else
#define AT_SPEED
#endif

/*
 * Helium takes 16 products for each instruction. GCC 12 does not mask the last round of a loop by
 * itself, so the full blocks run without a mask and one masked step takes the rest: a masked load
 * reads no byte past the count and gives zeros there, which add nothing to a sum. Only with
 * counted blocks and pointers that move by themselves GCC keeps each load and its step in one
 * instruction.
 */
static inline int32_t one(int32_t sum, const int8_t *weights, const int8_t *values, size_t count)
{
	for (size_t blocks = count / 16; blocks != 0; blocks--) {
		sum = vmladavaq_s8(sum, vldrbq_s8(weights), vldrbq_s8(values));
		weights += 16;
		values += 16;
	}
	if (count % 16 != 0) {
		mve_pred16_t rest = vctp8q((uint32_t)(count % 16));

		sum = vmladavaq_s8(sum, vldrbq_z_s8(weights, rest), vldrbq_z_s8(values, rest));
	}
	return sum;
}

/* Four neighbours share each load of the weights. */
static inline void four(int32_t sums[4], const int8_t *weights, const int8_t *a, const int8_t *b,
			const int8_t *c, const int8_t *d, size_t count)
{
	int32_t first = sums[0];
	int32_t second = sums[1];
	int32_t third = sums[2];
	int32_t fourth = sums[3];

	for (size_t blocks = count / 16; blocks != 0; blocks--) {
		int8x16_t weight = vldrbq_s8(weights);

		first = vmladavaq_s8(first, weight, vldrbq_s8(a));
		second = vmladavaq_s8(second, weight, vldrbq_s8(b));
		third = vmladavaq_s8(third, weight, vldrbq_s8(c));
		fourth = vmladavaq_s8(fourth, weight, vldrbq_s8(d));
		weights += 16;
		a += 16;
		b += 16;
		c += 16;
		d += 16;
	}
	if (count % 16 != 0) {
		mve_pred16_t rest = vctp8q((uint32_t)(count % 16));
		int8x16_t weight = vldrbq_z_s8(weights, rest);

		first = vmladavaq_s8(first, weight, vldrbq_z_s8(a, rest));
		second = vmladavaq_s8(second, weight, vldrbq_z_s8(b, rest));
		third = vmladavaq_s8(third, weight, vldrbq_z_s8(c, rest));
		fourth = vmladavaq_s8(fourth, weight, vldrbq_z_s8(d, rest));
	}
	sums[0] = first;
	sums[1] = second;
	sums[2] = third;
	sums[3] = fourth;
}

#else

#define AT_SPEED

static inline int32_t one(int32_t sum, const int8_t *weights, const int8_t *values, size_t count)
{
	for (size_t at = 0; at < count; at++) {
		sum += weights[at] * values[at];
	}
	return sum;
}

/* Four neighbours share each load of the weights. */
static inline void four(int32_t sums[4], const int8_t *weights, const int8_t *a, const int8_t *b,
			const int8_t *c, const int8_t *d, size_t count)
{
	int32_t first = sums[0];
	int32_t second = sums[1];
	int32_t third = sums[2];
	int32_t fourth = sums[3];

	for (size_t at = 0; at < count; at++) {
		int32_t weight = weights[at];

		first += weight * a[at];
		second += weight * b[at];
		third += weight * c[at];
		fourth += weight * d[at];
	}
	sums[0] = first;
	sums[1] = second;
	sums[2] = third;
	sums[3] = fourth;
}

#endif

static inline void finish(const struct doodle_plane *plane, int64_t sum, size_t at)
{
	int64_t value = sum * plane->multiplier + (((int64_t)1 << plane->shift) >> 1);

	if (plane->kept != NULL) {
		value += ((int64_t)plane->kept[at] + 128) * plane->kept_multiplier;
	}
	/* The compilers of the PC and of the board keep the sign in this shift, as the trainer
	 * does. */
	value >>= plane->shift;
	plane->output[at] = (int8_t)((value < 0 ? 0 : value > 255 ? 255 : value) - 128);
}

AT_SPEED void doodle_convolve(const struct doodle_plane *plane)
{
	const size_t row = (size_t)3 * plane->channels;
	const size_t advance = (size_t)plane->step * plane->channels;
	const size_t down = plane->in_stride;
	const size_t across = plane->out_step;
	const int8_t *source = plane->input;
	size_t at = 0;

	for (uint32_t y = 0; y < plane->side; y++) {
		const int8_t *window = source;
		size_t cell = at;

		for (uint32_t x = 0; x < plane->side / 4; x++) {
			int32_t sums[4] = {plane->start, plane->start, plane->start, plane->start};

			for (size_t line = 0; line < 3; line++) {
				const int8_t *first = window + line * down;

				four(sums, plane->kernel + line * row, first, first + advance,
				     first + 2 * advance, first + 3 * advance, row);
			}
			/*
			 * Not a loop: a loop keeps the sums in memory, and GCC 12 then takes one
			 * of them from there in every round of `four`.
			 */
			finish(plane, sums[0], cell);
			finish(plane, sums[1], cell + across);
			finish(plane, sums[2], cell + 2 * across);
			finish(plane, sums[3], cell + 3 * across);
			window += 4 * advance;
			cell += 4 * across;
		}
		for (uint32_t x = 0; x < plane->side % 4; x++) {
			int32_t sum = plane->start;

			for (size_t line = 0; line < 3; line++) {
				sum = one(sum, plane->kernel + line * row, window + line * down,
					  row);
			}
			finish(plane, sum, cell);
			window += advance;
			cell += across;
		}
		source += plane->step * down;
		at += plane->out_stride;
	}
}

void doodle_convolve_plain(const struct doodle_plane *plane)
{
	const size_t taps = (size_t)3 * plane->channels;

	for (size_t y = 0; y < plane->side; y++) {
		for (size_t x = 0; x < plane->side; x++) {
			int64_t sum = plane->start;

			for (size_t row = 0; row < 3; row++) {
				const int8_t *cells = plane->input +
						      (y * plane->step + row) * plane->in_stride +
						      x * plane->step * plane->channels;

				for (size_t tap = 0; tap < taps; tap++) {
					sum += cells[tap] * plane->kernel[row * taps + tap];
				}
			}
			finish(plane, sum, y * plane->out_stride + x * plane->out_step);
		}
	}
}

AT_SPEED void doodle_dense(const struct doodle_dense *layer)
{
	const int8_t *row = layer->weights;

	for (uint32_t output = 0; output < layer->outputs; output++) {
		layer->sums[output] = one(layer->starts[output], row, layer->values, layer->inputs);
		row += layer->inputs;
	}
}
