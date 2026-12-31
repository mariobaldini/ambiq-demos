#include "net.h"

#include "kernels.h"

#include <string.h>

#define FILE_NAME "src/doodle/net.c: "

static bool adds(const struct doodle_stage *stage)
{
	return stage->layer.kind == DOODLE_CONV && stage->layer.add;
}

size_t doodle_stage_fan(const struct doodle_stage *stage)
{
	switch (stage->layer.kind) {
	case DOODLE_CONV:
		return 9 * stage->channels;
	case DOODLE_DENSE:
		return stage->side * stage->side * stage->channels;
	case DOODLE_MEAN:
		break;
	}
	return 0;
}

size_t doodle_stage_terms(const struct doodle_stage *stage)
{
	return stage->out_channels * (adds(stage) ? 17 : 9);
}

size_t doodle_stage_bytes(const struct doodle_stage *stage)
{
	if (stage->layer.kind == DOODLE_MEAN) {
		return 0;
	}
	return doodle_stage_terms(stage) + stage->out_channels * doodle_stage_fan(stage);
}

size_t doodle_stage_held(const struct doodle_stage *stage)
{
	if (stage->layer.kind != DOODLE_CONV) {
		return 0;
	}
	return (stage->out_side + 2) * (stage->out_side + 2) * stage->out_channels;
}

int32_t doodle_stage_lacking(const struct doodle_stage *stage)
{
	return stage->ringed ? -DOODLE_NET_ZERO : 0;
}

struct kept {
	bool held;
	size_t buffer;
	size_t side;
	size_t channels;
};

static const char *place_layers(struct doodle_stage *stages, size_t side,
				const struct doodle_layer *layers, size_t count)
{
	size_t channels = 1;
	size_t offset = 0;
	size_t current = 0;
	struct kept kept = {.held = false};
	bool ringed = true;

	for (size_t index = 0; index < count; index++) {
		const struct doodle_layer *layer = &layers[index];
		struct doodle_stage *stage = &stages[index];
		size_t target = 0;

		if (layer->kind == DOODLE_CONV && layer->keep) {
			if (kept.held) {
				return FILE_NAME "one input is kept already. Add it before the "
						 "next layer keeps its input";
			}
			kept = (struct kept){.held = true,
					     .buffer = current,
					     .side = side,
					     .channels = channels};
		}
		/* The buffer of a kept input stays whole until its layer has added it. */
		while (target == current || (kept.held && target == kept.buffer)) {
			target += 1;
		}
		*stage = (struct doodle_stage){
			.layer = *layer,
			.side = side,
			.channels = channels,
			.out_side = side,
			.out_channels = channels,
			.offset = offset,
			.steps = 1,
			.source = current,
			.target = target,
			.ringed = ringed,
		};
		switch (layer->kind) {
		case DOODLE_CONV:
			if (!ringed) {
				return FILE_NAME "a convolution reads places, and the mean leaves "
						 "none. Put the mean after the last convolution";
			}
			if (layer->step != 1 && layer->step != 2) {
				return FILE_NAME
					"a convolution moves by 1 or 2 places. Set step to 1 or 2";
			}
			if (side % layer->step != 0) {
				return FILE_NAME "a step of 2 needs an even side. Halve the side "
						 "fewer times";
			}
			/* A run would never leave such a layer, since each step makes one channel.
			 */
			if (layer->channels == 0) {
				return FILE_NAME "a convolution has no channels. Give each "
						 "convolution one channel or more";
			}
			stage->out_side = side / layer->step;
			stage->out_channels = layer->channels;
			stage->steps = layer->channels;
			if (layer->add) {
				if (!kept.held) {
					return FILE_NAME
						"nothing is kept for this layer to add. "
						"Set keep in the layer whose input it adds";
				}
				if (layer->step != 1 || kept.side != side ||
				    kept.channels != layer->channels) {
					return FILE_NAME "a layer adds values of its own side and "
							 "channel count. Keep an input of that "
							 "shape";
				}
				stage->kept = kept.buffer;
				kept.held = false;
			}
			break;
		case DOODLE_MEAN:
			if (!ringed) {
				return FILE_NAME "the mean is taken once. Remove the second mean";
			}
			/*
			 * The scores add up one product for each channel, next to a start of up to
			 * 2^30. The product has 64 bits here, since it can pass the 32 bits that a
			 * size has on the board.
			 */
			if ((uint64_t)side * side * 255 * 127 * channels >= (uint64_t)1 << 30) {
				return FILE_NAME "the mean takes more values than the sums of the "
						 "scores hold. Halve the side more times before "
						 "the mean";
			}
			stage->out_side = 1;
			ringed = false;
			break;
		case DOODLE_DENSE:
			if (index != count - 1) {
				return FILE_NAME
					"the dense layer gives the scores. Make it the last layer";
			}
			if (layer->channels > DOODLE_NET_MOST_OUTPUTS) {
				return FILE_NAME "the dense layer gives more scores than a network "
						 "holds. Raise DOODLE_NET_MOST_OUTPUTS in "
						 "src/doodle/net.h";
			}
			stage->out_side = 1;
			stage->out_channels = layer->channels;
			break;
		}
		side = stage->out_side;
		channels = stage->out_channels;
		offset += doodle_stage_bytes(stage);
		if (layer->kind != DOODLE_DENSE) {
			current = stage->target;
		}
	}
	if (count == 0 || layers[count - 1].kind != DOODLE_DENSE) {
		return FILE_NAME "the last layer gives the scores. End the list of layers with a "
				 "dense layer";
	}
	if (kept.held) {
		return FILE_NAME
			"a kept input is never added. Set add in a later layer or remove keep";
	}
	return NULL;
}

const char *doodle_net_plan(struct doodle_net *net, uint16_t side,
			    const struct doodle_layer *layers, size_t count)
{
	const struct doodle_stage *last;
	const char *refusal;

	/* A refused network has no layers, so nothing runs it by mistake. */
	memset(net, 0, sizeof(*net));
	if (count > DOODLE_NET_MOST_LAYERS) {
		return FILE_NAME "the list has more layers than a network holds. Raise "
				 "DOODLE_NET_MOST_LAYERS in src/doodle/net.h";
	}
	refusal = place_layers(net->stages, side, layers, count);
	if (refusal != NULL) {
		return refusal;
	}

	last = &net->stages[count - 1];
	net->side = side;
	net->count = count;
	net->inputs = (size_t)side * side;
	net->outputs = last->out_channels;
	net->weight_bytes = last->offset + doodle_stage_bytes(last);
	net->widest = ((size_t)side + 2) * ((size_t)side + 2);
	net->largest_kernel = 1;
	for (size_t at = 0; at < count; at++) {
		const struct doodle_stage *stage = &net->stages[at];
		const size_t fan = doodle_stage_fan(stage);
		const size_t held = doodle_stage_held(stage);

		net->steps += stage->steps;
		net->products +=
			(uint64_t)stage->out_side * stage->out_side * stage->out_channels * fan;
		if (held > net->widest) {
			net->widest = held;
		}
		if (stage->layer.kind == DOODLE_CONV && fan > net->largest_kernel) {
			net->largest_kernel = fan;
		}
		if (stage->layer.kind == DOODLE_MEAN) {
			net->pooled = stage->channels;
		}
	}
	return NULL;
}

/* The numbers of the weights have their lowest byte first, whatever the machine. */
static uint32_t bits_at(const uint8_t *bytes)
{
	return (uint32_t)bytes[0] | (uint32_t)bytes[1] << 8 | (uint32_t)bytes[2] << 16 |
	       (uint32_t)bytes[3] << 24;
}

/* A cast of a value above INT32_MAX depends on the compiler, and a copy of its bits does not. */
static int32_t signed_of(uint32_t bits)
{
	int32_t number;

	memcpy(&number, &bits, sizeof(number));
	return number;
}

static int32_t number_at(const uint8_t *bytes)
{
	return signed_of(bits_at(bytes));
}

static int64_t wide_number_at(const uint8_t *bytes)
{
	uint64_t bits = (uint64_t)bits_at(bytes + 4) << 32 | bits_at(bytes);
	int64_t number;

	memcpy(&number, &bits, sizeof(number));
	return number;
}

static void put_bits(uint8_t *bytes, uint32_t bits)
{
	for (size_t at = 0; at < 4; at++) {
		bytes[at] = (uint8_t)(bits >> (8 * at));
	}
}

static void load(const struct doodle_net *net, const uint8_t *input, int8_t *cells)
{
	const size_t side = net->side;
	const size_t row = side + 2;

	memset(cells, DOODLE_NET_ZERO, row * row);
	for (size_t y = 0; y < side; y++) {
		for (size_t x = 0; x < side; x++) {
			cells[(y + 1) * row + 1 + x] =
				(int8_t)(input[y * side + x] + DOODLE_NET_ZERO);
		}
	}
}

static void convolve(const struct doodle_stage *stage, const uint8_t *layer,
		     const struct doodle_net_buffers *buffers, size_t output)
{
	const size_t count = stage->out_channels;
	const size_t fan = doodle_stage_fan(stage);
	const size_t row = (stage->out_side + 2) * count;
	const size_t first = row + count + output;
	int8_t *target = buffers->values[stage->target];
	struct doodle_plane plane = {
		.input = buffers->values[stage->source],
		.kernel = buffers->kernel,
		.kept = stage->layer.add ? buffers->values[stage->kept] + first : NULL,
		.output = target + first,
		.channels = (uint32_t)stage->channels,
		.in_stride = (uint32_t)((stage->side + 2) * stage->channels),
		.step = stage->layer.step,
		.side = (uint32_t)stage->out_side,
		.out_step = (uint32_t)count,
		.out_stride = (uint32_t)row,
		.start = number_at(layer + output * 4),
		.multiplier = number_at(layer + (count + output) * 4),
		.shift = layer[count * 8 + output],
		.kept_multiplier =
			stage->layer.add ? wide_number_at(layer + count * 9 + output * 8) : 0,
	};

	/* The ring of this tensor holds what an earlier layer left in the buffer. */
	if (output == 0) {
		memset(target, DOODLE_NET_ZERO, doodle_stage_held(stage));
	}
	memcpy(buffers->kernel, layer + doodle_stage_terms(stage) + output * fan, fan);
	doodle_convolve(&plane);
}

static void pool(const struct doodle_stage *stage, const int8_t *source, uint32_t *sums)
{
	const size_t depth = stage->channels;
	const size_t row = (stage->side + 2) * depth;

	memset(sums, 0, depth * sizeof(*sums));
	for (size_t y = 0; y < stage->side; y++) {
		for (size_t x = 0; x < stage->side; x++) {
			const int8_t *cells = source + (y + 1) * row + (x + 1) * depth;

			for (size_t at = 0; at < depth; at++) {
				sums[at] += (uint32_t)(cells[at] - DOODLE_NET_ZERO);
			}
		}
	}
}

static int64_t scaled(const uint8_t *layer, size_t count, size_t output, int32_t total)
{
	const int32_t multiplier = number_at(layer + (count + output) * 4);
	const uint8_t shift = layer[count * 8 + output];

	/* The compilers of the PC and of the board keep the sign in this shift, as the trainer
	 * does.
	 */
	return ((int64_t)total * multiplier + (((int64_t)1 << shift) >> 1)) >> shift;
}

/*
 * A sum stays far inside 32 bits in a network of a sensible size. The sum is unsigned so that it
 * wraps in any other, where a signed sum would be undefined.
 */
static uint32_t dot(uint32_t sum, const int8_t *values, const int8_t *weights, size_t count)
{
	for (size_t at = 0; at < count; at++) {
		sum += (uint32_t)(values[at] * weights[at]);
	}
	return sum;
}

static int64_t dense(const struct doodle_stage *stage, const uint8_t *layer, const int8_t *source,
		     size_t output)
{
	const size_t fan = doodle_stage_fan(stage);
	const int8_t *weights = (const int8_t *)layer + stage->out_channels * 9 + output * fan;
	const size_t line = stage->side * stage->channels;
	const size_t row = (stage->side + 2) * stage->channels;
	uint32_t total = bits_at(layer + output * 4);

	for (size_t y = 0; y < stage->side; y++) {
		total = dot(total, source + (y + 1) * row + stage->channels, weights + y * line,
			    line);
	}
	return scaled(layer, stage->out_channels, output, signed_of(total));
}

static int64_t pooled_dense(const struct doodle_stage *stage, const uint8_t *layer,
			    const uint32_t *sums, size_t output)
{
	const int8_t *weights =
		(const int8_t *)layer + stage->out_channels * 9 + output * stage->channels;
	int32_t total = number_at(layer + output * 4);

	/* The plan lets the mean take only as many values as these sums hold. */
	for (size_t at = 0; at < stage->channels; at++) {
		total += (int32_t)sums[at] * weights[at];
	}
	return scaled(layer, stage->out_channels, output, total);
}

static int32_t cut(int64_t value)
{
	if (value < INT32_MIN) {
		return INT32_MIN;
	}
	if (value > INT32_MAX) {
		return INT32_MAX;
	}
	return (int32_t)value;
}

bool doodle_net_step(const struct doodle_net *net, struct doodle_net_run *run,
		     const uint8_t *weights, const uint8_t *input,
		     const struct doodle_net_buffers *buffers, int32_t *scores)
{
	const struct doodle_stage *stage;
	const uint8_t *layer;
	const int8_t *source;

	if (run->stage == 0 && run->part == 0) {
		load(net, input, buffers->values[0]);
	}
	if (run->stage >= net->count) {
		return true;
	}
	stage = &net->stages[run->stage];
	layer = weights + stage->offset;
	source = buffers->values[stage->source];
	switch (stage->layer.kind) {
	case DOODLE_CONV:
		convolve(stage, layer, buffers, run->part);
		break;
	case DOODLE_MEAN:
		pool(stage, source, buffers->sums);
		break;
	case DOODLE_DENSE:
		for (size_t output = 0; output < stage->out_channels; output++) {
			scores[output] = cut(
				stage->ringed ? dense(stage, layer, source, output)
					      : pooled_dense(stage, layer, buffers->sums, output));
		}
		return true;
	}
	run->part += 1;
	if (run->part == stage->steps) {
		run->stage += 1;
		run->part = 0;
	}
	return false;
}

void doodle_net_infer(const struct doodle_net *net, const uint8_t *weights, const uint8_t *input,
		      const struct doodle_net_buffers *buffers, int32_t *scores)
{
	struct doodle_net_run run = {0};

	while (!doodle_net_step(net, &run, weights, input, buffers, scores)) {
	}
}

size_t doodle_net_write_layer(uint8_t *out, int32_t lacking, size_t count, const int32_t *bias,
			      const int32_t *multiplier, const uint8_t *shift, const int64_t *kept,
			      const int8_t *kernel, size_t kernel_count)
{
	size_t fan;
	size_t used;

	if (count == 0) {
		return 0;
	}
	fan = kernel_count / count;
	for (size_t output = 0; output < count; output++) {
		int64_t start = bias[output];

		for (size_t at = 0; at < fan; at++) {
			start += (int64_t)lacking * kernel[output * fan + at];
		}
		if (start < INT32_MIN || start > INT32_MAX || shift[output] > 62) {
			return 0;
		}
		put_bits(out + output * 4, (uint32_t)start);
	}
	for (size_t output = 0; output < count; output++) {
		put_bits(out + (count + output) * 4, (uint32_t)multiplier[output]);
	}
	memcpy(out + count * 8, shift, count);
	used = count * 9;
	if (kept != NULL) {
		for (size_t output = 0; output < count; output++) {
			/* 255 times the multiplier must stay far inside 64 bits, next to a sum
			 * times its multiplier.
			 */
			if (kept[output] < 0 || kept[output] >= (int64_t)1 << 52) {
				return 0;
			}
			put_bits(out + used + output * 8, (uint32_t)kept[output]);
			put_bits(out + used + output * 8 + 4,
				 (uint32_t)((uint64_t)kept[output] >> 32));
		}
		used += count * 8;
	}
	memcpy(out + used, kernel, kernel_count);
	return used + kernel_count;
}
