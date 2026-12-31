#ifndef DOODLE_KERNELS_H
#define DOODLE_KERNELS_H

#include <stdint.h>

/*
 * One output channel of a 3 x 3 convolution. A cell holds its value minus 128, so the ring of zeros
 * around the input holds -128, and `start` already carries 128 times the sum of the weights. The
 * cells of a tensor follow each other row by row, with the channels of one place side by side.
 */
struct doodle_plane {
	/* The upper left cell of the ring, channel 0. */
	const int8_t *input;
	/* Three rows of three places with `channels` weights each. */
	const int8_t *kernel;
	/* The first cell of this channel in the tensor that the layer adds, or NULL. */
	const int8_t *kept;
	/* The first cell of this channel inside the ring of the output. */
	int8_t *output;
	uint32_t channels;
	/* Cells from one row of the input to the next. */
	uint32_t in_stride;
	/* Places of the input from one output place to the next: 1 or 2. */
	uint32_t step;
	/* Places in one row and one column of the output. */
	uint32_t side;
	/* Cells from one output place to the next. */
	uint32_t out_step;
	/* Cells from one row of the output to the next. */
	uint32_t out_stride;
	int32_t start;
	int32_t multiplier;
	uint32_t shift;
	int64_t kept_multiplier;
};

void doodle_convolve(const struct doodle_plane *plane);

/* The values of `doodle_convolve` by the plain sum, for the tests and the self-check. */
void doodle_convolve_plain(const struct doodle_plane *plane);

/* The sums of one dense layer. A cell holds its value minus 128. */
struct doodle_dense {
	/* One row of `inputs` weights for each output. */
	const int8_t *weights;
	const int8_t *values;
	/* Where each sum starts. */
	const int32_t *starts;
	int32_t *sums;
	uint32_t inputs;
	uint32_t outputs;
};

void doodle_dense(const struct doodle_dense *layer);

#endif
