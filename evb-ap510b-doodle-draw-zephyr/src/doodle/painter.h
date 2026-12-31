#ifndef DOODLE_PAINTER_H
#define DOODLE_PAINTER_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/*
 * Paints a picture from a small network of its own. The network gives each place of a coarse grid
 * one score for each colour of a small palette. Between the places the scores are blended, and a
 * pixel is the palette mixed by the softmax of its scores. `tools/paint.py` trains the networks,
 * packs them and paints the same bytes on the PC.
 */

/* Places in one row of the grid. */
#define DOODLE_PAINTER_NODES   200
#define DOODLE_PAINTER_UNITS   64
#define DOODLE_PAINTER_COLOURS 8
#define DOODLE_PAINTER_LAYERS  4
#define DOODLE_PAINTER_WAVES   8
/* Gaps below the best score that still have a share of the colour, for the largest factor. */
#define DOODLE_PAINTER_SHARES  (144 * 4 * 4)
/* A name in the pack has up to 24 bytes, and a text of it ends with a zero byte. */
#define DOODLE_PACK_NAME_BYTES 25

struct doodle_painting_layer {
	size_t inputs;
	size_t outputs;
	/* 32 bits for each output, low byte first. */
	const uint8_t *bias;
	const uint8_t *multiplier;
	const uint8_t *shift;
	/* One row of `inputs` signed bytes for each output. */
	const uint8_t *weights;
};

/* One picture of a pack: the network that paints it. */
struct doodle_painting {
	size_t width;
	size_t height;
	/* Pixels from one place of the grid to the next. */
	size_t factor;
	size_t waves;
	size_t colours;
	size_t count;
	struct doodle_painting_layer layers[DOODLE_PAINTER_LAYERS];
	/* Across, then down: one period of the slowest wave, a byte for each half step of the grid.
	 */
	const uint8_t *sines[2];
	const uint8_t *cosines[2];
	size_t periods[2];
	/* 16 bits for each gap below the best score, low byte first. */
	const uint8_t *softmax;
	size_t gaps;
	const uint8_t *palette;
	/* The CRC-32 of the painted picture as three bytes for each pixel, which the trainer
	 * measured. */
	uint32_t crc;
};

struct doodle_pack {
	const uint8_t *bytes;
	size_t size;
	size_t count;
	size_t tables;
	size_t softmaxes;
};

/* Checks every picture, so `doodle_pack_painting` cannot meet a broken one later. False: no pack.
 */
bool doodle_pack_open(struct doodle_pack *pack, const uint8_t *bytes, size_t size);
void doodle_pack_label(const struct doodle_pack *pack, size_t index,
		       char name[DOODLE_PACK_NAME_BYTES]);
/* The place of the picture with this name, or -1. */
int doodle_pack_find(const struct doodle_pack *pack, const char *name);
bool doodle_pack_painting(const struct doodle_pack *pack, size_t index,
			  struct doodle_painting *painting);

struct doodle_rows {
	size_t first;
	size_t count;
};

/*
 * Paints one picture at a time, a few rows in each step, so the screen can show the picture while
 * it grows. It works from its own copy of the network, since the memory of the pack is slow to
 * read.
 */
struct doodle_painter {
	struct doodle_painting painting;
	int8_t first[DOODLE_PAINTER_UNITS][4 * DOODLE_PAINTER_WAVES];
	_Alignas(16) int8_t
		weights[(DOODLE_PAINTER_LAYERS - 1) * DOODLE_PAINTER_UNITS * DOODLE_PAINTER_UNITS];
	int32_t starts[DOODLE_PAINTER_LAYERS][DOODLE_PAINTER_UNITS];
	int32_t multipliers[DOODLE_PAINTER_LAYERS][DOODLE_PAINTER_UNITS];
	uint8_t shifts[DOODLE_PAINTER_LAYERS][DOODLE_PAINTER_UNITS];
	uint16_t shares[DOODLE_PAINTER_SHARES];
	uint8_t palette[DOODLE_PAINTER_COLOURS][3];
	int8_t down[2][2 * DOODLE_PAINTER_NODES];
	int32_t columns[DOODLE_PAINTER_NODES][DOODLE_PAINTER_UNITS];
	int16_t scores[2][DOODLE_PAINTER_NODES][DOODLE_PAINTER_COLOURS];
	/* The next row of the grid, and the count of its rows. Both are 0 when no picture is in
	 * work. */
	size_t row;
	size_t rows;
};

void doodle_painter_begin(struct doodle_painter *painter, const struct doodle_painting *painting);
bool doodle_painter_painting(const struct doodle_painter *painter);
void doodle_painter_stop(struct doodle_painter *painter);

/*
 * Works out one more row of the grid and paints the rows of the picture that it completes: RGB565
 * pixels, low byte first, `stride` pixels from one row to the next. It gives the painted rows, or
 * returns false when the picture was complete. `crc` may be NULL; otherwise it is a state of
 * `doodle_crc32_update` that takes the three bytes of each pixel in the order of the picture.
 */
bool doodle_painter_step(struct doodle_painter *painter, uint8_t *out, size_t stride, uint32_t *crc,
			 struct doodle_rows *rows);

#endif
