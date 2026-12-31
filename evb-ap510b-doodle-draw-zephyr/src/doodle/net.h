#ifndef DOODLE_NET_H
#define DOODLE_NET_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

enum doodle_layer_kind {
	/* A 3 x 3 kernel over a border of zeros. */
	DOODLE_CONV,
	/* The sum of each channel over all places. The scores lose nothing to rounding that way. */
	DOODLE_MEAN,
	/* The scores. It must be the last layer. */
	DOODLE_DENSE,
};

struct doodle_layer {
	enum doodle_layer_kind kind;
	/* The channels of a convolution, or the count of the scores. */
	uint16_t channels;
	/* Places of the input from one output place to the next. 2 halves the side. */
	uint8_t step;
	/* The input of this layer stays whole until a later layer adds it. */
	bool keep;
	/* The kept values join the sums of this layer before the cut at zero. */
	bool add;
};

#define DOODLE_NET_MOST_LAYERS  24
#define DOODLE_NET_MOST_OUTPUTS 256
#define DOODLE_NET_BUFFERS      3
/* A tensor stores a value minus 128, so that the weights and the values multiply as signed bytes.
 */
#define DOODLE_NET_ZERO         (-128)

struct doodle_stage {
	struct doodle_layer layer;
	size_t side;
	size_t channels;
	size_t out_side;
	size_t out_channels;
	/* The first byte of the layer in the weights. */
	size_t offset;
	size_t steps;
	size_t source;
	size_t target;
	size_t kept;
	/* The input has a ring of one place around it. */
	bool ringed;
};

size_t doodle_stage_fan(const struct doodle_stage *stage);
size_t doodle_stage_terms(const struct doodle_stage *stage);
size_t doodle_stage_bytes(const struct doodle_stage *stage);
/* The cells of the output in its buffer. */
size_t doodle_stage_held(const struct doodle_stage *stage);
/* What each stored input of the layer lacks of its value: 128 in a tensor, nothing in the sums. */
int32_t doodle_stage_lacking(const struct doodle_stage *stage);

struct doodle_net {
	size_t side;
	size_t count;
	struct doodle_stage stages[DOODLE_NET_MOST_LAYERS];
	size_t inputs;
	size_t outputs;
	size_t weight_bytes;
	/* The calls of `doodle_net_step` that one run takes. */
	size_t steps;
	/* The multiplications of one run. */
	uint64_t products;
	/* The cells of the largest tensor with its ring. */
	size_t widest;
	/* The weights of one output of the widest convolution. */
	size_t largest_kernel;
	/* The channels that the mean sums, or 0. */
	size_t pooled;
};

/* Returns NULL, or what is wrong with the layers and how to correct it. */
const char *doodle_net_plan(struct doodle_net *net, uint16_t side,
			    const struct doodle_layer *layers, size_t count);

/* The owner gives the memory, and both byte arrays start at a multiple of 16 bytes. */
struct doodle_net_buffers {
	/* `widest` cells each. */
	int8_t *values[DOODLE_NET_BUFFERS];
	/* `pooled` sums. */
	uint32_t *sums;
	/*
	 * `largest_kernel` weights. A convolution reads each weight at every place, and program
	 * memory is slow to read, so it works from this copy of the weights of one output.
	 */
	int8_t *kernel;
};

struct doodle_net_run {
	size_t stage;
	size_t part;
};

/*
 * Does one bounded piece of the work. It returns true when the `outputs` scores are complete. The
 * input has `inputs` bytes, and a run starts from a zeroed `run`.
 */
bool doodle_net_step(const struct doodle_net *net, struct doodle_net_run *run,
		     const uint8_t *weights, const uint8_t *input,
		     const struct doodle_net_buffers *buffers, int32_t *scores);

void doodle_net_infer(const struct doodle_net *net, const uint8_t *weights, const uint8_t *input,
		      const struct doodle_net_buffers *buffers, int32_t *scores);

/*
 * One weighted layer in the order of the file: each sum starts at its bias, and the sum times
 * `multiplier` loses `shift` bits. A layer that adds has a multiplier in `kept` for the kept value
 * of each output, and `kept` is NULL otherwise. The start in the file also holds `lacking` times
 * the weights of its output, which makes up for what every stored input lacks. Returns the bytes
 * of the layer, or 0 when a scale is out of range.
 */
size_t doodle_net_write_layer(uint8_t *out, int32_t lacking, size_t count, const int32_t *bias,
			      const int32_t *multiplier, const uint8_t *shift, const int64_t *kept,
			      const int8_t *kernel, size_t kernel_count);

#endif
