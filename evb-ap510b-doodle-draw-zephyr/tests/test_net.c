#include "net.h"
#include "test.h"

#include <stdbool.h>

#define COUNT(array) (sizeof(array) / sizeof((array)[0]))

#define CONV(count)  {.kind = DOODLE_CONV, .channels = (count), .step = 1}
#define DOWN(count)  {.kind = DOODLE_CONV, .channels = (count), .step = 2}
#define KEEP(count)  {.kind = DOODLE_CONV, .channels = (count), .step = 1, .keep = true}
#define ADD(count)   {.kind = DOODLE_CONV, .channels = (count), .step = 1, .add = true}
/* Two layers, and the second adds the input of the first. */
#define BLOCK(count) KEEP(count), ADD(count)
#define MEAN         {.kind = DOODLE_MEAN}
#define DENSE(count) {.kind = DOODLE_DENSE, .channels = (count)}

#define FILE_NAME "src/doodle/net.c: "

#define CHANCE_OUTPUTS 8
#define CHANCE_WEIGHTS 256

struct blob {
	uint8_t bytes[4096];
	size_t used;
};

static bool blob_write(struct blob *blob, int32_t lacking, size_t count, const int32_t *bias,
		       const int32_t *multiplier, const uint8_t *shift, const int64_t *kept,
		       const int8_t *kernel, size_t kernel_count)
{
	size_t bytes = doodle_net_write_layer(blob->bytes + blob->used, lacking, count, bias,
					      multiplier, shift, kept, kernel, kernel_count);

	blob->used += bytes;
	return bytes != 0;
}

static bool blob_add(struct blob *blob, size_t count, const int32_t *bias,
		     const int32_t *multiplier, const uint8_t *shift, const int8_t *kernel,
		     size_t kernel_count)
{
	return blob_write(blob, -DOODLE_NET_ZERO, count, bias, multiplier, shift, NULL, kernel,
			  kernel_count);
}

/* A dense layer that hands each of its inputs on unchanged, so a test can read the layer before it.
 */
static bool blob_pass(struct blob *blob, size_t count)
{
	int8_t kernel[9 * 9] = {0};
	int32_t ones[9];
	int32_t zeros[9] = {0};
	uint8_t none[9] = {0};

	if (count > 9) {
		return false;
	}
	for (size_t at = 0; at < count; at++) {
		kernel[at * count + at] = 1;
		ones[at] = 1;
	}
	return blob_add(blob, count, zeros, ones, none, kernel, count * count);
}

/* A layer of chance whose values spread over the whole range, so a wrong cell anywhere changes the
 * scores.
 */
static bool blob_chance(struct blob *blob, uint64_t *seed, const struct doodle_stage *stage)
{
	int8_t kernel[CHANCE_WEIGHTS];
	int32_t bias[CHANCE_OUTPUTS];
	int32_t multiplier[CHANCE_OUTPUTS];
	int64_t kept[CHANCE_OUTPUTS];
	uint8_t shift[CHANCE_OUTPUTS];
	const size_t count = stage->out_channels;
	const size_t weights = count * doodle_stage_fan(stage);
	const bool adds = stage->layer.kind == DOODLE_CONV && stage->layer.add;

	if (count > CHANCE_OUTPUTS || weights > CHANCE_WEIGHTS) {
		return false;
	}
	for (size_t at = 0; at < weights; at++) {
		kernel[at] = (int8_t)test_random(seed);
	}
	for (size_t output = 0; output < count; output++) {
		bias[output] = (int32_t)test_between(seed, -20000, 60000);
		/* Sums over many places of chance differ little from picture to picture, and fine
		 * scores still tell them apart.
		 */
		multiplier[output] = (int32_t)test_between(seed, 1 << 21, 1 << 23) *
				     (stage->layer.kind == DOODLE_DENSE ? 32 : 1);
		kept[output] = test_between(seed, 1 << 29, (int64_t)1 << 31);
		shift[output] = 31;
	}
	return blob_write(blob, doodle_stage_lacking(stage), count, bias, multiplier, shift,
			  adds ? kept : NULL, kernel, weights);
}

static bool blob_of_chance(struct blob *blob, uint64_t *seed, const struct doodle_net *net)
{
	blob->used = 0;
	for (size_t at = 0; at < net->count; at++) {
		if (net->stages[at].layer.kind != DOODLE_MEAN &&
		    !blob_chance(blob, seed, &net->stages[at])) {
			return false;
		}
	}
	return blob->used == net->weight_bytes;
}

struct memory {
	struct doodle_net_buffers buffers;
	void *blocks[DOODLE_NET_BUFFERS + 2];
};

static void give(struct memory *memory)
{
	for (size_t at = 0; at < COUNT(memory->blocks); at++) {
		free(memory->blocks[at]);
	}
}

/*
 * `bytes` bytes at a multiple of 16 that end where their block ends, so that the checked build
 * finds a read or a write past them. A machine whose malloc aligns to less than 16 gets a longer
 * block, and the end is then not exact. `fill` stands for what an earlier run left there.
 */
static void *block_of(void **block, size_t bytes, int fill)
{
	const size_t slack = _Alignof(max_align_t) < 16 ? 16 - _Alignof(max_align_t) : 0;
	size_t skip;

	*block = malloc(bytes + slack);
	if (*block == NULL) {
		return NULL;
	}
	skip = (16 - (uintptr_t)*block % 16) % 16;
	if (skip > slack) {
		return NULL;
	}
	return memset((uint8_t *)*block + skip, fill, bytes);
}

/* Memory of the planned sizes and no more. */
static bool take(const struct doodle_net *net, struct memory *memory, int fill)
{
	struct doodle_net_buffers *buffers = &memory->buffers;
	bool whole = true;

	memset(memory, 0, sizeof(*memory));
	for (size_t at = 0; at < DOODLE_NET_BUFFERS; at++) {
		buffers->values[at] = block_of(&memory->blocks[at], net->widest, fill);
		whole = whole && buffers->values[at] != NULL;
	}
	buffers->kernel = block_of(&memory->blocks[DOODLE_NET_BUFFERS], net->largest_kernel, fill);
	whole = whole && buffers->kernel != NULL;
	/* A network without a mean has no sums, and a read of them must fail. */
	if (net->pooled != 0) {
		buffers->sums = block_of(&memory->blocks[DOODLE_NET_BUFFERS + 1],
					 net->pooled * sizeof(uint32_t), fill);
		whole = whole && buffers->sums != NULL;
	}
	if (!whole) {
		give(memory);
	}
	return whole;
}

/* The weights of exactly the planned size, for the same reason as the buffers. */
static uint8_t *weights_of(const struct doodle_net *net, const uint8_t *bytes)
{
	uint8_t *weights = malloc(net->weight_bytes);

	if (weights != NULL) {
		memcpy(weights, bytes, net->weight_bytes);
	}
	return weights;
}

static bool scores_of(const struct doodle_net *net, const uint8_t *bytes, const uint8_t *input,
		      int32_t *scores)
{
	struct memory memory;
	uint8_t *weights = weights_of(net, bytes);
	bool ready = weights != NULL && take(net, &memory, 0x55);

	if (ready) {
		doodle_net_infer(net, weights, input, &memory.buffers, scores);
		give(&memory);
	}
	free(weights);
	return ready;
}

static const char *said(const char *text)
{
	return text == NULL ? "" : text;
}

static const char *refusal(uint16_t side, const struct doodle_layer *layers, size_t count)
{
	struct doodle_net net;

	return said(doodle_net_plan(&net, side, layers, count));
}

/* The value buffers that the layers use, as the engine of the trainer counts them. */
static size_t buffers_used(const struct doodle_net *net)
{
	size_t most = 1;

	for (size_t at = 0; at < net->count; at++) {
		const struct doodle_stage *stage = &net->stages[at];

		most = stage->source + 1 > most ? stage->source + 1 : most;
		most = stage->target + 1 > most ? stage->target + 1 : most;
		most = stage->kept + 1 > most ? stage->kept + 1 : most;
	}
	return most;
}

#define CHECK_SCORES(net, blob, input, ...)                                                        \
	do {                                                                                       \
		const int32_t test_wanted[] = {__VA_ARGS__};                                       \
		int32_t test_found[COUNT(test_wanted)];                                            \
		CHECK_EQUAL(COUNT(test_wanted), (net)->outputs);                                   \
		CHECK(scores_of((net), (blob)->bytes, (input), test_found));                       \
		for (size_t test_score = 0; test_score < COUNT(test_wanted); test_score++) {       \
			CHECK_EQUAL(test_wanted[test_score], test_found[test_score]);              \
		}                                                                                  \
	} while (0)

static void plan_of_small_network(void)
{
	static const struct doodle_layer layers[] = {CONV(4),  DOWN(6), BLOCK(6),
						     BLOCK(6), MEAN,    DENSE(5)};
	static const struct doodle_layer short_layers[] = {CONV(4), MEAN, DENSE(5)};
	static const struct doodle_layer scores_alone[] = {DENSE(3)};
	struct doodle_net net;

	CHECK_TEXT("", said(doodle_net_plan(&net, 8, layers, COUNT(layers))));
	CHECK_EQUAL(8, net.side);
	CHECK_EQUAL(8, net.count);
	CHECK_EQUAL(64, net.inputs);
	CHECK_EQUAL(5, net.outputs);
	/* 4 * (9 + 9), 6 * (9 + 36), two layers of 6 * (9 + 54), two of 6 * (17 + 54), and
	 * 5 * (9 + 6).
	 */
	CHECK_EQUAL(72 + 270 + 2 * 378 + 2 * 426 + 75, net.weight_bytes);
	CHECK_EQUAL(4 + 6 + 4 * 6 + 1 + 1, net.steps);
	CHECK_EQUAL(64 * 36 + 16 * 216 + 4 * 16 * 324 + 30, net.products);
	CHECK_EQUAL(3, buffers_used(&net));
	CHECK_EQUAL(10 * 10 * 4, net.widest);
	CHECK_EQUAL(9 * 6, net.largest_kernel);
	CHECK_EQUAL(6, net.pooled);

	CHECK_TEXT("", said(doodle_net_plan(&net, 8, short_layers, COUNT(short_layers))));
	CHECK_EQUAL(2, buffers_used(&net));
	CHECK_EQUAL(9, net.largest_kernel);
	CHECK_EQUAL(4, net.pooled);

	CHECK_TEXT("", said(doodle_net_plan(&net, 2, scores_alone, COUNT(scores_alone))));
	CHECK_EQUAL(4, net.inputs);
	CHECK_EQUAL(3, net.outputs);
	CHECK_EQUAL(3 * (9 + 4), net.weight_bytes);
	CHECK_EQUAL(1, net.steps);
	CHECK_EQUAL(3 * 4, net.products);
	CHECK_EQUAL(4 * 4, net.widest);
	CHECK_EQUAL(1, net.largest_kernel);
	CHECK_EQUAL(0, net.pooled);
	CHECK_EQUAL(1, net.stages[0].out_side);
}

static void plan_places_each_layer(void)
{
	static const struct doodle_layer layers[] = {CONV(4),  DOWN(6), BLOCK(6),
						     BLOCK(6), MEAN,    DENSE(5)};
	static const size_t offsets[] = {0, 72, 342, 720, 1146, 1524, 1950, 1950};
	static const size_t sides[] = {8, 8, 4, 4, 4, 4, 4, 1};
	static const size_t channels[] = {1, 4, 6, 6, 6, 6, 6, 6};
	static const size_t sources[] = {0, 1, 0, 1, 2, 0, 1, 0};
	/* A layer writes neither its own input nor an input that is still kept. */
	static const size_t targets[] = {1, 0, 1, 2, 0, 1};
	static const size_t steps[] = {4, 6, 6, 6, 6, 6, 1, 1};
	struct doodle_net net;

	CHECK_TEXT("", said(doodle_net_plan(&net, 8, layers, COUNT(layers))));
	for (size_t at = 0; at < net.count; at++) {
		CHECK_EQUAL(offsets[at], net.stages[at].offset);
		CHECK_EQUAL(sides[at], net.stages[at].side);
		CHECK_EQUAL(channels[at], net.stages[at].channels);
		CHECK_EQUAL(sources[at], net.stages[at].source);
		CHECK_EQUAL(steps[at], net.stages[at].steps);
		CHECK_EQUAL(at != 7, net.stages[at].ringed);
		CHECK_EQUAL(at != 7 ? 128 : 0, doodle_stage_lacking(&net.stages[at]));
	}
	for (size_t at = 0; at < COUNT(targets); at++) {
		CHECK_EQUAL(targets[at], net.stages[at].target);
	}
	CHECK_EQUAL(0, net.stages[3].kept);
	CHECK_EQUAL(2, net.stages[5].kept);

	CHECK_EQUAL(4, net.stages[1].out_side);
	CHECK_EQUAL(6, net.stages[1].out_channels);
	CHECK_EQUAL(36, doodle_stage_fan(&net.stages[1]));
	CHECK_EQUAL(54, doodle_stage_terms(&net.stages[1]));
	CHECK_EQUAL(270, doodle_stage_bytes(&net.stages[1]));
	CHECK_EQUAL(6 * 6 * 6, doodle_stage_held(&net.stages[1]));

	CHECK_EQUAL(54, doodle_stage_fan(&net.stages[3]));
	CHECK_EQUAL(6 * 17, doodle_stage_terms(&net.stages[3]));
	CHECK_EQUAL(426, doodle_stage_bytes(&net.stages[3]));

	CHECK_EQUAL(1, net.stages[6].out_side);
	CHECK_EQUAL(6, net.stages[6].out_channels);
	CHECK_EQUAL(0, doodle_stage_fan(&net.stages[6]));
	CHECK_EQUAL(0, doodle_stage_bytes(&net.stages[6]));
	CHECK_EQUAL(0, doodle_stage_held(&net.stages[6]));

	CHECK_EQUAL(5, net.stages[7].out_channels);
	CHECK_EQUAL(6, doodle_stage_fan(&net.stages[7]));
	CHECK_EQUAL(45, doodle_stage_terms(&net.stages[7]));
	CHECK_EQUAL(75, doodle_stage_bytes(&net.stages[7]));
	CHECK_EQUAL(0, doodle_stage_held(&net.stages[7]));
}

static void plan_refuses_wrong_layers(void)
{
	static const struct doodle_layer kept_twice[] = {KEEP(2), KEEP(2), DENSE(3)};
	static const struct doodle_layer after_mean[] = {CONV(2), MEAN, CONV(2), DENSE(3)};
	static const struct doodle_layer no_step[] = {{.kind = DOODLE_CONV, .channels = 2},
						      DENSE(3)};
	static const struct doodle_layer long_step[] = {
		{.kind = DOODLE_CONV, .channels = 2, .step = 3}, DENSE(3)};
	static const struct doodle_layer odd_side[] = {DOWN(2), DOWN(2), DENSE(3)};
	static const struct doodle_layer nothing_kept[] = {CONV(2), ADD(2), DENSE(3)};
	/* The kept input of the first layer has one channel. */
	static const struct doodle_layer other_channels[] = {KEEP(2), ADD(2), DENSE(3)};
	static const struct doodle_layer other_side[] = {
		{.kind = DOODLE_CONV, .channels = 1, .step = 2, .keep = true}, ADD(1), DENSE(3)};
	static const struct doodle_layer adds_in_step[] = {
		CONV(2),
		KEEP(2),
		{.kind = DOODLE_CONV, .channels = 2, .step = 2, .add = true},
		DENSE(3),
	};
	static const struct doodle_layer two_means[] = {CONV(2), MEAN, MEAN, DENSE(3)};
	static const struct doodle_layer dense_first[] = {DENSE(3), CONV(2)};
	static const struct doodle_layer two_denses[] = {DENSE(3), DENSE(3)};
	static const struct doodle_layer no_dense[] = {CONV(2), MEAN};
	static const struct doodle_layer never_added[] = {KEEP(2), CONV(2), DENSE(3)};

	CHECK_TEXT(FILE_NAME
		   "one input is kept already. Add it before the next layer keeps its input",
		   refusal(8, kept_twice, COUNT(kept_twice)));
	CHECK_TEXT(FILE_NAME "a convolution reads places, and the mean leaves none. Put the mean "
			     "after the last convolution",
		   refusal(8, after_mean, COUNT(after_mean)));
	CHECK_TEXT(FILE_NAME "a convolution moves by 1 or 2 places. Set step to 1 or 2",
		   refusal(8, no_step, COUNT(no_step)));
	CHECK_TEXT(FILE_NAME "a convolution moves by 1 or 2 places. Set step to 1 or 2",
		   refusal(8, long_step, COUNT(long_step)));
	CHECK_TEXT(FILE_NAME "a step of 2 needs an even side. Halve the side fewer times",
		   refusal(6, odd_side, COUNT(odd_side)));
	CHECK_TEXT(FILE_NAME "nothing is kept for this layer to add. Set keep in the layer whose "
			     "input it adds",
		   refusal(8, nothing_kept, COUNT(nothing_kept)));
	CHECK_TEXT(FILE_NAME "a layer adds values of its own side and channel count. Keep an input "
			     "of that shape",
		   refusal(8, other_channels, COUNT(other_channels)));
	CHECK_TEXT(FILE_NAME "a layer adds values of its own side and channel count. Keep an input "
			     "of that shape",
		   refusal(8, other_side, COUNT(other_side)));
	CHECK_TEXT(FILE_NAME "a layer adds values of its own side and channel count. Keep an input "
			     "of that shape",
		   refusal(8, adds_in_step, COUNT(adds_in_step)));
	CHECK_TEXT(FILE_NAME "the mean is taken once. Remove the second mean",
		   refusal(8, two_means, COUNT(two_means)));
	CHECK_TEXT(FILE_NAME "the dense layer gives the scores. Make it the last layer",
		   refusal(8, dense_first, COUNT(dense_first)));
	CHECK_TEXT(FILE_NAME "the dense layer gives the scores. Make it the last layer",
		   refusal(8, two_denses, COUNT(two_denses)));
	CHECK_TEXT(FILE_NAME
		   "the last layer gives the scores. End the list of layers with a dense layer",
		   refusal(8, no_dense, COUNT(no_dense)));
	CHECK_TEXT(FILE_NAME
		   "the last layer gives the scores. End the list of layers with a dense layer",
		   refusal(8, no_dense, 0));
	CHECK_TEXT(FILE_NAME "a kept input is never added. Set add in a later layer or remove keep",
		   refusal(8, never_added, COUNT(never_added)));
}

static void plan_refuses_mean_of_too_many_values(void)
{
	/* 4 * 4 * 255 * 127 * 2072 is the last product below 2^30. */
	static const struct doodle_layer most[] = {CONV(2072), MEAN, DENSE(3)};
	static const struct doodle_layer more[] = {CONV(2073), MEAN, DENSE(3)};
	/* This product needs 63 bits, and a size of the board has 32. */
	static const struct doodle_layer huge[] = {CONV(65535), MEAN, DENSE(3)};
	const char *text = FILE_NAME "the mean takes more values than the sums of the scores hold. "
				     "Halve the side more times before the mean";

	CHECK_TEXT("", refusal(4, most, COUNT(most)));
	CHECK_TEXT(text, refusal(4, more, COUNT(more)));
	CHECK_TEXT(text, refusal(65535, huge, COUNT(huge)));
}

static void plan_refuses_more_than_it_holds(void)
{
	static struct doodle_layer layers[DOODLE_NET_MOST_LAYERS + 1];
	static const struct doodle_layer most_scores[] = {DENSE(DOODLE_NET_MOST_OUTPUTS)};
	static const struct doodle_layer more_scores[] = {DENSE(DOODLE_NET_MOST_OUTPUTS + 1)};
	static const struct doodle_layer no_channels[] = {CONV(2), CONV(0), DENSE(3)};
	const struct doodle_layer plain = CONV(1);
	const struct doodle_layer last = DENSE(2);
	struct doodle_net net;

	for (size_t at = 0; at < DOODLE_NET_MOST_LAYERS; at++) {
		layers[at] = plain;
	}
	layers[DOODLE_NET_MOST_LAYERS] = last;
	CHECK_TEXT(FILE_NAME "the list has more layers than a network holds. Raise "
			     "DOODLE_NET_MOST_LAYERS in src/doodle/net.h",
		   said(doodle_net_plan(&net, 2, layers, DOODLE_NET_MOST_LAYERS + 1)));
	/* Nothing runs a network that was refused. */
	CHECK_EQUAL(0, net.count);
	layers[DOODLE_NET_MOST_LAYERS - 1] = last;
	CHECK_TEXT("", said(doodle_net_plan(&net, 2, layers, DOODLE_NET_MOST_LAYERS)));
	CHECK_EQUAL(DOODLE_NET_MOST_LAYERS, net.count);

	CHECK_TEXT("", said(doodle_net_plan(&net, 2, most_scores, 1)));
	CHECK_EQUAL(DOODLE_NET_MOST_OUTPUTS, net.outputs);
	CHECK_TEXT(FILE_NAME "the dense layer gives more scores than a network holds. Raise "
			     "DOODLE_NET_MOST_OUTPUTS in src/doodle/net.h",
		   said(doodle_net_plan(&net, 2, more_scores, 1)));
	CHECK_EQUAL(0, net.count);

	/* Such a layer would have no step that ends it. */
	CHECK_TEXT(FILE_NAME
		   "a convolution has no channels. Give each convolution one channel or more",
		   refusal(2, no_channels, COUNT(no_channels)));
}

static void dense_sums_scales_and_rounds(void)
{
	static const struct doodle_layer layers[] = {DENSE(3)};
	const int8_t kernel[] = {1, 2, 3, 4, -1, 0, 2, -3, 0, 0, 0, 1};
	struct doodle_net net;
	struct blob blob = {.used = 0};

	CHECK_TEXT("", said(doodle_net_plan(&net, 2, layers, COUNT(layers))));
	CHECK(blob_add(&blob, 3, (int32_t[]){10, 0, 1}, (int32_t[]){1, 5, 3}, (uint8_t[]){0, 1, 1},
		       kernel, COUNT(kernel)));
	CHECK_EQUAL(net.weight_bytes, blob.used);
	/* 10 + 1 + 4 + 9 + 16 = 40; (-1 + 6 - 12) * 5 = -35, and -17.5 rounds to -17;
	 * (1 + 4) * 3 = 15, and 7.5 rounds to 8.
	 */
	CHECK_SCORES(&net, &blob, ((const uint8_t[]){1, 2, 3, 4}), 40, -17, 8);
}

static void large_multiplier_keeps_precision(void)
{
	static const struct doodle_layer layers[] = {DENSE(2)};
	const int8_t kernel[] = {100, 0};
	struct doodle_net net;
	struct blob blob = {.used = 0};

	CHECK_TEXT("", said(doodle_net_plan(&net, 1, layers, COUNT(layers))));
	CHECK(blob_add(&blob, 2, (int32_t[]){0, -3000}, (int32_t[]){0x40000000, 0x7fffffff},
		       (uint8_t[]){31, 31}, kernel, COUNT(kernel)));
	/* 1000 / 2 = 500; -3000 * (2^31 - 1) / 2^31 = -2999.9999986, which rounds to -3000. */
	CHECK_SCORES(&net, &blob, ((const uint8_t[]){10}), 500, -3000);
}

static void dense_cuts_scores_to_32_bits(void)
{
	static const struct doodle_layer layers[] = {DENSE(2)};
	const int8_t kernel[] = {0, 0};
	struct doodle_net net;
	struct blob blob = {.used = 0};

	CHECK_TEXT("", said(doodle_net_plan(&net, 1, layers, COUNT(layers))));
	CHECK(blob_add(&blob, 2, (int32_t[]){INT32_MAX, INT32_MIN},
		       (int32_t[]){INT32_MAX, INT32_MAX}, (uint8_t[]){0, 0}, kernel,
		       COUNT(kernel)));
	CHECK_SCORES(&net, &blob, ((const uint8_t[]){10}), INT32_MAX, INT32_MIN);
}

static void dense_sum_past_32_bits_wraps(void)
{
	static const struct doodle_layer layers[] = {CONV(32), DENSE(1)};
	static uint8_t bytes[32 * (9 + 9) + 9 + 64 * 64 * 32];
	static int8_t heavy[64 * 64 * 32];
	static const uint8_t blank[64 * 64];
	const int8_t none[32 * 9] = {0};
	const uint8_t shifts[32] = {0};
	int32_t full[32];
	int32_t ones[32];
	int32_t score;
	struct doodle_net net;
	size_t used;

	for (size_t at = 0; at < 32; at++) {
		full[at] = 255;
		ones[at] = 1;
	}
	memset(heavy, 127, sizeof(heavy));
	CHECK_TEXT("", said(doodle_net_plan(&net, 64, layers, COUNT(layers))));
	CHECK_EQUAL(sizeof(bytes), net.weight_bytes);
	used = doodle_net_write_layer(bytes, 128, 32, full, ones, shifts, NULL, none, sizeof(none));
	CHECK_EQUAL(32 * (9 + 9), used);
	CHECK_EQUAL(sizeof(bytes) - used,
		    doodle_net_write_layer(bytes + used, 128, 1, (int32_t[]){0}, (int32_t[]){1},
					   (uint8_t[]){0}, NULL, heavy, sizeof(heavy)));
	CHECK(scores_of(&net, bytes, blank, &score));
	/* Each of the 131072 values is 255 and each weight is 127: 4244766720, which is
	 * 2^32 - 50200576. The engine of the trainer wraps the sum, so this one does too.
	 */
	CHECK_EQUAL(-50200576, score);
}

static void convolution_reads_zeros_outside(void)
{
	static const struct doodle_layer layers[] = {CONV(1), DENSE(9)};
	const int8_t kernel[] = {1, 0, -1, 2, 0, -2, 1, 0, -1};
	struct doodle_net net;
	struct blob blob = {.used = 0};

	CHECK_TEXT("", said(doodle_net_plan(&net, 3, layers, COUNT(layers))));
	CHECK(blob_add(&blob, 1, (int32_t[]){30}, (int32_t[]){1}, (uint8_t[]){0}, kernel,
		       COUNT(kernel)));
	CHECK(blob_pass(&blob, 9));
	CHECK_EQUAL(net.weight_bytes, blob.used);
	/* Each value is 30 plus the left neighbours minus the right neighbours, with the middle
	 * row counted twice.
	 */
	CHECK_SCORES(&net, &blob, ((const uint8_t[]){1, 2, 3, 4, 5, 6, 7, 8, 9}), 21, 24, 39, 10,
		     22, 50, 9, 24, 51);
}

static bool two_convolutions(struct doodle_net *net, struct blob *blob)
{
	static const struct doodle_layer layers[] = {CONV(2), CONV(2), DENSE(8)};
	/* Channel 0 copies the picture and channel 1 doubles it. */
	const int8_t first[] = {0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 2, 0, 0, 0, 0};
	/* Channel 0 reads channel 1 of the left neighbour. Channel 1 is 5 minus twice channel 0 of
	 * the same place.
	 */
	int8_t second[2 * 9 * 2] = {0};

	second[(0 * 9 + 1 * 3 + 0) * 2 + 1] = 1;
	second[(1 * 9 + 1 * 3 + 1) * 2 + 0] = -2;
	blob->used = 0;
	return doodle_net_plan(net, 2, layers, COUNT(layers)) == NULL &&
	       blob_add(blob, 2, (int32_t[]){0, 0}, (int32_t[]){1, 1}, (uint8_t[]){0, 0}, first,
			COUNT(first)) &&
	       blob_add(blob, 2, (int32_t[]){0, 5}, (int32_t[]){1, 1}, (uint8_t[]){0, 0}, second,
			COUNT(second)) &&
	       blob_pass(blob, 8) && blob->used == net->weight_bytes;
}

static void convolution_cuts_and_orders_channels(void)
{
	struct doodle_net net;
	struct blob blob;

	CHECK(two_convolutions(&net, &blob));
	CHECK_SCORES(&net, &blob, ((const uint8_t[]){1, 2, 3, 4}), 0, 3, 2, 1, 0, 0, 6, 0);
	/* 200 doubled is cut to 255 in channel 1 of the first layer, and its right neighbour reads
	 * it.
	 */
	CHECK_SCORES(&net, &blob, ((const uint8_t[]){200, 1, 3, 4}), 0, 0, 255, 3, 0, 0, 6, 0);
}

static void channel_has_its_own_scale(void)
{
	static const struct doodle_layer layers[] = {CONV(2), DENSE(8)};
	/* Both channels copy the picture. */
	const int8_t kernel[] = {0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0};
	struct doodle_net net;
	struct blob blob = {.used = 0};

	CHECK_TEXT("", said(doodle_net_plan(&net, 2, layers, COUNT(layers))));
	CHECK(blob_add(&blob, 2, (int32_t[]){0, 10}, (int32_t[]){1, 3}, (uint8_t[]){0, 1}, kernel,
		       COUNT(kernel)));
	CHECK(blob_pass(&blob, 8));
	/* Channel 1 is one and a half times the picture plus 10, rounded half up. */
	CHECK_SCORES(&net, &blob, ((const uint8_t[]){1, 2, 3, 4}), 1, 17, 2, 18, 3, 20, 4, 21);
}

static void step_of_two_reads_every_second_place(void)
{
	static const struct doodle_layer layers[] = {DOWN(1), DENSE(4)};
	const int8_t kernel[] = {1, 1, 1, 1, 1, 1, 1, 1, 1};
	const uint8_t input[16] = {1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16};
	struct doodle_net net;
	struct blob blob = {.used = 0};

	CHECK_TEXT("", said(doodle_net_plan(&net, 4, layers, COUNT(layers))));
	CHECK(blob_add(&blob, 1, (int32_t[]){0}, (int32_t[]){1}, (uint8_t[]){0}, kernel,
		       COUNT(kernel)));
	CHECK(blob_pass(&blob, 4));
	/* The sums of the 3 x 3 places around the places (0, 0), (0, 2), (2, 0) and (2, 2). */
	CHECK_SCORES(&net, &blob, input, 1 + 2 + 5 + 6, 2 + 3 + 4 + 6 + 7 + 8,
		     5 + 6 + 9 + 10 + 13 + 14, 6 + 7 + 8 + 10 + 11 + 12 + 14 + 15 + 16);
}

static void layer_adds_kept_input(void)
{
	static const struct doodle_layer layers[] = {CONV(1), BLOCK(1), DENSE(4)};
	const int8_t middle[] = {0, 0, 0, 0, 1, 0, 0, 0, 0};
	const int8_t fourfold[] = {0, 0, 0, 0, 4, 0, 0, 0, 0};
	struct doodle_net net;
	struct blob blob = {.used = 0};

	CHECK_TEXT("", said(doodle_net_plan(&net, 2, layers, COUNT(layers))));
	/* The first layer copies the picture, and its output v is kept. The second triples it. */
	CHECK(blob_add(&blob, 1, (int32_t[]){0}, (int32_t[]){1}, (uint8_t[]){0}, middle,
		       COUNT(middle)));
	CHECK(blob_add(&blob, 1, (int32_t[]){0}, (int32_t[]){3}, (uint8_t[]){0}, middle,
		       COUNT(middle)));
	/* (4 * 3 v - 98 + 6 v) / 4 = 4.5 v - 24.5, rounded half up and cut at 0 and 255. */
	CHECK(blob_write(&blob, -DOODLE_NET_ZERO, 1, (int32_t[]){-98}, (int32_t[]){1},
			 (uint8_t[]){2}, (int64_t[]){6}, fourfold, COUNT(fourfold)));
	CHECK(blob_pass(&blob, 4));
	CHECK_EQUAL(net.weight_bytes, blob.used);
	CHECK_SCORES(&net, &blob, ((const uint8_t[]){5, 10, 20, 70}), 0, 21, 66, 255);
}

static void mean_hands_whole_sums_to_scores(void)
{
	static const struct doodle_layer layers[] = {CONV(2), MEAN, DENSE(2)};
	const int8_t kernel[] = {0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 2, 0, 0, 0, 0};
	const int8_t scores[] = {3, 1, 0, 1};
	struct doodle_net net;
	struct blob blob = {.used = 0};

	CHECK_TEXT("", said(doodle_net_plan(&net, 2, layers, COUNT(layers))));
	CHECK(blob_add(&blob, 2, (int32_t[]){0, 0}, (int32_t[]){1, 1}, (uint8_t[]){0, 0}, kernel,
		       COUNT(kernel)));
	/* Three times the first sum plus the second, and the second sum alone with 7 added. */
	CHECK(blob_write(&blob, 0, 2, (int32_t[]){0, 7}, (int32_t[]){1, 1}, (uint8_t[]){0, 0}, NULL,
			 scores, COUNT(scores)));
	CHECK_EQUAL(net.weight_bytes, blob.used);
	/* 7 + 2 + 3 + 6 = 18, and the doubled values give 36: 3 * 18 + 36 = 90 and 36 + 7 = 43. */
	CHECK_SCORES(&net, &blob, ((const uint8_t[]){7, 2, 3, 6}), 90, 43);
	/* 250 + 251 + 252 + 253 = 1006, and each doubled value is cut to 255. */
	CHECK_SCORES(&net, &blob, ((const uint8_t[]){250, 251, 252, 253}), 3 * 1006 + 1020, 1027);
}

static void steps_give_scores_of_one_call(void)
{
	static const int32_t wanted[8] = {0, 3, 2, 1, 0, 0, 6, 0};
	const uint8_t input[] = {1, 2, 3, 4};
	struct doodle_net net;
	struct blob blob;
	struct memory memory;
	struct doodle_net_run run = {0};
	int32_t result[8];
	size_t count = 1;

	CHECK(two_convolutions(&net, &blob));
	CHECK(take(&net, &memory, 0x55));
	while (!doodle_net_step(&net, &run, blob.bytes, input, &memory.buffers, result)) {
		count += 1;
	}
	give(&memory);
	CHECK_EQUAL(5, net.steps);
	CHECK_EQUAL(net.steps, count);
	for (size_t at = 0; at < 8; at++) {
		CHECK_EQUAL(wanted[at], result[at]);
	}
}

static void step_makes_one_channel(void)
{
	/* The stage and the part after each call, and the last call leaves them alone. */
	static const size_t places[5][2] = {{0, 1}, {1, 0}, {1, 1}, {2, 0}, {2, 0}};
	/* Where the four places of channel 0 lie in a tensor of side 2 with two channels. */
	static const size_t cells[4] = {10, 12, 18, 20};
	const uint8_t input[] = {1, 2, 3, 4};
	struct doodle_net net;
	struct blob blob;
	struct memory memory;
	struct doodle_net_run run = {0};
	int32_t result[8];
	int8_t first[4][2];
	size_t right = 0;

	CHECK(two_convolutions(&net, &blob));
	CHECK(take(&net, &memory, 0x55));
	for (size_t call = 0; call < 5; call++) {
		bool done = doodle_net_step(&net, &run, blob.bytes, input, &memory.buffers, result);

		if (call == 0) {
			for (size_t at = 0; at < 4; at++) {
				first[at][0] = memory.buffers.values[1][cells[at]];
				first[at][1] = memory.buffers.values[1][cells[at] + 1];
			}
		}
		if (right == call && done == (call == 4) && run.stage == places[call][0] &&
		    run.part == places[call][1]) {
			right += 1;
		}
	}
	give(&memory);
	CHECK_EQUAL(5, right);
	/* The first call copied the picture into channel 0 and left channel 1 at zero. */
	for (size_t at = 0; at < 4; at++) {
		CHECK_EQUAL(input[at] + DOODLE_NET_ZERO, first[at][0]);
		CHECK_EQUAL(DOODLE_NET_ZERO, first[at][1]);
	}
}

static void run_reads_nothing_left_in_buffers(void)
{
	static const struct doodle_layer layers[] = {CONV(3), DOWN(4), BLOCK(4), BLOCK(4),
						     DOWN(5), MEAN,    DENSE(6)};
	struct doodle_net net;
	struct blob blob;
	struct memory first;
	struct memory second;
	uint8_t *weights;
	uint8_t picture[64];
	int32_t a[6];
	int32_t b[6];
	int32_t least[6];
	int32_t most[6];
	uint64_t seed = 3;
	bool same = true;

	CHECK_TEXT("", said(doodle_net_plan(&net, 8, layers, COUNT(layers))));
	CHECK(blob_of_chance(&blob, &seed, &net));
	weights = weights_of(&net, blob.bytes);
	CHECK(weights != NULL);
	CHECK(take(&net, &first, 0x11));
	CHECK(take(&net, &second, 0xee));
	for (size_t at = 0; at < 6; at++) {
		least[at] = INT32_MAX;
		most[at] = INT32_MIN;
	}
	for (int round = 0; round < 40; round++) {
		for (size_t at = 0; at < sizeof(picture); at++) {
			picture[at] = (uint8_t)test_random(&seed);
		}
		doodle_net_infer(&net, weights, picture, &first.buffers, a);
		doodle_net_infer(&net, weights, picture, &second.buffers, b);
		for (size_t at = 0; at < 6; at++) {
			same = same && a[at] == b[at];
			least[at] = a[at] < least[at] ? a[at] : least[at];
			most[at] = a[at] > most[at] ? a[at] : most[at];
		}
	}
	give(&first);
	give(&second);
	free(weights);
	CHECK(same);
	/* Scores that hardly change would hide a wrong cell. */
	for (size_t at = 0; at < 6; at++) {
		CHECK(most[at] - least[at] > 100);
	}
}

static bool scores_of_chance(const struct doodle_net *net, uint64_t seed, int32_t *scores)
{
	struct blob blob;
	uint8_t picture[64];

	if (net->inputs > sizeof(picture) || !blob_of_chance(&blob, &seed, net)) {
		return false;
	}
	for (size_t at = 0; at < net->inputs; at++) {
		picture[at] = (uint8_t)test_random(&seed);
	}
	return scores_of(net, blob.bytes, picture, scores);
}

static void chance_gives_scores_of_the_trainer(void)
{
	static const struct doodle_layer pooled_layers[] = {CONV(3), DOWN(4), BLOCK(4), BLOCK(4),
							    DOWN(5), MEAN,    DENSE(6)};
	static const struct doodle_layer ringed_layers[] = {CONV(2), DOWN(3), BLOCK(3), DENSE(4)};
	/*
	 * The trained weights are made for the engine of the trainer, which is another program
	 * than this one. These are its scores for the weights and the picture that
	 * `scores_of_chance` makes from the seeds 1, 2 and 3.
	 */
	static const int32_t pooled[3][6] = {
		{4503, 2610, 3061, 454, 2535, 5782},
		{5, 381, 5114, 490, 9301, -1186},
		{-6804, 7884, 6550, 2607, -1879, 3737},
	};
	static const int32_t ringed[3][4] = {
		{-628, 2446, -857, 10625},
		{2388, -1392, 2274, -885},
		{340, -129, 1263, 360},
	};
	struct doodle_net net;
	int32_t scores[6];

	CHECK_TEXT("", said(doodle_net_plan(&net, 8, pooled_layers, COUNT(pooled_layers))));
	for (size_t seed = 1; seed <= 3; seed++) {
		CHECK(scores_of_chance(&net, seed, scores));
		for (size_t at = 0; at < 6; at++) {
			CHECK_EQUAL(pooled[seed - 1][at], scores[at]);
		}
	}
	CHECK_TEXT("", said(doodle_net_plan(&net, 6, ringed_layers, COUNT(ringed_layers))));
	for (size_t seed = 1; seed <= 3; seed++) {
		CHECK(scores_of_chance(&net, seed, scores));
		for (size_t at = 0; at < 4; at++) {
			CHECK_EQUAL(ringed[seed - 1][at], scores[at]);
		}
	}
}

static void layer_out_of_range_is_refused(void)
{
	const int8_t kernel[9] = {1, 0, 0, 0, 0, 0, 0, 0, 0};
	const int8_t negative[9] = {-1, 0, 0, 0, 0, 0, 0, 0, 0};
	uint8_t out[64];

	CHECK_EQUAL(0, doodle_net_write_layer(out, 128, 1, (int32_t[]){INT32_MAX}, (int32_t[]){1},
					      (uint8_t[]){0}, NULL, kernel, 9));
	CHECK_EQUAL(18, doodle_net_write_layer(out, 0, 1, (int32_t[]){INT32_MAX}, (int32_t[]){1},
					       (uint8_t[]){0}, NULL, kernel, 9));
	CHECK_EQUAL(0, doodle_net_write_layer(out, 128, 1, (int32_t[]){0}, (int32_t[]){1},
					      (uint8_t[]){63}, NULL, kernel, 9));
	CHECK_EQUAL(0, doodle_net_write_layer(out, 128, 1, (int32_t[]){0}, (int32_t[]){1},
					      (uint8_t[]){0}, (int64_t[]){(int64_t)1 << 52}, kernel,
					      9));
	CHECK_EQUAL(26, doodle_net_write_layer(out, 128, 1, (int32_t[]){0}, (int32_t[]){1},
					       (uint8_t[]){0}, (int64_t[]){(int64_t)1 << 51},
					       kernel, 9));

	CHECK_EQUAL(0, doodle_net_write_layer(out, 128, 1, (int32_t[]){INT32_MIN}, (int32_t[]){1},
					      (uint8_t[]){0}, NULL, negative, 9));
	CHECK_EQUAL(18, doodle_net_write_layer(out, 128, 1, (int32_t[]){INT32_MIN + 128},
					       (int32_t[]){1}, (uint8_t[]){62}, NULL, negative, 9));
	CHECK_EQUAL(0, doodle_net_write_layer(out, 128, 1, (int32_t[]){0}, (int32_t[]){1},
					      (uint8_t[]){0}, (int64_t[]){-1}, kernel, 9));
	CHECK_EQUAL(0, doodle_net_write_layer(out, 128, 0, NULL, NULL, NULL, NULL, kernel, 9));
}

static void layer_has_order_of_file(void)
{
	/* The first start is its bias, since its weights add up to zero. The second is
	 * -642 + 128 * (2 + 3) = -2.
	 */
	const int8_t kernel[] = {1, -1, 2, 3};
	static const uint8_t wanted[] = {
		0x04, 0x03, 0x02, 0x01, 0xfe, 0xff, 0xff, 0xff, 0x0d, 0x0c, 0x0b, 0x0a, 0xff,
		0xff, 0xff, 0xff, 0x03, 0x07, 0x07, 0x06, 0x05, 0x04, 0x03, 0x02, 0x01, 0x00,
		0x05, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x01, 0xff, 0x02, 0x03,
	};
	uint8_t out[sizeof(wanted)];

	CHECK_EQUAL(sizeof(wanted),
		    doodle_net_write_layer(out, 128, 2, (int32_t[]){0x01020304, -642},
					   (int32_t[]){0x0a0b0c0d, -1}, (uint8_t[]){3, 7},
					   (int64_t[]){0x0001020304050607, 5}, kernel, 4));
	CHECK_BYTES(wanted, out, sizeof(wanted));
}

int main(void)
{
	RUN(plan_of_small_network, "the plan of a small network has the sizes worked out by hand");
	RUN(plan_places_each_layer,
	    "the plan gives each layer its place in the weights and its buffers");
	RUN(plan_refuses_wrong_layers,
	    "the plan refuses each wrong list of layers and says how to correct it");
	RUN(plan_refuses_mean_of_too_many_values,
	    "the plan refuses a mean of more values than the sums of the scores hold");
	RUN(plan_refuses_more_than_it_holds,
	    "the plan refuses more layers and more scores than a network holds, and a "
	    "convolution of no channels");
	RUN(dense_sums_scales_and_rounds, "the dense layer sums, scales and rounds half up");
	RUN(large_multiplier_keeps_precision,
	    "a large multiplier with a large shift keeps its precision");
	RUN(dense_cuts_scores_to_32_bits, "the dense layer cuts a score to 32 bits");
	RUN(dense_sum_past_32_bits_wraps, "a sum of the dense layer that passes 32 bits wraps");
	RUN(convolution_reads_zeros_outside, "a convolution reads zeros outside the picture");
	RUN(convolution_cuts_and_orders_channels,
	    "a convolution cuts below zero and above 255, and takes its channels in kernel order");
	RUN(channel_has_its_own_scale,
	    "each channel of a convolution has its own start, multiplier and shift");
	RUN(step_of_two_reads_every_second_place,
	    "a step of two reads every second place, with the ring above and to the left");
	RUN(layer_adds_kept_input,
	    "a layer adds the kept input with its own multiplier before the cut");
	RUN(mean_hands_whole_sums_to_scores,
	    "the mean hands the whole sum of each channel to the scores");
	RUN(steps_give_scores_of_one_call, "the steps add up to the same scores as one call");
	RUN(step_makes_one_channel, "a step makes one channel of a convolution");
	RUN(run_reads_nothing_left_in_buffers,
	    "a run does not read what an earlier run or another network left in the buffers");
	RUN(chance_gives_scores_of_the_trainer,
	    "a network of chance gives the scores of the trainer's engine");
	RUN(layer_out_of_range_is_refused,
	    "a layer that cannot hold a start or a kept multiplier is refused");
	RUN(layer_has_order_of_file,
	    "a written layer has the order of the file, with the lowest byte of a number first");
	return test_result("net");
}
