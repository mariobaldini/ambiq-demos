#include "strokes.h"

#include <stdbool.h>

#define NO_POINT  "a point is two numbers with a comma between them, such as 12,34"
#define TOO_LARGE "a number is larger than 32767"

static bool is_space(char byte)
{
	return byte == ' ' || byte == '\t' || byte == '\r';
}

static bool is_digit(char byte)
{
	return byte >= '0' && byte <= '9';
}

/* Reads the digits at `*at` and moves past them. */
static const char *number(const char *text, size_t length, size_t *at, int16_t *value)
{
	int32_t found = 0;

	if (*at == length || !is_digit(text[*at])) {
		return NO_POINT;
	}
	while (*at < length && is_digit(text[*at])) {
		found = found * 10 + (text[*at] - '0');
		if (found > INT16_MAX) {
			return TOO_LARGE;
		}
		*at += 1;
	}
	*value = (int16_t)found;
	return NULL;
}

const char *doodle_strokes_parse(const char *text, size_t length, struct doodle_point *points,
				 size_t point_limit, uint16_t *ends, size_t stroke_limit,
				 struct doodle_drawing *drawing)
{
	size_t held = 0;
	size_t strokes = 0;
	size_t first = 0;
	size_t at = 0;

	while (at < length) {
		const char *wrong;

		if (is_space(text[at])) {
			at += 1;
			continue;
		}
		if (text[at] == '#' && held == first) {
			while (at < length && text[at] != '\n') {
				at += 1;
			}
			continue;
		}
		if (text[at] == '\n') {
			at += 1;
			if (held != first) {
				ends[strokes] = (uint16_t)held;
				strokes += 1;
				first = held;
			}
			continue;
		}
		if (held == point_limit) {
			return "the drawing has more points than fit";
		}
		if (held == first && strokes == stroke_limit) {
			return "the drawing has more strokes than fit";
		}
		wrong = number(text, length, &at, &points[held].x);
		if (wrong != NULL) {
			return wrong;
		}
		if (at == length || text[at] != ',') {
			return NO_POINT;
		}
		at += 1;
		wrong = number(text, length, &at, &points[held].y);
		if (wrong != NULL) {
			return wrong;
		}
		if (at < length && !is_space(text[at]) && text[at] != '\n') {
			return NO_POINT;
		}
		held += 1;
	}
	if (held != first) {
		ends[strokes] = (uint16_t)held;
		strokes += 1;
	}
	*drawing = (struct doodle_drawing){points, held, ends, strokes};
	return NULL;
}
