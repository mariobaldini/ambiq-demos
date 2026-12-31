#include "gallery.h"

#include "crc.h"

bool doodle_gallery_init(struct doodle_gallery *gallery, const uint8_t *pack, size_t size,
			 struct doodle_frame whole, struct doodle_frame small)
{
	gallery->whole = whole;
	gallery->small = small;
	gallery->growing = DOODLE_SHOW_NONE;
	gallery->brush.row = 0;
	gallery->brush.rows = 0;
	return doodle_pack_open(&gallery->pack, pack, size);
}

static bool fits(const struct doodle_painting *painting, const struct doodle_frame *frame)
{
	return painting->width == frame->width && painting->height == frame->height;
}

enum doodle_show doodle_gallery_start(struct doodle_gallery *gallery, const char *name,
				      uint16_t per_mille)
{
	struct doodle_painting painting;
	int index;

	doodle_gallery_stop(gallery);
	index = doodle_pack_find(&gallery->pack, name);
	if (index < 0 || !doodle_pack_painting(&gallery->pack, (size_t)index, &painting)) {
		return DOODLE_SHOW_NONE;
	}
	if (fits(&painting, &gallery->whole)) {
		if (per_mille < DOODLE_GALLERY_SURE) {
			return DOODLE_SHOW_NONE;
		}
		gallery->growing = DOODLE_SHOW_WHOLE;
	} else if (fits(&painting, &gallery->small)) {
		gallery->growing = DOODLE_SHOW_SMALL;
	} else {
		return DOODLE_SHOW_NONE;
	}
	doodle_painter_begin(&gallery->brush, &painting);
	return gallery->growing;
}

bool doodle_gallery_more(struct doodle_gallery *gallery, struct doodle_rows *rows)
{
	const struct doodle_frame *frame =
		gallery->growing == DOODLE_SHOW_WHOLE ? &gallery->whole : &gallery->small;

	if (gallery->growing == DOODLE_SHOW_NONE) {
		return false;
	}
	while (doodle_painter_step(&gallery->brush, frame->pixels, frame->width, NULL, rows)) {
		/* The first row of the grid completes no row of the picture. */
		if (rows->count != 0) {
			return true;
		}
	}
	gallery->growing = DOODLE_SHOW_NONE;
	return false;
}

bool doodle_gallery_painting(const struct doodle_gallery *gallery)
{
	return gallery->growing != DOODLE_SHOW_NONE && doodle_painter_painting(&gallery->brush);
}

void doodle_gallery_stop(struct doodle_gallery *gallery)
{
	doodle_painter_stop(&gallery->brush);
	gallery->growing = DOODLE_SHOW_NONE;
}

bool doodle_gallery_as_trained(struct doodle_gallery *gallery, size_t index)
{
	struct doodle_painting painting;
	struct doodle_rows rows;
	const struct doodle_frame *frame;
	uint32_t crc = DOODLE_CRC32_START;

	doodle_gallery_stop(gallery);
	if (index >= gallery->pack.count ||
	    !doodle_pack_painting(&gallery->pack, index, &painting)) {
		return false;
	}
	if (fits(&painting, &gallery->whole)) {
		frame = &gallery->whole;
	} else if (fits(&painting, &gallery->small)) {
		frame = &gallery->small;
	} else {
		return false;
	}
	doodle_painter_begin(&gallery->brush, &painting);
	while (doodle_painter_step(&gallery->brush, frame->pixels, frame->width, &crc, &rows)) {
	}
	return doodle_crc32_end(crc) == painting.crc;
}

static bool reaches(const struct doodle_area *area, int32_t x, int32_t y, int32_t reach)
{
	return x >= area->x - reach && x < area->x + area->width + reach && y >= area->y - reach &&
	       y < area->y + area->height + reach;
}

/* The places along the strokes, one for each pixel of length, that lie in reach of the area. */
static uint32_t inked(const struct doodle_drawing *drawing, const struct doodle_area *area,
		      int32_t reach)
{
	uint32_t count = 0;
	size_t first = 0;

	for (size_t stroke = 0; stroke < drawing->stroke_count; stroke++) {
		const size_t end = drawing->ends[stroke];

		for (size_t at = first; at < end; at++) {
			const struct doodle_point to = drawing->points[at];
			const struct doodle_point from = at == first ? to : drawing->points[at - 1];
			const int32_t across = to.x - from.x;
			const int32_t down = to.y - from.y;
			const int32_t wide = across < 0 ? -across : across;
			const int32_t high = down < 0 ? -down : down;
			const int32_t steps = wide > high ? wide : high;

			if (steps == 0) {
				count += at == first && reaches(area, to.x, to.y, reach);
				continue;
			}
			for (int32_t step = 1; step <= steps; step++) {
				count += reaches(area, from.x + across * step / steps,
						 from.y + down * step / steps, reach);
			}
			count += at == first + 1 && reaches(area, from.x, from.y, reach);
		}
		first = end;
	}
	return count;
}

size_t doodle_gallery_free_corner(const struct doodle_drawing *drawing,
				  const struct doodle_area *corners, size_t count, int16_t reach)
{
	size_t best = 0;
	uint32_t least = UINT32_MAX;

	for (size_t corner = 0; corner < count; corner++) {
		const uint32_t hidden = inked(drawing, &corners[corner], reach);

		if (hidden < least) {
			least = hidden;
			best = corner;
		}
	}
	return best;
}
