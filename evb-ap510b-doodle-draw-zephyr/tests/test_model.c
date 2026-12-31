#include "model.h"
#include "picture.h"
#include "test.h"

#include <ctype.h>
#include <stdbool.h>

#define COUNT(array) (sizeof(array) / sizeof((array)[0]))

static const char *said(const char *text)
{
	return text == NULL ? "" : text;
}

static bool starts_with(const char *text, const char *start)
{
	return strncmp(text, start, strlen(start)) == 0;
}

static size_t count_of(const char *wanted)
{
	size_t count = 0;

	for (size_t at = 0; at < DOODLE_MODEL_NAMES; at++) {
		count += strcmp(doodle_model_names[at], wanted) == 0;
	}
	return count;
}

static bool less_whatever_case(const char *earlier, const char *later)
{
	while (*earlier != 0 &&
	       tolower((unsigned char)*earlier) == tolower((unsigned char)*later)) {
		earlier += 1;
		later += 1;
	}
	return tolower((unsigned char)*earlier) < tolower((unsigned char)*later);
}

/* The trained weights in a block of exactly their size, so that the checked build finds a read
 * past their end. The caller frees them.
 */
static uint8_t *trained_weights(size_t *size)
{
	unsigned char *file = test_read("data/weights.bin", size);
	uint8_t *weights = file == NULL ? NULL : malloc(*size);

	if (weights != NULL) {
		memcpy(weights, file, *size);
	}
	free(file);
	return weights;
}

static void names_of_191_things(void)
{
	size_t characters = 0;

	CHECK_EQUAL(191, DOODLE_MODEL_NAMES);
	for (size_t at = 0; at < DOODLE_MODEL_NAMES; at++) {
		CHECK(doodle_model_names[at] != NULL);
	}
	CHECK_TEXT("airplane", doodle_model_names[0]);
	CHECK_TEXT("writing", doodle_model_names[190]);
	CHECK_EQUAL(1, count_of("t-shirt"));
	CHECK_EQUAL(1, count_of("heart"));
	CHECK_EQUAL(1, count_of("stick figure"));
	for (size_t at = 0; at < DOODLE_MODEL_NAMES; at++) {
		const char *name = doodle_model_names[at];

		characters += starts_with(name, "letter ") || starts_with(name, "number ");
		for (size_t letter = 0; name[letter] != 0; letter++) {
			CHECK(!isupper((unsigned char)name[letter]));
		}
	}
	CHECK_EQUAL(35, characters);
}

static void names_are_shown_as_they_are(void)
{
	for (size_t at = 0; at < DOODLE_MODEL_NAMES; at++) {
		const char *name = doodle_model_names[at];

		CHECK(name[0] != 0);
		CHECK(!starts_with(name, "the ") && !starts_with(name, "a ") &&
		      !starts_with(name, "an "));
		for (size_t letter = 0; name[letter] != 0; letter++) {
			CHECK(name[letter] == tolower((unsigned char)name[letter]));
		}
	}
}

static void letter_o_is_a_circle(void)
{
	CHECK_EQUAL(0, count_of("letter o"));
	CHECK_EQUAL(1, count_of("circle"));
}

static void object_has_no_look_alike(void)
{
	static const char *const gone[] = {
		"mug",          "coffee cup", "birthday cake",    "van",
		"pickup truck", "school bus", "violin",           "hexagon",
		"hurricane",    "floor lamp", "animal migration",
	};

	for (size_t at = 0; at < COUNT(gone); at++) {
		CHECK_EQUAL(0, count_of(gone[at]));
	}
}

static void names_stand_in_order(void)
{
	for (size_t at = 0; at + 1 < DOODLE_MODEL_NAMES; at++) {
		CHECK(less_whatever_case(doodle_model_names[at], doodle_model_names[at + 1]));
	}
}

static void header_has_sizes_of_plan(void)
{
	struct doodle_net net;

	CHECK_TEXT("", said(doodle_model_plan(&net)));
	CHECK_EQUAL(DOODLE_PICTURE_SIDE, net.side);
	CHECK_EQUAL(DOODLE_PICTURE_BYTES, net.inputs);
	CHECK_EQUAL(DOODLE_MODEL_NAMES, net.outputs);
	CHECK_EQUAL(DOODLE_MODEL_WEIGHT_BYTES, net.weight_bytes);
	CHECK_EQUAL(DOODLE_MODEL_WIDEST, net.widest);
	CHECK_EQUAL(DOODLE_MODEL_KERNEL, net.largest_kernel);
	CHECK_EQUAL(DOODLE_MODEL_POOLED, net.pooled);
}

static void plan_has_layers_of_model(void)
{
	/* One convolution, then twice a halving and two blocks, a halving and three blocks, then a
	 * last halving, the mean and the scores.
	 */
	static const size_t channels[] = {16,  48,  48,  48,  48,  48,  96,  96,  96,  96, 96,
					  192, 192, 192, 192, 192, 192, 192, 256, 256, 191};
	static const size_t sides[] = {64, 32, 32, 32, 32, 32, 16, 16, 16, 16, 16,
				       8,  8,  8,  8,  8,  8,  8,  4,  1,  1};
	struct doodle_net net;

	CHECK_TEXT("", said(doodle_model_plan(&net)));
	CHECK_EQUAL(COUNT(channels), net.count);
	for (size_t at = 0; at < net.count; at++) {
		const struct doodle_layer *layer = &net.stages[at].layer;
		/* The place in a group: the halving, then keep and add in turn. */
		size_t place = at == 0 || at > 17 ? 0 : at > 10 ? at - 11 : (at - 1) % 5;

		CHECK_EQUAL(channels[at], net.stages[at].out_channels);
		CHECK_EQUAL(sides[at], net.stages[at].out_side);
		CHECK_EQUAL(at < 19    ? DOODLE_CONV
			    : at == 19 ? DOODLE_MEAN
				       : DOODLE_DENSE,
			    layer->kind);
		if (layer->kind == DOODLE_CONV) {
			CHECK_EQUAL(at != 0 && place == 0 ? 2 : 1, layer->step);
			CHECK_EQUAL(place % 2 == 1, layer->keep);
			CHECK_EQUAL(place != 0 && place % 2 == 0, layer->add);
		}
	}
	CHECK_EQUAL(16 + 48 + 4 * 48 + 96 + 4 * 96 + 192 + 6 * 192 + 256 + 1 + 1, net.steps);
	CHECK_EQUAL(64 * 64 * 16 * 9 + 32 * 32 * 48 * 9 * (16 + 4 * 48) +
			    16 * 16 * 96 * 9 * (48 + 4 * 96) + 8 * 8 * 192 * 9 * (96 + 6 * 192) +
			    4 * 4 * 256 * 9 * 192 + 191 * 256,
		    net.products);
}

static void memory_has_sizes_of_plan(void)
{
	static struct doodle_model_memory memory;
	struct doodle_net_buffers buffers = doodle_model_buffers(&memory);
	struct doodle_net net;

	CHECK_TEXT("", said(doodle_model_plan(&net)));
	for (size_t at = 0; at < DOODLE_NET_BUFFERS; at++) {
		CHECK(buffers.values[at] == memory.values[at]);
		CHECK_EQUAL(net.widest, sizeof(memory.values[at]));
		CHECK_EQUAL(0, (uintptr_t)buffers.values[at] % 16);
	}
	CHECK(buffers.sums == memory.sums);
	CHECK_EQUAL(net.pooled, COUNT(memory.sums));
	CHECK(buffers.kernel == memory.kernel);
	CHECK_EQUAL(net.largest_kernel, sizeof(memory.kernel));
	CHECK_EQUAL(0, (uintptr_t)buffers.kernel % 16);
}

static void weights_have_size_of_plan(void)
{
	struct doodle_net net;
	size_t size = 0;
	uint8_t *weights = trained_weights(&size);
	bool found = weights != NULL;

	free(weights);
	CHECK(found);
	CHECK_TEXT("", said(doodle_model_plan(&net)));
	CHECK_EQUAL(net.weight_bytes, size);
}

static void steps_give_scores_of_one_call(void)
{
	static struct doodle_model_memory first;
	static struct doodle_model_memory second;
	static const uint8_t blank[DOODLE_PICTURE_BYTES];
	static int32_t stepped[DOODLE_MODEL_NAMES];
	static int32_t whole[DOODLE_MODEL_NAMES];
	struct doodle_net_buffers buffers = doodle_model_buffers(&first);
	struct doodle_net_run run = {0};
	struct doodle_net net;
	size_t size = 0;
	uint8_t *weights = trained_weights(&size);
	size_t count = 1;
	int32_t least = INT32_MAX;
	int32_t most = INT32_MIN;

	CHECK(weights != NULL);
	CHECK_TEXT("", said(doodle_model_plan(&net)));
	CHECK_EQUAL(net.weight_bytes, size);
	/* The two runs start from other leftovers, and neither may read them. */
	memset(&first, 0x11, sizeof(first));
	memset(&second, 0xee, sizeof(second));
	while (!doodle_net_step(&net, &run, weights, blank, &buffers, stepped)) {
		count += 1;
	}
	buffers = doodle_model_buffers(&second);
	doodle_net_infer(&net, weights, blank, &buffers, whole);
	free(weights);
	/* A run takes one call for each channel of each convolution, one for the mean and one for
	 * the scores, and that last call is the one that returns true.
	 */
	CHECK_EQUAL(net.steps, count);
	CHECK_EQUAL(2338, count);
	for (size_t at = 0; at < DOODLE_MODEL_NAMES; at++) {
		CHECK_EQUAL(whole[at], stepped[at]);
		least = whole[at] < least ? whole[at] : least;
		most = whole[at] > most ? whole[at] : most;
	}
	/* Scores that are all alike would say nothing. */
	CHECK(most - least > 100);
}

static void zero_has_its_class(void)
{
	CHECK(strcmp(doodle_model_names[DOODLE_MODEL_ZERO], "number 0") == 0);
}

int main(void)
{
	RUN(zero_has_its_class, "the class of the zero has the name of the zero");
	RUN(names_of_191_things, "the screen names each of the 191 things: 153 objects, the "
				 "digits, 25 letters and three kinds of words");
	RUN(names_are_shown_as_they_are,
	    "the screen shows each name as it is: no name has a capital letter or an article");
	RUN(letter_o_is_a_circle,
	    "the letter o has no name of its own, because it is the picture of a circle");
	RUN(object_has_no_look_alike, "an object has no look-alike with a name of its own");
	RUN(names_stand_in_order,
	    "the labels stand in the order of the alphabet, whatever their case");
	RUN(header_has_sizes_of_plan, "the sizes of model.h are those of the plan");
	RUN(plan_has_layers_of_model, "the plan has the layers of the trained network");
	RUN(memory_has_sizes_of_plan,
	    "the memory of a run has the sizes of the plan and starts at multiples of 16 bytes");
	RUN(weights_have_size_of_plan, "the trained weights have the size of the plan");
	RUN(steps_give_scores_of_one_call,
	    "the steps of the whole model add up to the same scores as one call");
	return test_result("model");
}
