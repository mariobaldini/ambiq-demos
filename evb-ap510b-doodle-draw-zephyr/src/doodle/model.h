#ifndef DOODLE_MODEL_H
#define DOODLE_MODEL_H

#include "net.h"

#define DOODLE_MODEL_NAMES        191
#define DOODLE_MODEL_ZERO         117
#define DOODLE_MODEL_WEIGHT_BYTES 3140711
#define DOODLE_MODEL_WIDEST       (66 * 66 * 16)
#define DOODLE_MODEL_KERNEL       (9 * 192)
#define DOODLE_MODEL_POOLED       256

/*
 * The names are those of the drawing files, and the place of a name is its class. The letter o and
 * a zero without a line through it are a "circle", and "number 0" is the zero with that line.
 */
extern const char *const doodle_model_names[DOODLE_MODEL_NAMES];

/* The memory of one run. The network reads and writes it at every place, so it belongs in fast RAM.
 */
struct doodle_model_memory {
	_Alignas(16) int8_t values[DOODLE_NET_BUFFERS][DOODLE_MODEL_WIDEST];
	uint32_t sums[DOODLE_MODEL_POOLED];
	_Alignas(16) int8_t kernel[DOODLE_MODEL_KERNEL];
};

/* Plans the network of the names. Returns NULL, or what is wrong and how to correct it. */
const char *doodle_model_plan(struct doodle_net *net);

struct doodle_net_buffers doodle_model_buffers(struct doodle_model_memory *memory);

#endif
