#include "painter.h"

#include <string.h>

#include "crc.h"
#include "kernels.h"

/* A sum is its bias and at most 64 weights times values of 8 bits each, so it stays far inside 32
 * bits. */
#define MOST_BIAS ((int32_t)1 << 30)

#define HEAD_BYTES  16
#define ENTRY_BYTES 40
#define NAME_BYTES  24

_Static_assert(DOODLE_PACK_NAME_BYTES == NAME_BYTES + 1,
	       "painter.h: set DOODLE_PACK_NAME_BYTES to the 24 bytes of a name and one zero byte");

struct reader {
	const uint8_t *bytes;
	size_t size;
	size_t at;
};

static const uint8_t *take(struct reader *reader, size_t count)
{
	const uint8_t *list;

	if (reader->at > reader->size || count > reader->size - reader->at) {
		return NULL;
	}
	list = reader->bytes + reader->at;
	reader->at += count;
	return list;
}

/* The pack pads each list to four bytes. */
static const uint8_t *padded(struct reader *reader, size_t count)
{
	const uint8_t *list = take(reader, count);

	if (list == NULL || take(reader, (4 - count % 4) % 4) == NULL) {
		return NULL;
	}
	return list;
}

static uint32_t u16_at(const uint8_t *bytes)
{
	return (uint32_t)bytes[0] | (uint32_t)bytes[1] << 8;
}

static uint32_t u32_at(const uint8_t *bytes)
{
	return u16_at(bytes) | u16_at(bytes + 2) << 16;
}

static int32_t i32_at(const uint8_t *bytes, size_t index)
{
	return (int32_t)u32_at(bytes + 4 * index);
}

static size_t nodes(const struct doodle_painting *painting, size_t length)
{
	return (length - 1 + painting->factor - 1) / painting->factor + 1;
}

static bool read_layer(struct reader *record, struct doodle_painting_layer *layer, size_t inputs,
		       size_t wanted, bool last)
{
	const uint8_t *counts = take(record, 4);

	if (counts == NULL) {
		return false;
	}
	layer->inputs = u16_at(counts);
	layer->outputs = u16_at(counts + 2);
	if (layer->inputs != inputs || layer->outputs == 0 || layer->outputs > wanted ||
	    (last && layer->outputs != wanted)) {
		return false;
	}
	layer->bias = take(record, 4 * layer->outputs);
	if (layer->bias == NULL) {
		return false;
	}
	for (size_t unit = 0; unit < layer->outputs; unit++) {
		const int32_t bias = i32_at(layer->bias, unit);

		if (bias > MOST_BIAS || bias < -MOST_BIAS) {
			return false;
		}
	}
	layer->multiplier = take(record, 4 * layer->outputs);
	layer->shift = padded(record, layer->outputs);
	if (layer->multiplier == NULL || layer->shift == NULL) {
		return false;
	}
	for (size_t unit = 0; unit < layer->outputs; unit++) {
		if (layer->shift[unit] > 62) {
			return false;
		}
	}
	layer->weights = padded(record, layer->outputs * layer->inputs);
	return layer->weights != NULL;
}

static bool read_waves(const struct doodle_pack *pack, size_t index, size_t steps,
		       const uint8_t **sines, const uint8_t **cosines)
{
	struct reader entry = {pack->bytes, pack->size,
			       HEAD_BYTES + pack->count * ENTRY_BYTES + index * 8};
	struct reader values = {pack->bytes, pack->size, 0};
	const uint8_t *numbers;

	if (index >= pack->tables) {
		return false;
	}
	numbers = take(&entry, 8);
	if (numbers == NULL || u16_at(numbers) != steps) {
		return false;
	}
	values.at = u32_at(numbers + 4);
	*sines = take(&values, 2 * steps);
	*cosines = take(&values, 2 * steps);
	return *sines != NULL && *cosines != NULL;
}

static bool read_shares(const struct doodle_pack *pack, size_t index,
			struct doodle_painting *painting)
{
	struct reader entry = {pack->bytes, pack->size,
			       HEAD_BYTES + pack->count * ENTRY_BYTES + pack->tables * 8 +
				       index * 8};
	struct reader values = {pack->bytes, pack->size, 0};
	const uint8_t *numbers;

	if (index >= pack->softmaxes) {
		return false;
	}
	numbers = take(&entry, 8);
	if (numbers == NULL) {
		return false;
	}
	painting->gaps = u16_at(numbers + 2);
	if (u16_at(numbers) != painting->factor || painting->gaps == 0 ||
	    painting->gaps > DOODLE_PAINTER_SHARES) {
		return false;
	}
	values.at = u32_at(numbers + 4);
	painting->softmax = take(&values, 2 * painting->gaps);
	return painting->softmax != NULL;
}

bool doodle_pack_painting(const struct doodle_pack *pack, size_t index,
			  struct doodle_painting *painting)
{
	struct reader entry = {pack->bytes, pack->size, 0};
	struct reader record = {pack->bytes, pack->size, 0};
	struct doodle_painting result = {0};
	const uint8_t *numbers;
	size_t inputs;

	if (index >= pack->count) {
		return false;
	}
	entry.at = HEAD_BYTES + index * ENTRY_BYTES + NAME_BYTES;
	numbers = take(&entry, 12);
	if (numbers == NULL) {
		return false;
	}
	record.at = u32_at(numbers);
	record.bytes = take(&record, u32_at(numbers + 4));
	if (record.bytes == NULL) {
		return false;
	}
	record.size = u32_at(numbers + 4);
	record.at = 0;
	result.crc = u32_at(numbers + 8);

	numbers = take(&record, 16);
	if (numbers == NULL) {
		return false;
	}
	result.width = u16_at(numbers);
	result.height = u16_at(numbers + 2);
	result.factor = numbers[4];
	result.waves = numbers[5];
	result.colours = numbers[6];
	result.count = numbers[7];
	if (result.width < 2 || result.height < 2 ||
	    (result.factor != 1 && result.factor != 2 && result.factor != 4)) {
		return false;
	}
	if (result.waves == 0 || result.waves > DOODLE_PAINTER_WAVES || result.colours < 2 ||
	    result.colours > DOODLE_PAINTER_COLOURS) {
		return false;
	}
	if (result.count < 2 || result.count > DOODLE_PAINTER_LAYERS) {
		return false;
	}
	if (nodes(&result, result.width) > DOODLE_PAINTER_NODES ||
	    nodes(&result, result.height) > DOODLE_PAINTER_NODES) {
		return false;
	}
	result.palette = padded(&record, 3 * result.colours);
	if (result.palette == NULL) {
		return false;
	}
	inputs = 4 * result.waves;
	for (size_t place = 0; place < result.count; place++) {
		const bool last = place + 1 == result.count;

		if (!read_layer(&record, &result.layers[place], inputs,
				last ? result.colours : DOODLE_PAINTER_UNITS, last)) {
			return false;
		}
		inputs = result.layers[place].outputs;
	}
	result.periods[0] = 2 * (nodes(&result, result.width) - 1);
	result.periods[1] = 2 * (nodes(&result, result.height) - 1);
	if (!read_waves(pack, u16_at(numbers + 8), result.periods[0] / 2, &result.sines[0],
			&result.cosines[0]) ||
	    !read_waves(pack, u16_at(numbers + 10), result.periods[1] / 2, &result.sines[1],
			&result.cosines[1]) ||
	    !read_shares(pack, u16_at(numbers + 12), &result)) {
		return false;
	}
	*painting = result;
	return true;
}

bool doodle_pack_open(struct doodle_pack *pack, const uint8_t *bytes, size_t size)
{
	struct reader reader = {bytes, size, 0};
	struct doodle_pack opened = {bytes, size, 0, 0, 0};
	struct doodle_painting painting;
	const uint8_t *mark = take(&reader, 8);
	const uint8_t *counts = take(&reader, 6);

	if (mark == NULL || counts == NULL || memcmp(mark, "DOODLEP1", 8) != 0) {
		return false;
	}
	opened.count = u16_at(counts);
	opened.tables = u16_at(counts + 2);
	opened.softmaxes = u16_at(counts + 4);
	for (size_t index = 0; index < opened.count; index++) {
		if (!doodle_pack_painting(&opened, index, &painting)) {
			return false;
		}
	}
	*pack = opened;
	return true;
}

void doodle_pack_label(const struct doodle_pack *pack, size_t index,
		       char name[DOODLE_PACK_NAME_BYTES])
{
	size_t length = 0;

	if (index < pack->count) {
		const uint8_t *from = pack->bytes + HEAD_BYTES + index * ENTRY_BYTES;

		while (length < NAME_BYTES && from[length] != 0) {
			length++;
		}
		memcpy(name, from, length);
	}
	name[length] = 0;
}

int doodle_pack_find(const struct doodle_pack *pack, const char *name)
{
	char label[DOODLE_PACK_NAME_BYTES];

	for (size_t index = 0; index < pack->count; index++) {
		doodle_pack_label(pack, index, label);
		if (strcmp(label, name) == 0) {
			return (int)index;
		}
	}
	return -1;
}

static inline int64_t scaled(int32_t sum, int32_t multiplier, uint8_t shift)
{
	const int64_t half = shift == 0 ? 0 : (int64_t)1 << (shift - 1);

	/* Two values of 32 bits and the half of at most 62 bits stay inside 64 bits. The compilers
	 * of the PC and of the board keep the sign in this shift, as the trainer does. */
	return ((int64_t)sum * multiplier + half) >> shift;
}

static inline int64_t between(int64_t value, int64_t low, int64_t high)
{
	return value < low ? low : value > high ? high : value;
}

void doodle_painter_begin(struct doodle_painter *painter, const struct doodle_painting *painting)
{
	const size_t waves = painting->waves;
	const size_t units = painting->layers[0].outputs;
	const size_t places = nodes(painting, painting->width);
	size_t used = 0;

	painter->painting = *painting;
	painter->row = 0;
	painter->rows = nodes(painting, painting->height);
	for (size_t index = 0; index < painting->count; index++) {
		const struct doodle_painting_layer *layer = &painting->layers[index];

		for (size_t unit = 0; unit < layer->outputs; unit++) {
			const uint8_t *row = layer->weights + unit * layer->inputs;
			int32_t start = i32_at(layer->bias, unit);

			painter->multipliers[index][unit] = i32_at(layer->multiplier, unit);
			painter->shifts[index][unit] = layer->shift[unit];
			if (index == 0) {
				memcpy(painter->first[unit], row, layer->inputs);
			} else {
				int8_t *own = painter->weights + used + unit * layer->inputs;

				memcpy(own, row, layer->inputs);
				for (size_t at = 0; at < layer->inputs; at++) {
					start += 128 * own[at];
				}
			}
			painter->starts[index][unit] = start;
		}
		if (index != 0) {
			used += layer->outputs * layer->inputs;
		}
	}
	for (size_t gap = 0; gap < painting->gaps; gap++) {
		painter->shares[gap] = (uint16_t)u16_at(painting->softmax + 2 * gap);
	}
	memcpy(painter->palette, painting->palette, 3 * painting->colours);
	for (size_t at = 0; at < painting->periods[1]; at++) {
		painter->down[0][at] = (int8_t)(painting->sines[1][at] - 128);
		painter->down[1][at] = (int8_t)(painting->cosines[1][at] - 128);
	}
	for (size_t place = 0; place < places; place++) {
		int32_t here[2 * DOODLE_PAINTER_WAVES];

		for (size_t wave = 0; wave < waves; wave++) {
			const size_t at = (place << wave) % painting->periods[0];

			here[wave] = painting->sines[0][at] - 128;
			here[waves + wave] = painting->cosines[0][at] - 128;
		}
		for (size_t unit = 0; unit < units; unit++) {
			int32_t sum = 0;

			for (size_t at = 0; at < 2 * waves; at++) {
				sum += painter->first[unit][at] * here[at];
			}
			painter->columns[place][unit] = sum;
		}
	}
}

bool doodle_painter_painting(const struct doodle_painter *painter)
{
	return painter->row < painter->rows;
}

void doodle_painter_stop(struct doodle_painter *painter)
{
	painter->row = painter->rows;
}

static void score_row(struct doodle_painter *painter, size_t row)
{
	const struct doodle_painting *painting = &painter->painting;
	const size_t waves = painting->waves;
	const size_t units = painting->layers[0].outputs;
	const size_t places = nodes(painting, painting->width);
	int32_t here[2 * DOODLE_PAINTER_WAVES];
	int32_t downs[DOODLE_PAINTER_UNITS];
	int8_t values[2][DOODLE_PAINTER_UNITS];
	int32_t sums[DOODLE_PAINTER_UNITS];

	for (size_t wave = 0; wave < waves; wave++) {
		const size_t at = (row << wave) % painting->periods[1];

		here[wave] = painter->down[0][at];
		here[waves + wave] = painter->down[1][at];
	}
	for (size_t unit = 0; unit < units; unit++) {
		const int8_t *weights = painter->first[unit] + 2 * waves;
		int32_t sum = painter->starts[0][unit];

		for (size_t at = 0; at < 2 * waves; at++) {
			sum += weights[at] * here[at];
		}
		downs[unit] = sum;
	}
	for (size_t place = 0; place < places; place++) {
		int16_t *scores = painter->scores[row % 2][place];
		size_t used = 0;

		for (size_t unit = 0; unit < units; unit++) {
			const int32_t sum = downs[unit] + painter->columns[place][unit];
			const int64_t value = scaled(sum, painter->multipliers[0][unit],
						     painter->shifts[0][unit]);

			values[0][unit] = (int8_t)(between(value, 0, 255) - 128);
		}
		for (size_t index = 1; index < painting->count; index++) {
			const struct doodle_painting_layer *layer = &painting->layers[index];
			const struct doodle_dense dense = {
				.weights = painter->weights + used,
				.values = values[(index - 1) % 2],
				.starts = painter->starts[index],
				.sums = sums,
				.inputs = (uint32_t)layer->inputs,
				.outputs = (uint32_t)layer->outputs,
			};

			doodle_dense(&dense);
			used += layer->inputs * layer->outputs;
			for (size_t unit = 0; unit < layer->outputs; unit++) {
				const int64_t value =
					scaled(sums[unit], painter->multipliers[index][unit],
					       painter->shifts[index][unit]);

				if (index + 1 == painting->count) {
					scores[unit] =
						(int16_t)between(value, INT16_MIN, INT16_MAX);
				} else {
					values[index % 2][unit] =
						(int8_t)(between(value, 0, 255) - 128);
				}
			}
		}
	}
}

static inline uint32_t nearest(uint32_t channel, uint32_t top)
{
	return (channel * top * 2 + 255) / 510;
}

/* The row `y` of the picture lies `rest` pixels below the row `upper` of the grid. */
static void paint_row(const struct doodle_painter *painter, size_t y, size_t upper, size_t lower,
		      size_t rest, uint8_t *out, size_t stride, uint32_t *crc)
{
	const struct doodle_painting *painting = &painter->painting;
	const size_t factor = painting->factor;
	const size_t colours = painting->colours;
	const int16_t (*above)[DOODLE_PAINTER_COLOURS] = painter->scores[upper];
	const int16_t (*below)[DOODLE_PAINTER_COLOURS] = painter->scores[lower];
	uint8_t *pixels = out + y * stride * 2;

	for (size_t x = 0; x < painting->width; x++) {
		const size_t place = x / factor;
		const size_t over = x % factor;
		const size_t next = place + (over != 0 ? 1 : 0);
		const int32_t parts[4] = {
			(int32_t)((factor - rest) * (factor - over)),
			(int32_t)((factor - rest) * over),
			(int32_t)(rest * (factor - over)),
			(int32_t)(rest * over),
		};
		int32_t blended[DOODLE_PAINTER_COLOURS];
		int32_t best = INT32_MIN;
		uint32_t total = 0;
		uint32_t mixed[3] = {0, 0, 0};
		uint8_t channels[3];
		uint32_t pixel;

		for (size_t colour = 0; colour < colours; colour++) {
			blended[colour] =
				parts[0] * above[place][colour] + parts[1] * above[next][colour] +
				parts[2] * below[place][colour] + parts[3] * below[next][colour];
			if (blended[colour] > best) {
				best = blended[colour];
			}
		}
		for (size_t colour = 0; colour < colours; colour++) {
			const size_t gap = (size_t)(best - blended[colour]);
			uint32_t share;

			if (gap >= painting->gaps) {
				continue;
			}
			share = painter->shares[gap];
			total += share;
			for (size_t channel = 0; channel < 3; channel++) {
				mixed[channel] += share * painter->palette[colour][channel];
			}
		}
		for (size_t channel = 0; channel < 3; channel++) {
			channels[channel] =
				(uint8_t)((mixed[channel] + total / 2) / (total == 0 ? 1 : total));
		}
		if (crc != NULL) {
			*crc = doodle_crc32_update(*crc, channels, 3);
		}
		/* The nearest of the 32 or 64 steps of each channel, as the paper of the canvas
		 * takes its colour: a background in the colour of the paper then is the paper. */
		pixel = nearest(channels[0], 31) << 11 | nearest(channels[1], 63) << 5 |
			nearest(channels[2], 31);
		pixels[2 * x] = (uint8_t)(pixel & 0xff);
		pixels[2 * x + 1] = (uint8_t)(pixel >> 8);
	}
}

bool doodle_painter_step(struct doodle_painter *painter, uint8_t *out, size_t stride, uint32_t *crc,
			 struct doodle_rows *rows)
{
	const size_t row = painter->row;
	const size_t factor = painter->painting.factor;
	const size_t height = painter->painting.height;
	struct doodle_rows painted = {(row == 0 ? 0 : row - 1) * factor, 0};

	if (!doodle_painter_painting(painter)) {
		return false;
	}
	score_row(painter, row);
	painter->row += 1;
	if (row != 0) {
		const size_t end = row * factor < height ? row * factor : height;

		for (size_t y = painted.first; y < end; y++) {
			paint_row(painter, y, (row - 1) % 2, row % 2, y - painted.first, out,
				  stride, crc);
			painted.count += 1;
		}
	}
	/* The last row of the grid is a row of the picture when the height leaves no rest. */
	if (row + 1 == painter->rows && row * factor < height) {
		paint_row(painter, row * factor, row % 2, row % 2, 0, out, stride, crc);
		painted.count += 1;
	}
	*rows = painted;
	return true;
}
