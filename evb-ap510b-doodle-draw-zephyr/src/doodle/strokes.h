#ifndef DOODLE_STROKES_H
#define DOODLE_STROKES_H

#include <stddef.h>
#include <stdint.h>

#include "picture.h"

/*
 * A drawing as text: one stroke on each line, as x,y points with spaces between them, in pixels of
 * the canvas. A line that starts with # is a note. The PC tool guesses such a file, and a test
 * image draws one without a finger.
 */

/* Returns NULL and fills the drawing, or says what is wrong with the text. */
const char *doodle_strokes_parse(const char *text, size_t length, struct doodle_point *points,
				 size_t point_limit, uint16_t *ends, size_t stroke_limit,
				 struct doodle_drawing *drawing);

#endif
