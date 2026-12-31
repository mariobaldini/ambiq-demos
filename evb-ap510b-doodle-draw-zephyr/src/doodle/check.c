#include "check.h"

#include "crc.h"
#include "scores.h"

size_t doodle_check_store(uint8_t *out, size_t room, uint16_t class,
			  const struct doodle_drawing *drawing)
{
	size_t size = 3;
	size_t first = 0;

	if (drawing->stroke_count > DOODLE_CHECK_STROKES ||
	    drawing->point_count > DOODLE_CHECK_POINTS ||
	    room < 3 + drawing->stroke_count + 2 * drawing->point_count) {
		return 0;
	}
	out[0] = (uint8_t)(class & 255);
	out[1] = (uint8_t)(class >> 8);
	out[2] = (uint8_t)drawing->stroke_count;
	for (size_t stroke = 0; stroke < drawing->stroke_count; stroke++) {
		const struct doodle_point *points = drawing->points + first;
		size_t length = drawing->ends[stroke] - first;

		first = drawing->ends[stroke];
		if (length > 255) {
			return 0;
		}
		out[size] = (uint8_t)length;
		size += 1;
		for (size_t at = 0; at < length; at++) {
			if (points[at].x < 0 || points[at].x > 255 || points[at].y < 0 ||
			    points[at].y > 255) {
				return 0;
			}
			out[size + at] = (uint8_t)points[at].x;
			out[size + length + at] = (uint8_t)points[at].y;
		}
		size += 2 * length;
	}
	return size;
}

bool doodle_check_load(const uint8_t *bytes, size_t count,
		       struct doodle_point points[DOODLE_CHECK_POINTS],
		       uint16_t ends[DOODLE_CHECK_STROKES], struct doodle_sample *sample)
{
	size_t size = 3;
	size_t held = 0;
	size_t strokes;

	if (count < 3 || bytes[2] > DOODLE_CHECK_STROKES) {
		return false;
	}
	strokes = bytes[2];
	for (size_t stroke = 0; stroke < strokes; stroke++) {
		size_t length;

		if (size == count) {
			return false;
		}
		length = bytes[size];
		size += 1;
		if (count - size < 2 * length || DOODLE_CHECK_POINTS - held < length) {
			return false;
		}
		for (size_t at = 0; at < length; at++) {
			points[held + at].x = bytes[size + at];
			points[held + at].y = bytes[size + length + at];
		}
		size += 2 * length;
		held += length;
		ends[stroke] = (uint16_t)held;
	}
	sample->class = (uint16_t)(bytes[0] | bytes[1] << 8);
	sample->drawing = (struct doodle_drawing){points, held, ends, strokes};
	sample->size = size;
	return true;
}

void doodle_check_begin(struct doodle_check *check, const uint8_t *samples, size_t size)
{
	check->rest = samples;
	check->left = size;
	check->report = (struct doodle_report){0};
	check->crc = DOODLE_CRC32_START;
}

bool doodle_check_step(struct doodle_check *check, const struct doodle_net *net,
		       const uint8_t *weights, const struct doodle_net_buffers *buffers)
{
	struct doodle_sample sample;
	struct doodle_guess guesses[3];

	if (!doodle_check_load(check->rest, check->left, check->points, check->ends, &sample)) {
		return false;
	}
	check->rest += sample.size;
	check->left -= sample.size;
	doodle_picture_render(&sample.drawing, check->scratch, check->seen);
	doodle_net_infer(net, weights, check->seen, buffers, check->raw);
	for (size_t at = 0; at < net->outputs; at++) {
		uint32_t score = (uint32_t)check->raw[at];
		const uint8_t word[4] = {(uint8_t)score, (uint8_t)(score >> 8),
					 (uint8_t)(score >> 16), (uint8_t)(score >> 24)};

		check->crc = doodle_crc32_update(check->crc, word, sizeof(word));
	}
	doodle_scores_rank(check->raw, net->outputs, guesses);
	check->report.drawings += 1;
	check->report.first += guesses[0].class == sample.class;
	for (size_t place = 0; place < 3; place++) {
		check->report.third += guesses[place].class == sample.class;
	}
	check->report.digest = doodle_crc32_end(check->crc);
	return true;
}
