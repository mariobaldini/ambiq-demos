#ifndef DOODLE_LINES_H
#define DOODLE_LINES_H

#include <stddef.h>

#include "picture.h"

/* The long and nearly straight strokes of a drawing with two strokes or more. */
size_t doodle_lines_count(const struct doodle_drawing *drawing);

#endif
