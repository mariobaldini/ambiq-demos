#ifndef DOODLE_CHECK_H
#define DOODLE_CHECK_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "net.h"
#include "picture.h"

#define DOODLE_CHECK_POINTS  512
#define DOODLE_CHECK_STROKES 64

/*
 * One stored drawing: its class in two bytes, its count of strokes, then for each stroke its count
 * of points, all x and all y.
 */
struct doodle_sample {
	uint16_t class;
	struct doodle_drawing drawing;
	size_t size;
};

/*
 * The points must lie between 0 and 255, and each stroke has at most 255 of them. Returns the bytes
 * of the drawing, or 0 when it does not fit.
 */
size_t doodle_check_store(uint8_t *out, size_t room, uint16_t class,
			  const struct doodle_drawing *drawing);

bool doodle_check_load(const uint8_t *bytes, size_t count,
		       struct doodle_point points[DOODLE_CHECK_POINTS],
		       uint16_t ends[DOODLE_CHECK_STROKES], struct doodle_sample *sample);

struct doodle_report {
	uint32_t drawings;
	uint32_t first;
	uint32_t third;
	uint32_t digest;
};

/* The board and the PC print their reports with the same words, so a script can compare them. */
#define DOODLE_CHECK_REPORT "%u drawings, first guess right %u, top three right %u, digest %x"

/* Two machines agree when their reports agree, because the digest covers every score. */
struct doodle_check {
	const uint8_t *rest;
	size_t left;
	struct doodle_report report;
	uint32_t crc;
	struct doodle_point points[DOODLE_CHECK_POINTS];
	uint16_t ends[DOODLE_CHECK_STROKES];
	uint8_t scratch[DOODLE_SCRATCH_BYTES];
	uint8_t seen[DOODLE_PICTURE_BYTES];
	int32_t raw[DOODLE_NET_MOST_OUTPUTS];
};

void doodle_check_begin(struct doodle_check *check, const uint8_t *samples, size_t size);

/* Guesses the next stored drawing. It returns false after the last one. */
bool doodle_check_step(struct doodle_check *check, const struct doodle_net *net,
		       const uint8_t *weights, const struct doodle_net_buffers *buffers);

#endif
