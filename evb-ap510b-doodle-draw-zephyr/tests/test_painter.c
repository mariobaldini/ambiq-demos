#include "painter.h"
#include "crc.h"
#include "test.h"

#include <math.h>

#define HEAD_BYTES  16
#define ENTRY_BYTES 40
#define NAME_BYTES  24
#define MOST_BIAS   (1 << 30)

/* About 80 KB: too much for the stack of a test, as for the stack of the board. */
static struct doodle_painter painter;

static void *blocks[64];
static size_t block_count;

/* Each block is an allocation of its exact size, so the checked build sees every byte that is read
 * or written outside it. */
static void *exact(size_t bytes)
{
	void *block = malloc(bytes);

	if (block == NULL) {
		printf("no memory for a test block of %zu bytes\n", bytes);
		exit(2);
	}
	return block;
}

/* A block that `release` frees, so a test that stops at a failed check leaks nothing. */
static void *take(size_t bytes)
{
	if (block_count == sizeof(blocks) / sizeof(blocks[0])) {
		printf("too many test blocks: call release() more often\n");
		exit(2);
	}
	blocks[block_count] = exact(bytes);
	return blocks[block_count++];
}

static void release(void)
{
	while (block_count != 0) {
		free(blocks[--block_count]);
	}
}

struct list {
	uint8_t *bytes;
	size_t count;
	size_t room;
};

static void put(struct list *list, uint32_t value, size_t bytes)
{
	if (list->count + bytes > list->room) {
		list->room = 2 * list->room + 64;
		list->bytes = realloc(list->bytes, list->room);
		if (list->bytes == NULL) {
			printf("no memory for a test pack of %zu bytes\n", list->room);
			exit(2);
		}
	}
	for (size_t at = 0; at < bytes; at++) {
		list->bytes[list->count++] = (uint8_t)(value >> (8 * at));
	}
}

static void pad(struct list *list)
{
	while (list->count % 4 != 0) {
		put(list, 0, 1);
	}
}

static uint32_t number(const uint8_t *bytes, size_t count)
{
	uint32_t value = 0;

	for (size_t at = 0; at < count; at++) {
		value |= (uint32_t)bytes[at] << (8 * at);
	}
	return value;
}

static void set(uint8_t *bytes, size_t count, uint32_t value)
{
	for (size_t at = 0; at < count; at++) {
		bytes[at] = (uint8_t)(value >> (8 * at));
	}
}

/* A painting points into its pack as bytes to read. */
static uint8_t *writable(uint8_t *pack, const uint8_t *part)
{
	return pack + (part - pack);
}

struct shape {
	uint16_t width;
	uint16_t height;
	uint8_t factor;
	uint8_t waves;
	uint8_t colours;
	/* The units of each layer before the last one. */
	const uint16_t *units;
	size_t depth;
	/* The units of the last layer. 0 is one for each colour, as a pack must have it. */
	uint16_t last;
	/* NULL is "picture". */
	const char *name;
	/* Small scores, so that neighbouring colours mix. */
	bool soft;
};

#define MOST_SHAPES 2

static size_t nodes_of(size_t length, size_t factor)
{
	return (length - 1 + factor - 1) / factor + 1;
}

static uint16_t place_of(uint16_t *list, size_t *count, size_t value)
{
	size_t place = 0;

	while (place < *count && list[place] != value) {
		place++;
	}
	if (place == *count) {
		list[(*count)++] = (uint16_t)value;
	}
	return (uint16_t)place;
}

/* A pack of networks with random weights, in the format of `tools/paint.py`. The CRC of each
 * picture is left 0. */
static uint8_t *random_pack(uint64_t *seed, const struct shape *shapes, size_t count, size_t *size)
{
	const double pi = 3.14159265358979323846;
	uint16_t steps[2 * MOST_SHAPES];
	uint16_t factors[MOST_SHAPES];
	uint32_t entries[MOST_SHAPES][2];
	size_t step_count = 0;
	size_t factor_count = 0;
	struct list records = {0};
	struct list bytes = {0};
	uint32_t tables;
	uint32_t data;
	uint32_t at;
	uint8_t *pack;

	if (count > MOST_SHAPES) {
		printf("a test pack takes at most %d pictures\n", MOST_SHAPES);
		exit(2);
	}
	for (size_t index = 0; index < count; index++) {
		const struct shape *shape = &shapes[index];
		const size_t start = records.count;
		uint16_t places[3];
		uint32_t inputs = 4u * shape->waves;

		places[0] = place_of(steps, &step_count, nodes_of(shape->width, shape->factor) - 1);
		places[1] =
			place_of(steps, &step_count, nodes_of(shape->height, shape->factor) - 1);
		places[2] = place_of(factors, &factor_count, shape->factor);
		put(&records, shape->width, 2);
		put(&records, shape->height, 2);
		put(&records, shape->factor, 1);
		put(&records, shape->waves, 1);
		put(&records, shape->colours, 1);
		put(&records, (uint32_t)shape->depth + 1, 1);
		for (size_t place = 0; place < 3; place++) {
			put(&records, places[place], 2);
		}
		put(&records, 0, 2);
		for (size_t byte = 0; byte < 3u * shape->colours; byte++) {
			put(&records, (uint8_t)test_random(seed), 1);
		}
		pad(&records);
		for (size_t layer = 0; layer < shape->depth + 1; layer++) {
			const bool last = layer == shape->depth;
			const uint32_t outputs = !last              ? shape->units[layer]
						 : shape->last != 0 ? shape->last
								    : shape->colours;
			const int32_t low = shape->soft && last ? 1 << 11 : 1 << 19;

			put(&records, inputs, 2);
			put(&records, outputs, 2);
			for (uint32_t unit = 0; unit < outputs; unit++) {
				put(&records, (uint32_t)test_between(seed, -40000, 40000), 4);
			}
			for (uint32_t unit = 0; unit < outputs; unit++) {
				put(&records, (uint32_t)test_between(seed, low, 8 * low), 4);
			}
			for (uint32_t unit = 0; unit < outputs; unit++) {
				put(&records, (uint32_t)test_between(seed, 26, 30), 1);
			}
			pad(&records);
			for (uint32_t weight = 0; weight < outputs * inputs; weight++) {
				put(&records, (uint8_t)test_random(seed), 1);
			}
			pad(&records);
			inputs = outputs;
		}
		entries[index][0] = (uint32_t)start;
		entries[index][1] = (uint32_t)(records.count - start);
	}

	for (size_t byte = 0; byte < 8; byte++) {
		put(&bytes, (uint8_t)"DOODLEP1"[byte], 1);
	}
	put(&bytes, (uint32_t)count, 2);
	put(&bytes, (uint32_t)step_count, 2);
	put(&bytes, (uint32_t)factor_count, 2);
	put(&bytes, 0, 2);
	tables = (uint32_t)(HEAD_BYTES + count * ENTRY_BYTES + (step_count + factor_count) * 8);
	data = tables;
	for (size_t index = 0; index < step_count; index++) {
		data += 4u * steps[index];
	}
	for (size_t index = 0; index < factor_count; index++) {
		data += 2u * 144 * factors[index] * factors[index];
	}
	for (size_t index = 0; index < count; index++) {
		const char *name = shapes[index].name == NULL ? "picture" : shapes[index].name;
		const size_t length = strlen(name);

		for (size_t byte = 0; byte < NAME_BYTES; byte++) {
			put(&bytes, byte < length ? (uint8_t)name[byte] : 0, 1);
		}
		put(&bytes, data + entries[index][0], 4);
		put(&bytes, entries[index][1], 4);
		put(&bytes, 0, 4);
		put(&bytes, 0, 4);
	}
	at = tables;
	for (size_t index = 0; index < step_count; index++) {
		put(&bytes, steps[index], 2);
		put(&bytes, 0, 2);
		put(&bytes, at, 4);
		at += 4u * steps[index];
	}
	for (size_t index = 0; index < factor_count; index++) {
		put(&bytes, factors[index], 2);
		put(&bytes, 144u * factors[index] * factors[index], 2);
		put(&bytes, at, 4);
		at += 2u * 144 * factors[index] * factors[index];
	}
	for (size_t index = 0; index < step_count; index++) {
		for (int cosine = 0; cosine < 2; cosine++) {
			for (uint32_t place = 0; place < 2u * steps[index]; place++) {
				const double angle = pi * place / steps[index];
				const double wave =
					floor(128.5 + 127 * (cosine ? cos(angle) : sin(angle)));

				put(&bytes, (uint8_t)(wave < 1 ? 1 : wave > 255 ? 255 : wave), 1);
			}
		}
	}
	for (size_t index = 0; index < factor_count; index++) {
		const double unit = 16.0 * factors[index] * factors[index];

		for (uint32_t gap = 0; gap < 144u * factors[index] * factors[index]; gap++) {
			put(&bytes, (uint32_t)floor(4096 * exp(-(double)gap / unit) + 0.5), 2);
		}
	}
	for (size_t byte = 0; byte < records.count; byte++) {
		put(&bytes, records.bytes[byte], 1);
	}

	pack = take(bytes.count);
	memcpy(pack, bytes.bytes, bytes.count);
	*size = bytes.count;
	free(records.bytes);
	free(bytes.bytes);
	return pack;
}

static int64_t between(int64_t value, int64_t low, int64_t high)
{
	return value < low ? low : value > high ? high : value;
}

/* The picture by the plain formulas of the trainer, three bytes for each pixel. */
static void plain(const struct doodle_painting *painting, uint8_t *out)
{
	const size_t across = nodes_of(painting->width, painting->factor);
	const size_t down = nodes_of(painting->height, painting->factor);
	const size_t colours = painting->colours;
	const size_t waves = painting->waves;
	const int64_t f = (int64_t)painting->factor;
	int64_t *scores = malloc(across * down * colours * sizeof(*scores));

	if (scores == NULL) {
		printf("no memory for the scores of a test picture\n");
		exit(2);
	}
	for (size_t row = 0; row < down; row++) {
		for (size_t column = 0; column < across; column++) {
			int64_t values[DOODLE_PAINTER_UNITS];
			size_t count = 4 * waves;

			for (size_t wave = 0; wave < waves; wave++) {
				const size_t x = (column << wave) % painting->periods[0];
				const size_t y = (row << wave) % painting->periods[1];

				values[wave] = painting->sines[0][x];
				values[waves + wave] = painting->cosines[0][x];
				values[2 * waves + wave] = painting->sines[1][y];
				values[3 * waves + wave] = painting->cosines[1][y];
			}
			for (size_t index = 0; index < painting->count; index++) {
				const struct doodle_painting_layer *layer =
					&painting->layers[index];
				int64_t next[DOODLE_PAINTER_UNITS];

				for (size_t unit = 0; unit < layer->outputs; unit++) {
					const uint8_t *weights =
						layer->weights + unit * layer->inputs;
					const int64_t multiplier =
						(int32_t)number(layer->multiplier + 4 * unit, 4);
					const uint8_t shift = layer->shift[unit];
					const int64_t half =
						shift == 0 ? 0 : (int64_t)1 << (shift - 1);
					int64_t sum = (int32_t)number(layer->bias + 4 * unit, 4);
					int64_t moved;

					for (size_t input = 0; input < count; input++) {
						const int64_t weight =
							weights[input] -
							(weights[input] < 128 ? 0 : 256);

						sum += weight *
						       (values[input] - (index == 0 ? 128 : 0));
					}
					moved = (sum * multiplier + half) >> shift;
					next[unit] = index + 1 == painting->count
							     ? between(moved, -32768, 32767)
							     : between(moved, 0, 255);
				}
				count = layer->outputs;
				memcpy(values, next, count * sizeof(*values));
			}
			memcpy(scores + (row * across + column) * colours, values,
			       colours * sizeof(*scores));
		}
	}
	for (size_t y = 0; y < painting->height; y++) {
		for (size_t x = 0; x < painting->width; x++) {
			const int64_t *here =
				scores +
				(y / painting->factor * across + x / painting->factor) * colours;
			const int64_t ry = (int64_t)(y % painting->factor);
			const int64_t rx = (int64_t)(x % painting->factor);
			int64_t blended[DOODLE_PAINTER_COLOURS];
			int64_t best = INT64_MIN;
			int64_t total = 0;
			int64_t mixed[3] = {0, 0, 0};

			for (size_t colour = 0; colour < colours; colour++) {
				int64_t score = (f - ry) * (f - rx) * here[colour];

				if (rx != 0) {
					score += (f - ry) * rx * here[colours + colour];
				}
				if (ry != 0) {
					score += ry * (f - rx) * here[across * colours + colour];
				}
				if (rx != 0 && ry != 0) {
					score += ry * rx * here[(across + 1) * colours + colour];
				}
				blended[colour] = score;
				best = score > best ? score : best;
			}
			for (size_t colour = 0; colour < colours; colour++) {
				const size_t gap = (size_t)(best - blended[colour]);
				int64_t share;

				if (gap >= painting->gaps) {
					continue;
				}
				share = number(painting->softmax + 2 * gap, 2);
				total += share;
				for (size_t channel = 0; channel < 3; channel++) {
					mixed[channel] +=
						share * painting->palette[3 * colour + channel];
				}
			}
			for (size_t channel = 0; channel < 3; channel++) {
				/* Shares that are all 0 give black, as in the trainer. */
				out[(y * painting->width + x) * 3 + channel] =
					(uint8_t)((mixed[channel] + total / 2) /
						  (total == 0 ? 1 : total));
			}
		}
	}
	free(scores);
}

static bool painted(const uint8_t *expected, size_t count, const uint8_t *pixels, size_t width,
		    size_t stride)
{
	/* The nearest of the 32 or 64 steps of a channel, as the paper of the canvas takes its
	 * colour. */
	static const uint32_t tops[3] = {31, 63, 31};
	static const uint32_t shifts[3] = {11, 5, 0};

	for (size_t index = 0; index < count; index++) {
		const size_t at = (index / width) * stride + index % width;
		uint32_t wanted = 0;

		for (size_t channel = 0; channel < 3; channel++) {
			wanted |= ((expected[3 * index + channel] * tops[channel] * 2 + 255) / 510)
				  << shifts[channel];
		}
		if (wanted != number(pixels + 2 * at, 2)) {
			printf("pixel %zu: expected %" PRIu32 ", found %" PRIu32 "\n", index,
			       wanted, number(pixels + 2 * at, 2));
			return false;
		}
	}
	return true;
}

static uint32_t paint(const struct doodle_painting *painting, uint8_t *pixels, size_t stride)
{
	uint32_t crc = DOODLE_CRC32_START;
	struct doodle_rows rows;

	doodle_painter_begin(&painter, painting);
	while (doodle_painter_step(&painter, pixels, stride, &crc, &rows)) {
	}
	return doodle_crc32_end(crc);
}

static const uint16_t cat_units[] = {5, 6};
static const uint16_t wall_units[] = {4};
static const struct shape two_shapes[] = {
	{
		.width = 9,
		.height = 7,
		.factor = 2,
		.waves = 3,
		.colours = 4,
		.units = cat_units,
		.depth = 2,
		.name = "cat",
	},
	{
		.width = 30,
		.height = 8,
		.factor = 1,
		.waves = 2,
		.colours = 2,
		.units = wall_units,
		.depth = 1,
		.name = "The Great Wall of China",
	},
};

static void pack_names_its_pictures(void)
{
	uint64_t seed = 1;
	size_t size;
	uint8_t *bytes = random_pack(&seed, two_shapes, 2, &size);
	uint8_t *broken = take(size);
	struct doodle_pack pack;
	struct doodle_painting painting;
	char name[DOODLE_PACK_NAME_BYTES];
	uint32_t record;

	CHECK(doodle_pack_open(&pack, bytes, size));
	CHECK_EQUAL(2, pack.count);
	doodle_pack_label(&pack, 0, name);
	CHECK_TEXT("cat", name);
	doodle_pack_label(&pack, 1, name);
	CHECK_TEXT("The Great Wall of China", name);
	CHECK_EQUAL(1, doodle_pack_find(&pack, "The Great Wall of China"));
	CHECK_EQUAL(-1, doodle_pack_find(&pack, "dog"));
	CHECK(doodle_pack_painting(&pack, 0, &painting));
	CHECK_EQUAL(9, painting.width);
	CHECK_EQUAL(3, painting.count);
	CHECK_EQUAL(12, painting.layers[0].inputs);
	CHECK_EQUAL(4, painting.layers[2].outputs);
	CHECK_EQUAL(8, painting.periods[0]);
	CHECK_EQUAL(6, painting.periods[1]);
	CHECK_EQUAL(144 * 4, painting.gaps);
	CHECK(!doodle_pack_painting(&pack, 2, &painting));

	CHECK(!doodle_pack_open(&pack, bytes, size - 1));
	CHECK(!doodle_pack_open(&pack, bytes, 20));
	memcpy(broken, bytes, size);
	broken[7] = '2';
	CHECK(!doodle_pack_open(&pack, broken, size));
	broken[7] = '1';
	/* A picture one pixel wider has one more place in its grid than its table of waves. */
	record = number(broken + HEAD_BYTES + NAME_BYTES, 4);
	broken[record] = 10;
	CHECK(!doodle_pack_open(&pack, broken, size));
	broken[record] = 9;
	CHECK(doodle_pack_open(&pack, broken, size));
	/* The first bias of the first layer follows 16 bytes of sizes, 4 colours and the two counts
	 * of the layer. */
	set(broken + record + 16 + 12 + 4, 4, MOST_BIAS + 1);
	CHECK(!doodle_pack_open(&pack, broken, size));
	set(broken + record + 16 + 12 + 4, 4, (uint32_t)-MOST_BIAS);
	CHECK(doodle_pack_open(&pack, broken, size));
	release();
}

static void wrong_number_is_refused(void)
{
	uint64_t seed = 13;
	size_t size;
	uint8_t *bytes = random_pack(&seed, two_shapes, 2, &size);
	uint8_t *changed = take(size);
	const size_t entries = HEAD_BYTES;
	const size_t waves = entries + 2 * ENTRY_BYTES;
	const size_t shares = waves + 4 * 8;
	const size_t record = number(bytes + entries + NAME_BYTES, 4);
	/* What is wrong: its place and size, what the pack holds there, and the wrong number. Each
	 * pack is right in all its other numbers. */
	const struct {
		const char *text;
		size_t at;
		size_t bytes;
		uint32_t holds;
		uint32_t wrong;
	} cases[] = {
		{"no factor", record + 4, 1, 2, 0},
		{"fewer waves than the inputs of the first layer", record + 5, 1, 3, 2},
		{"a table of waves of another length", record + 10, 2, 1, 0},
		{"a table of shares of another factor", record + 12, 2, 0, 1},
		{"a table of shares without shares", shares + 2, 2, 144 * 4, 0},
		{"waves that end after the pack", waves + 4, 4, (uint32_t)shares + 2 * 8,
		 (uint32_t)size - 15},
		{"shares that end after the pack", shares + 4, 4,
		 (uint32_t)shares + 2 * 8 + 4 * (4 + 3 + 29 + 7), (uint32_t)size - 2 * 144 * 4 + 1},
		{"a record that starts after the pack", entries + NAME_BYTES, 4, (uint32_t)record,
		 (uint32_t)size + 1},
		{"a record that ends after the pack", entries + ENTRY_BYTES + NAME_BYTES + 4, 4,
		 128, 129},
		{"a record that ends before its last weights", entries + NAME_BYTES + 4, 4, 296,
		 295},
	};
	struct doodle_pack pack;

	CHECK(doodle_pack_open(&pack, bytes, size));
	for (size_t round = 0; round < sizeof(cases) / sizeof(cases[0]); round++) {
		uint8_t *place = bytes + cases[round].at;
		bool opened;

		CHECK_EQUAL(cases[round].holds, number(place, cases[round].bytes));
		set(place, cases[round].bytes, cases[round].wrong);
		opened = doodle_pack_open(&pack, bytes, size);
		set(place, cases[round].bytes, cases[round].holds);
		if (opened) {
			printf("a pack with %s opened\n", cases[round].text);
		}
		CHECK(!opened);
	}
	/* The first shift of the first layer follows its 5 biases and 5 multipliers. */
	memcpy(changed, bytes, size);
	changed[record + 32 + 2 * 5 * 4] = 62;
	CHECK(doodle_pack_open(&pack, changed, size));
	changed[record + 32 + 2 * 5 * 4] = 63;
	CHECK(!doodle_pack_open(&pack, changed, size));

	/* A picture of one pixel across or down has a grid without a step. Its table of waves is
	 * changed to no steps, so only the size is wrong. */
	for (size_t side = 0; side < 2; side++) {
		memcpy(changed, bytes, size);
		set(changed + record + 2 * side, 2, 1);
		set(changed + waves + 8 * side, 2, 0);
		CHECK(!doodle_pack_open(&pack, changed, size));
	}
	/* With a factor of 3 the 9 by 7 pixels have 4 by 3 places. The tables of waves and of
	 * shares are changed to match, so only the factor is wrong. */
	memcpy(changed, bytes, size);
	changed[record + 4] = 3;
	set(changed + waves, 2, 3);
	set(changed + waves + 8, 2, 2);
	set(changed + shares, 2, 3);
	CHECK(!doodle_pack_open(&pack, changed, size));
	release();
}

static bool opens(uint64_t *seed, const struct shape *shape)
{
	struct doodle_pack pack;
	size_t size;
	const uint8_t *bytes = random_pack(seed, shape, 1, &size);

	return doodle_pack_open(&pack, bytes, size);
}

static void network_too_large_for_the_painter_is_refused(void)
{
	static const uint16_t units[4] = {5, 6, 7, 8};
	static const uint16_t none[2] = {5, 0};
	static const uint16_t many[2] = {5, DOODLE_PAINTER_UNITS + 1};
	const struct shape right = {
		.width = 9,
		.height = 7,
		.factor = 1,
		.waves = 3,
		.colours = 4,
		.units = units,
		.depth = 2,
	};
	struct shape shape = right;
	uint64_t seed = 16;

	CHECK(opens(&seed, &shape));
	shape.waves = 0;
	CHECK(!opens(&seed, &shape));
	shape.waves = DOODLE_PAINTER_WAVES + 1;
	CHECK(!opens(&seed, &shape));
	shape = right;
	shape.colours = 1;
	CHECK(!opens(&seed, &shape));
	shape.colours = DOODLE_PAINTER_COLOURS + 1;
	CHECK(!opens(&seed, &shape));
	shape = right;
	shape.depth = 0;
	CHECK(!opens(&seed, &shape));
	shape.depth = DOODLE_PAINTER_LAYERS;
	CHECK(!opens(&seed, &shape));
	shape = right;
	shape.units = none;
	CHECK(!opens(&seed, &shape));
	shape.units = many;
	CHECK(!opens(&seed, &shape));
	shape = right;
	shape.last = 3;
	CHECK(!opens(&seed, &shape));
	shape.last = 5;
	CHECK(!opens(&seed, &shape));
	shape = right;
	shape.width = DOODLE_PAINTER_NODES + 1;
	CHECK(!opens(&seed, &shape));
	release();
}

static void entry_outside_its_list_is_refused(void)
{
	static const uint16_t units[] = {4};
	/* One table of waves with 2 steps, and one table of shares for the factor 2. */
	const struct shape shape = {
		.width = 5,
		.height = 5,
		.factor = 2,
		.waves = 2,
		.colours = 3,
		.units = units,
		.depth = 1,
	};
	uint64_t seed = 15;
	size_t size;
	uint8_t *bytes = random_pack(&seed, &shape, 1, &size);
	uint8_t *changed = take(size);
	const size_t entry = HEAD_BYTES;
	const size_t waves = entry + ENTRY_BYTES;
	const size_t shares = waves + 8;
	const size_t record = number(bytes + entry + NAME_BYTES, 4);
	struct doodle_pack pack;
	struct doodle_painting painting;

	CHECK(doodle_pack_open(&pack, bytes, size));
	CHECK_EQUAL(1, pack.tables);
	CHECK_EQUAL(1, pack.softmaxes);

	/* The entry of the shares follows the one table of waves, and it reads as a table of 2
	 * steps. */
	memcpy(changed, bytes, size);
	CHECK_EQUAL(2, number(changed + shares, 2));
	set(changed + record + 8, 2, 1);
	CHECK(!doodle_pack_open(&pack, changed, size));

	/* The 8 bytes of the waves follow the one entry of shares. Waves may hold any bytes, here
	 * those of an entry of shares. */
	memcpy(changed, bytes, size);
	memcpy(changed + shares + 8, bytes + shares, 8);
	CHECK(doodle_pack_open(&pack, changed, size));
	set(changed + record + 12, 2, 1);
	CHECK(!doodle_pack_open(&pack, changed, size));

	/* The numbers of a second picture would lie in the first shares, which follow the waves.
	 * Shares may hold any bytes, here the numbers of the first picture. */
	memcpy(changed, bytes, size);
	memcpy(changed + entry + ENTRY_BYTES + NAME_BYTES, bytes + entry + NAME_BYTES, 12);
	CHECK(doodle_pack_open(&pack, changed, size));
	CHECK(doodle_pack_painting(&pack, 0, &painting));
	CHECK(!doodle_pack_painting(&pack, 1, &painting));
	release();
}

static void name_of_24_bytes_ends_as_a_text(void)
{
	static const char longest[] = "abcdefghijklmnopqrstuvwx";
	uint64_t seed = 9;
	size_t size;
	uint8_t *bytes = random_pack(&seed, two_shapes, 2, &size);
	struct doodle_pack pack;
	char name[DOODLE_PACK_NAME_BYTES];

	memcpy(bytes + HEAD_BYTES, longest, NAME_BYTES);
	memset(name, 'z', sizeof(name));
	CHECK(doodle_pack_open(&pack, bytes, size));
	doodle_pack_label(&pack, 0, name);
	CHECK_TEXT(longest, name);
	CHECK_EQUAL(0, doodle_pack_find(&pack, longest));
	CHECK_EQUAL(-1, doodle_pack_find(&pack, "abcdefghijklmnopqrstuvw"));
	CHECK_EQUAL(-1, doodle_pack_find(&pack, "abcdefghijklmnopqrstuvwxy"));
	CHECK_EQUAL(-1, doodle_pack_find(&pack, ""));
	doodle_pack_label(&pack, 2, name);
	CHECK_TEXT("", name);
	release();
}

static void painter_equals_plain_formulas(void)
{
	static const uint8_t factors[3] = {1, 2, 4};
	uint64_t seed = 2;
	size_t mixed = 0;
	size_t flat = 0;

	for (int round = 0; round < 40; round++) {
		const size_t depth = (size_t)test_between(&seed, 1, 3);
		uint16_t units[3];
		struct shape shape = {.units = units, .depth = depth, .soft = round % 2 == 1};
		struct doodle_pack pack;
		struct doodle_painting painting;
		uint8_t *bytes;
		uint8_t *expected;
		uint8_t *pixels;
		size_t size;
		size_t count;
		size_t pure = 0;
		bool same = true;

		for (size_t at = 0; at < depth; at++) {
			units[at] = (uint16_t)test_between(&seed, 1,
							   round == 0 ? DOODLE_PAINTER_UNITS : 20);
		}
		if (round == 0) {
			units[0] = DOODLE_PAINTER_UNITS;
		}
		shape.width = (uint16_t)test_between(&seed, 2, 61);
		shape.height = (uint16_t)test_between(&seed, 2, 41);
		shape.factor = factors[test_between(&seed, 0, 2)];
		shape.waves = (uint8_t)test_between(&seed, 1, DOODLE_PAINTER_WAVES);
		shape.colours = (uint8_t)test_between(&seed, 2, DOODLE_PAINTER_COLOURS);
		bytes = random_pack(&seed, &shape, 1, &size);
		CHECK(doodle_pack_open(&pack, bytes, size));
		CHECK(doodle_pack_painting(&pack, 0, &painting));
		count = (size_t)shape.width * shape.height;
		expected = take(count * 3);
		pixels = take(count * 2);
		plain(&painting, expected);
		CHECK_EQUAL(doodle_crc32_end(
				    doodle_crc32_update(DOODLE_CRC32_START, expected, count * 3)),
			    paint(&painting, pixels, shape.width));
		CHECK(painted(expected, count, pixels, shape.width, shape.width));
		for (size_t index = 0; index < count; index++) {
			for (size_t entry = 0; entry < shape.colours; entry++) {
				if (memcmp(expected + 3 * index, painting.palette + 3 * entry, 3) ==
				    0) {
					pure += 1;
					break;
				}
			}
			same = same && memcmp(expected, expected + 3 * index, 3) == 0;
		}
		mixed += count - pure;
		flat += same;
		release();
	}
	/* The random networks paint pictures with areas of one colour and with mixed edges. */
	CHECK(mixed > 2000);
	CHECK(flat < 8);
}

static void largest_network_and_longest_rows_fit(void)
{
	static const uint16_t units[3] = {DOODLE_PAINTER_UNITS, DOODLE_PAINTER_UNITS,
					  DOODLE_PAINTER_UNITS};
	static const uint16_t sizes[4][3] = {
		{DOODLE_PAINTER_NODES, 3, 1},
		{3, DOODLE_PAINTER_NODES, 1},
		{4 * (DOODLE_PAINTER_NODES - 1) + 1, 5, 4},
		{5, 4 * (DOODLE_PAINTER_NODES - 1) + 1, 4},
	};
	uint64_t seed = 10;

	for (size_t round = 0; round < 4; round++) {
		const struct shape shape = {
			.width = sizes[round][0],
			.height = sizes[round][1],
			.factor = (uint8_t)sizes[round][2],
			.waves = DOODLE_PAINTER_WAVES,
			.colours = DOODLE_PAINTER_COLOURS,
			.units = units,
			.depth = 3,
			.soft = round % 2 == 1,
		};
		const size_t count = (size_t)shape.width * shape.height;
		struct doodle_pack pack;
		struct doodle_painting painting;
		size_t size;
		uint8_t *bytes = random_pack(&seed, &shape, 1, &size);
		uint8_t *expected = take(count * 3);
		uint8_t *pixels = take(count * 2);

		CHECK(doodle_pack_open(&pack, bytes, size));
		CHECK(doodle_pack_painting(&pack, 0, &painting));
		CHECK_EQUAL(DOODLE_PAINTER_LAYERS, painting.count);
		CHECK_EQUAL(144 * shape.factor * shape.factor, painting.gaps);
		plain(&painting, expected);
		paint(&painting, pixels, shape.width);
		CHECK(painted(expected, count, pixels, shape.width, shape.width));
		/* One share more than the painter holds. The record after the shares is long
		 * enough for it, so only the count is wrong. */
		if (painting.gaps == DOODLE_PAINTER_SHARES) {
			set(bytes + HEAD_BYTES + ENTRY_BYTES + pack.tables * 8 + 2, 2,
			    DOODLE_PAINTER_SHARES + 1);
			CHECK(!doodle_pack_open(&pack, bytes, size));
		}
		release();
	}
}

static void score_stops_at_16_bits(void)
{
	static const uint16_t units[] = {3};
	/* The second score lies a few steps from the end of 16 bits, where the first score stops:
	 * both colours then show, in shares that tell where the first score stopped. */
	static const int32_t scores[2][2] = {{40000, 32760}, {-40000, -32760}};
	const struct shape shape = {
		.width = 4,
		.height = 3,
		.factor = 1,
		.waves = 1,
		.colours = 2,
		.units = units,
		.depth = 1,
	};
	uint64_t seed = 17;

	for (size_t round = 0; round < 2; round++) {
		struct doodle_pack pack;
		struct doodle_painting painting;
		const struct doodle_painting_layer *last = &painting.layers[1];
		size_t size;
		uint8_t *bytes = random_pack(&seed, &shape, 1, &size);
		uint8_t expected[4 * 3 * 3];
		uint8_t pixels[4 * 3 * 2];

		CHECK(doodle_pack_open(&pack, bytes, size));
		CHECK(doodle_pack_painting(&pack, 0, &painting));
		/* Without weights, and with a scale of one, a score is the bias. */
		memset(writable(bytes, last->weights), 0, last->inputs * last->outputs);
		for (size_t unit = 0; unit < 2; unit++) {
			set(writable(bytes, last->bias) + 4 * unit, 4,
			    (uint32_t)scores[round][unit]);
			set(writable(bytes, last->multiplier) + 4 * unit, 4, 1 << 20);
			set(writable(bytes, last->shift) + unit, 1, 20);
			memset(writable(bytes, painting.palette) + 3 * unit, unit == 0 ? 0 : 255,
			       3);
		}
		plain(&painting, expected);
		CHECK(expected[0] != 0 && expected[0] != 255);
		paint(&painting, pixels, shape.width);
		CHECK(painted(expected, 4 * 3, pixels, shape.width, shape.width));
		release();
	}
}

static void limits_of_the_format_equal_plain_formulas(void)
{
	static const uint8_t factors[3] = {1, 2, 4};
	static const int32_t ends[5] = {INT32_MIN, INT32_MAX, -1, 0, 1};
	static const uint16_t units[] = {11, 9};
	uint64_t seed = 14;
	size_t lively = 0;

	for (size_t round = 0; round < 60; round++) {
		const struct shape shape = {
			.width = 23,
			.height = 17,
			.factor = factors[round % 3],
			.waves = 3,
			.colours = 5,
			.units = units,
			.depth = 2,
			.soft = round % 2 == 1,
		};
		const size_t count = (size_t)shape.width * shape.height;
		struct doodle_pack pack;
		struct doodle_painting painting;
		size_t size;
		uint8_t *bytes = random_pack(&seed, &shape, 1, &size);
		uint8_t *expected = take(count * 3);
		uint8_t *pixels = take(count * 2);
		bool flat = true;

		CHECK(doodle_pack_open(&pack, bytes, size));
		CHECK(doodle_pack_painting(&pack, 0, &painting));
		for (size_t index = 0; index < painting.count; index++) {
			const struct doodle_painting_layer *layer = &painting.layers[index];

			/* The units of one layer, or of all three: a unit at a limit gives the same
			 * value at every place, and a picture needs units that do not. */
			if (round % 4 != 3 && round % 4 != index) {
				continue;
			}
			for (size_t unit = 0; unit < layer->outputs; unit += 3) {
				const int64_t kind = test_between(&seed, 0, 3);
				const int64_t bias =
					kind == 0   ? MOST_BIAS
					: kind == 1 ? -MOST_BIAS
						    : test_between(&seed, -MOST_BIAS, MOST_BIAS);
				const int64_t multiplier = kind == 2
								   ? ends[test_between(&seed, 0, 4)]
								   : (int32_t)test_random(&seed);
				const int64_t shift = kind == 0   ? 0
						      : kind == 1 ? 62
								  : test_between(&seed, 0, 62);

				set(writable(bytes, layer->bias) + 4 * unit, 4, (uint32_t)bias);
				set(writable(bytes, layer->multiplier) + 4 * unit, 4,
				    (uint32_t)multiplier);
				set(writable(bytes, layer->shift) + unit, 1, (uint32_t)shift);
			}
		}
		for (size_t gap = 0; gap < painting.gaps && round % 5 >= 3; gap++) {
			set(writable(bytes, painting.softmax) + 2 * gap, 2,
			    round % 5 == 3 ? (uint16_t)test_random(&seed) : 0);
		}
		CHECK(doodle_pack_open(&pack, bytes, size));
		CHECK(doodle_pack_painting(&pack, 0, &painting));
		plain(&painting, expected);
		CHECK_EQUAL(doodle_crc32_end(
				    doodle_crc32_update(DOODLE_CRC32_START, expected, count * 3)),
			    paint(&painting, pixels, shape.width));
		CHECK(painted(expected, count, pixels, shape.width, shape.width));
		for (size_t index = 0; index < count; index++) {
			flat = flat && memcmp(expected, expected + 3 * index, 3) == 0;
		}
		lively += !flat;
		release();
	}
	/* The test means little unless many of its pictures have more than one colour. */
	CHECK(lively > 20);
}

static void step_paints_completed_rows(void)
{
	static const uint16_t units[] = {7};
	/* The height, the factor and the rows of the grid. */
	static const size_t cases[4][3] = {{9, 4, 3}, {10, 4, 4}, {7, 2, 4}, {5, 1, 5}};
	const size_t stride = 11;
	uint64_t seed = 3;

	for (size_t round = 0; round < 4; round++) {
		const size_t height = cases[round][0];
		const struct shape shape = {
			.width = 6,
			.height = (uint16_t)height,
			.factor = (uint8_t)cases[round][1],
			.waves = 2,
			.colours = 3,
			.units = units,
			.depth = 1,
		};
		struct doodle_pack pack;
		struct doodle_painting painting;
		struct doodle_rows rows;
		size_t size;
		uint8_t *bytes = random_pack(&seed, &shape, 1, &size);
		uint8_t *pixels = take(height * stride * 2);
		uint8_t *expected = take(6 * height * 3);
		size_t steps = 0;
		size_t next = 0;

		CHECK(doodle_pack_open(&pack, bytes, size));
		CHECK(doodle_pack_painting(&pack, 0, &painting));
		memset(pixels, 0xa5, height * stride * 2);
		CHECK(!doodle_painter_painting(&painter));
		doodle_painter_begin(&painter, &painting);
		while (doodle_painter_step(&painter, pixels, stride, NULL, &rows)) {
			CHECK_EQUAL(next, rows.first);
			next += rows.count;
			steps += 1;
			CHECK_EQUAL(next != height, doodle_painter_painting(&painter));
			/* The rows below the painted ones still hold what the buffer held. */
			if (next != height) {
				CHECK_EQUAL(0xa5, pixels[next * stride * 2]);
			}
		}
		CHECK_EQUAL(height, next);
		CHECK_EQUAL(cases[round][2], steps);
		CHECK(!doodle_painter_step(&painter, pixels, stride, NULL, &rows));
		plain(&painting, expected);
		CHECK(painted(expected, 6 * height, pixels, 6, stride));
		for (size_t row = 0; row < height; row++) {
			for (size_t at = (row * stride + 6) * 2; at < (row + 1) * stride * 2;
			     at++) {
				CHECK_EQUAL(0xa5, pixels[at]);
			}
		}
		release();
	}
}

static void stopped_painter_paints_nothing_more(void)
{
	static const uint16_t units[] = {7};
	const struct shape shape = {
		.width = 6,
		.height = 9,
		.factor = 2,
		.waves = 2,
		.colours = 3,
		.units = units,
		.depth = 1,
	};
	uint64_t seed = 4;
	size_t size;
	uint8_t *bytes = random_pack(&seed, &shape, 1, &size);
	uint8_t *pixels = take(6 * 9 * 2);
	struct doodle_pack pack;
	struct doodle_painting painting;
	struct doodle_rows rows;

	CHECK(doodle_pack_open(&pack, bytes, size));
	CHECK(doodle_pack_painting(&pack, 0, &painting));
	memset(pixels, 0xa5, 6 * 9 * 2);
	doodle_painter_begin(&painter, &painting);
	CHECK(doodle_painter_step(&painter, pixels, 6, NULL, &rows));
	CHECK(doodle_painter_step(&painter, pixels, 6, NULL, &rows));
	doodle_painter_stop(&painter);
	CHECK(!doodle_painter_painting(&painter));
	CHECK(!doodle_painter_step(&painter, pixels, 6, NULL, &rows));
	CHECK_EQUAL(0xa5, pixels[2 * 6 * 2]);
	release();
}

static void painter_works_from_its_own_copy(void)
{
	static const uint16_t units[] = {9, 8};
	static uint8_t expected[31 * 22 * 3];
	const struct shape shape = {
		.width = 31,
		.height = 22,
		.factor = 2,
		.waves = 4,
		.colours = 6,
		.units = units,
		.depth = 2,
		.soft = true,
	};
	uint64_t seed = 6;
	size_t size;
	uint8_t *bytes = random_pack(&seed, &shape, 1, &size);
	uint8_t *pixels;
	struct doodle_pack pack;
	struct doodle_painting painting;
	struct doodle_rows rows;

	CHECK(doodle_pack_open(&pack, bytes, size));
	CHECK(doodle_pack_painting(&pack, 0, &painting));
	plain(&painting, expected);
	doodle_painter_begin(&painter, &painting);
	memset(bytes, 0x55, size);
	/* The checked build stops at a read of the pack that is gone, also at one that would not
	 * change the picture. */
	release();
	pixels = take(31 * 22 * 2);
	while (doodle_painter_step(&painter, pixels, 31, NULL, &rows)) {
	}
	CHECK(painted(expected, 31 * 22, pixels, 31, 31));
	release();
}

static void too_high_or_too_many_shares_is_refused(void)
{
	static const uint16_t units[] = {4};
	struct shape shape = {
		.width = 8,
		.height = DOODLE_PAINTER_NODES + 1,
		.factor = 1,
		.waves = 2,
		.colours = 3,
		.units = units,
		.depth = 1,
	};
	uint64_t seed = 7;
	size_t size;
	uint8_t *bytes = random_pack(&seed, &shape, 1, &size);
	struct doodle_pack pack;

	CHECK(!doodle_pack_open(&pack, bytes, size));
	shape.height = DOODLE_PAINTER_NODES;
	bytes = random_pack(&seed, &shape, 1, &size);
	CHECK(doodle_pack_open(&pack, bytes, size));
	/* The count of shares follows the factor in the entry of the table, after the head, one
	 * picture and two tables of waves. */
	set(bytes + HEAD_BYTES + ENTRY_BYTES + 2 * 8 + 2, 2, DOODLE_PAINTER_SHARES + 1);
	CHECK(!doodle_pack_open(&pack, bytes, size));
	release();
}

static void cut_pack_is_refused_inside_its_bytes(void)
{
	uint64_t seed = 11;
	size_t size;
	uint8_t *bytes = random_pack(&seed, two_shapes, 2, &size);
	struct doodle_pack pack;

	CHECK(doodle_pack_open(&pack, bytes, size));
	for (size_t length = 0; length < size; length++) {
		/* A block of no bytes may be NULL, which the code must not read either. */
		uint8_t *prefix = malloc(length);
		bool opened;

		CHECK(prefix != NULL || length == 0);
		if (length != 0) {
			memcpy(prefix, bytes, length);
		}
		opened = doodle_pack_open(&pack, prefix, length);
		free(prefix);
		CHECK(!opened);
	}
	CHECK(!doodle_pack_open(&pack, NULL, 0));
	release();
}

static void changed_pack_is_refused_or_paints_inside_its_buffers(void)
{
	uint64_t seed = 12;
	size_t size;
	uint8_t *bytes = random_pack(&seed, two_shapes, 2, &size);
	uint8_t *changed = take(size);
	size_t refused = 0;
	size_t opened = 0;

	memcpy(changed, bytes, size);
	for (size_t at = 0; at < size; at++) {
		for (int round = 0; round < 3; round++) {
			/* One bit, the byte with all bits turned, and any other byte. */
			const uint8_t other = (uint8_t)(round == 0   ? 1 << (at % 8)
							: round == 1 ? 0xff
								     : test_between(&seed, 1, 255));
			struct doodle_pack pack;

			changed[at] = bytes[at] ^ other;
			if (!doodle_pack_open(&pack, changed, size)) {
				refused += 1;
				continue;
			}
			opened += 1;
			for (size_t index = 0; index < pack.count; index++) {
				struct doodle_painting painting;
				uint8_t *pixels;

				CHECK(doodle_pack_painting(&pack, index, &painting));
				pixels = exact(painting.width * painting.height * 2);
				paint(&painting, pixels, painting.width);
				free(pixels);
			}
		}
		changed[at] = bytes[at];
	}
	/* The test means little unless both happen often. */
	CHECK(refused > 200);
	CHECK(opened > 200);
	release();
}

static bool paints_as_measured(const struct doodle_pack *pack, size_t index)
{
	struct doodle_painting painting;
	uint8_t *pixels;
	bool same;

	if (!doodle_pack_painting(pack, index, &painting)) {
		return false;
	}
	pixels = exact(painting.width * painting.height * 2);
	same = paint(&painting, pixels, painting.width) == painting.crc;
	free(pixels);
	return same;
}

/* The pack of the game, or NULL when the test does not run in the folder of the Makefile. */
static uint8_t *real_pack(size_t *size)
{
	unsigned char *file = test_read("data/pictures.bin", size);
	uint8_t *bytes;

	if (file == NULL) {
		return NULL;
	}
	/* The file comes with one byte of room after it, which the pack must not need. */
	bytes = exact(*size);
	memcpy(bytes, file, *size);
	free(file);
	return bytes;
}

static void painter_gives_measured_pictures(void)
{
	size_t size = 0;
	uint8_t *bytes = real_pack(&size);
	struct doodle_pack pack = {0};
	size_t same = 0;

	CHECK(bytes != NULL);
	if (doodle_pack_open(&pack, bytes, size)) {
		for (size_t index = 0; index < pack.count; index++) {
			same += paints_as_measured(&pack, index);
		}
	}
	free(bytes);
	CHECK(pack.count != 0);
	CHECK_EQUAL(pack.count, same);
}

static void changed_network_gives_another_picture(void)
{
	size_t size = 0;
	uint8_t *bytes = real_pack(&size);
	struct doodle_pack pack = {0};
	size_t caught = 0;

	CHECK(bytes != NULL);
	if (doodle_pack_open(&pack, bytes, size)) {
		for (size_t index = 0; index < pack.count; index++) {
			struct doodle_painting painting;
			struct doodle_pack changed;
			uint8_t *sign;

			if (!doodle_pack_painting(&pack, index, &painting)) {
				break;
			}
			/* The score of the first colour turns around, which no picture hides: a
			 * weight may belong to a unit that the picture does not use. */
			sign = writable(bytes, painting.layers[painting.count - 1].multiplier) + 3;
			*sign ^= 0x80;
			caught += !doodle_pack_open(&changed, bytes, size) ||
				  !paints_as_measured(&changed, index);
			*sign ^= 0x80;
		}
	}
	free(bytes);
	CHECK(pack.count != 0);
	CHECK_EQUAL(pack.count, caught);
}

int main(void)
{
	RUN(pack_names_its_pictures, "a pack names its pictures, and other bytes are refused");
	RUN(wrong_number_is_refused,
	    "a pack with one wrong number in a picture, a table or an entry is refused");
	RUN(network_too_large_for_the_painter_is_refused,
	    "a pack with a network that the painter has no room for, or that paints nothing, is "
	    "refused");
	RUN(entry_outside_its_list_is_refused,
	    "a pack that names a table or a picture after the last one is refused");
	RUN(name_of_24_bytes_ends_as_a_text,
	    "a name of 24 bytes, which has no zero byte in the pack, ends as a text");
	RUN(painter_equals_plain_formulas,
	    "the painter gives the picture of the plain formulas for every size, factor and depth");
	RUN(largest_network_and_longest_rows_fit,
	    "the largest network and the longest rows of the grid fit the painter");
	RUN(score_stops_at_16_bits, "a score past 16 bits counts as the last score of 16 bits");
	RUN(limits_of_the_format_equal_plain_formulas,
	    "numbers at the limits of the format give the picture of the plain formulas");
	RUN(step_paints_completed_rows, "each step paints the rows that one more row of the grid "
					"completes, at their place in a wider buffer");
	RUN(stopped_painter_paints_nothing_more, "a stopped painter paints nothing more");
	RUN(painter_works_from_its_own_copy, "the painter works from its own copy of the network, "
					     "since the memory of the pack is slow to read");
	RUN(too_high_or_too_many_shares_is_refused,
	    "a pack with a picture too high for the painter, or with too long a table of shares, "
	    "is refused");
	RUN(cut_pack_is_refused_inside_its_bytes,
	    "a pack that is cut short at any byte is refused without a read outside its bytes");
	RUN(changed_pack_is_refused_or_paints_inside_its_buffers,
	    "a pack with one changed byte is refused, or its pictures paint inside their buffers");
	RUN(painter_gives_measured_pictures,
	    "the painter gives the pictures that the trainer measured");
	RUN(changed_network_gives_another_picture,
	    "one changed byte in the network of a picture gives another picture than the trainer "
	    "measured, or no pack");
	release();
	return test_result("painter");
}
