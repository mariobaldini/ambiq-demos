#ifndef DOODLE_GALLERY_H
#define DOODLE_GALLERY_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "painter.h"
#include "picture.h"

/*
 * The pictures that the game shows for its best guess: a small one in a corner of the canvas, or
 * one as large as the canvas, such as the logo of a written word. Both grow a few rows at a time,
 * so the game stays ready for the finger.
 */

/* A picture over the canvas hides the drawing, so the best guess needs this share of 1000. */
#define DOODLE_GALLERY_SURE 500

enum doodle_show {
	DOODLE_SHOW_NONE,
	DOODLE_SHOW_SMALL,
	DOODLE_SHOW_WHOLE,
};

/* RGB565 pixels, low byte first, with no gap between the rows. */
struct doodle_frame {
	uint8_t *pixels;
	uint16_t width;
	uint16_t height;
};

struct doodle_gallery {
	struct doodle_pack pack;
	struct doodle_painter brush;
	struct doodle_frame whole;
	struct doodle_frame small;
	enum doodle_show growing;
};

/* False when the bytes are no pack of pictures. */
bool doodle_gallery_init(struct doodle_gallery *gallery, const uint8_t *pack, size_t size,
			 struct doodle_frame whole, struct doodle_frame small);

/* Starts the picture of the best guess, if it has one of the two sizes, and says which grows. */
enum doodle_show doodle_gallery_start(struct doodle_gallery *gallery, const char *name,
				      uint16_t per_mille);

/* Paints the next rows of the picture and gives them, or returns false when none is in work. */
bool doodle_gallery_more(struct doodle_gallery *gallery, struct doodle_rows *rows);

bool doodle_gallery_painting(const struct doodle_gallery *gallery);
void doodle_gallery_stop(struct doodle_gallery *gallery);

/* The board and the PC print this count with the same words, so a script can compare them. */
#define DOODLE_GALLERY_REPORT "pictures %u of %u as on the PC"

/*
 * Paints one picture of the pack at once, into the frame of its size, and says whether it has the
 * pixels that the trainer measured.
 */
bool doodle_gallery_as_trained(struct doodle_gallery *gallery, size_t index);

struct doodle_area {
	int16_t x;
	int16_t y;
	uint16_t width;
	uint16_t height;
};

/*
 * The area where the small picture hides the least of the drawing, and the first of them when
 * several hide as little. `reach` is how far the ink reaches from the middle of a line.
 */
size_t doodle_gallery_free_corner(const struct doodle_drawing *drawing,
				  const struct doodle_area *corners, size_t count, int16_t reach);

#endif
