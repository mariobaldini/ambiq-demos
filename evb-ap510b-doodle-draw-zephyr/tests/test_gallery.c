#include "crc.h"
#include "gallery.h"
#include "layout.h"
#include "model.h"
#include "test.h"

#define WIDTH  DOODLE_CANVAS_WIDTH
#define HEIGHT DOODLE_CANVAS_HEIGHT
#define SMALL  DOODLE_SMALL_SIDE

static uint8_t whole[WIDTH * HEIGHT * 2];
static uint8_t small[SMALL * SMALL * 2];
static struct doodle_gallery gallery;
static struct doodle_painter expected;
static uint8_t expected_pixels[WIDTH * HEIGHT * 2];
static unsigned char *pack_bytes;
static size_t pack_size;

static bool start(void)
{
	const struct doodle_frame over = {whole, WIDTH, HEIGHT};
	const struct doodle_frame corner = {small, SMALL, SMALL};

	if (pack_bytes == NULL) {
		pack_bytes = test_read("data/pictures.bin", &pack_size);
	}
	memset(whole, 0, sizeof(whole));
	memset(small, 0, sizeof(small));
	return pack_bytes != NULL &&
	       doodle_gallery_init(&gallery, pack_bytes, pack_size, over, corner);
}

/* The pixels of a picture as the painter gives them without the gallery. */
static bool paint_directly(const char *name, size_t stride)
{
	struct doodle_painting painting;
	struct doodle_rows rows;
	int index = doodle_pack_find(&gallery.pack, name);

	if (index < 0 || !doodle_pack_painting(&gallery.pack, (size_t)index, &painting)) {
		return false;
	}
	memset(expected_pixels, 0, sizeof(expected_pixels));
	doodle_painter_begin(&expected, &painting);
	while (doodle_painter_step(&expected, expected_pixels, stride, NULL, &rows)) {
	}
	return true;
}

static void object_grows_small(void)
{
	struct doodle_rows rows;
	size_t next = 0;

	CHECK(start());
	CHECK(!doodle_gallery_more(&gallery, &rows));
	CHECK_EQUAL(DOODLE_SHOW_SMALL, doodle_gallery_start(&gallery, "cat", 1));
	CHECK(doodle_gallery_painting(&gallery));
	CHECK(doodle_gallery_more(&gallery, &rows));
	CHECK_EQUAL(0, rows.first);
	CHECK(rows.count >= 1 && rows.count < SMALL / 2);
	next = rows.count;
	while (doodle_gallery_more(&gallery, &rows)) {
		CHECK_EQUAL(next, rows.first);
		CHECK(rows.count >= 1);
		next += rows.count;
	}
	CHECK_EQUAL(SMALL, next);
	CHECK(!doodle_gallery_painting(&gallery));
	CHECK(paint_directly("cat", SMALL));
	CHECK_BYTES(expected_pixels, small, sizeof(small));
}

static void word_grows_whole(void)
{
	struct doodle_rows rows;
	size_t next = 0;

	CHECK(start());
	CHECK_EQUAL(DOODLE_SHOW_WHOLE,
		    doodle_gallery_start(&gallery, "ambiq", DOODLE_GALLERY_SURE));
	while (doodle_gallery_more(&gallery, &rows)) {
		CHECK_EQUAL(next, rows.first);
		CHECK(rows.count >= 1);
		next += rows.count;
	}
	CHECK_EQUAL(HEIGHT, next);
	CHECK(paint_directly("ambiq", WIDTH));
	CHECK_BYTES(expected_pixels, whole, sizeof(whole));
}

static void unsure_word_shows_none(void)
{
	struct doodle_rows rows;

	CHECK(start());
	CHECK_EQUAL(DOODLE_SHOW_NONE,
		    doodle_gallery_start(&gallery, "ambiq", DOODLE_GALLERY_SURE - 1));
	CHECK(!doodle_gallery_painting(&gallery));
	CHECK(!doodle_gallery_more(&gallery, &rows));
	for (size_t at = 0; at < sizeof(whole); at++) {
		CHECK_EQUAL(0, whole[at]);
	}
}

static void name_without_picture_shows_none(void)
{
	static uint8_t narrow[90 * 90 * 2];
	const struct doodle_frame over = {whole, WIDTH, HEIGHT};
	const struct doodle_frame other = {narrow, 90, 90};

	CHECK(start());
	CHECK_EQUAL(DOODLE_SHOW_NONE, doodle_gallery_start(&gallery, "writing", 1000));
	CHECK_EQUAL(DOODLE_SHOW_NONE, doodle_gallery_start(&gallery, "no such thing", 1000));
	CHECK(!doodle_gallery_painting(&gallery));
	/* A picture of another size than the place for it would write outside the place. */
	CHECK(doodle_gallery_init(&gallery, pack_bytes, pack_size, over, other));
	CHECK_EQUAL(DOODLE_SHOW_NONE, doodle_gallery_start(&gallery, "cat", 1000));
	CHECK(!doodle_gallery_painting(&gallery));
}

static void stop_ends_growing_picture(void)
{
	struct doodle_rows rows;

	CHECK(start());
	CHECK_EQUAL(DOODLE_SHOW_SMALL, doodle_gallery_start(&gallery, "cat", 1));
	CHECK(doodle_gallery_more(&gallery, &rows));
	doodle_gallery_stop(&gallery);
	CHECK(!doodle_gallery_painting(&gallery));
	CHECK(!doodle_gallery_more(&gallery, &rows));
}

static void new_picture_replaces_growing_one(void)
{
	struct doodle_rows rows;
	size_t next = 0;

	CHECK(start());
	CHECK_EQUAL(DOODLE_SHOW_WHOLE, doodle_gallery_start(&gallery, "ces", 900));
	CHECK(doodle_gallery_more(&gallery, &rows));
	CHECK_EQUAL(DOODLE_SHOW_SMALL, doodle_gallery_start(&gallery, "cat", 1));
	while (doodle_gallery_more(&gallery, &rows)) {
		CHECK_EQUAL(next, rows.first);
		next += rows.count;
	}
	CHECK_EQUAL(SMALL, next);
	/* A name without a picture ends the one in work too. */
	CHECK_EQUAL(DOODLE_SHOW_SMALL, doodle_gallery_start(&gallery, "cat", 1));
	CHECK_EQUAL(DOODLE_SHOW_NONE, doodle_gallery_start(&gallery, "writing", 1));
	CHECK(!doodle_gallery_more(&gallery, &rows));
}

static void bytes_that_are_no_pack_are_refused(void)
{
	const struct doodle_frame over = {whole, WIDTH, HEIGHT};
	const struct doodle_frame corner = {small, SMALL, SMALL};
	const uint8_t other[] = "not a pack of pictures";

	CHECK(!doodle_gallery_init(&gallery, other, sizeof(other), over, corner));
}

static void pack_holds_the_pictures_of_the_names(void)
{
	char label[DOODLE_PACK_NAME_BYTES];
	struct doodle_painting painting;

	CHECK(start());
	CHECK_EQUAL(DOODLE_MODEL_NAMES - 1, gallery.pack.count);
	for (size_t index = 0; index < gallery.pack.count; index++) {
		bool known = false;

		doodle_pack_label(&gallery.pack, index, label);
		for (size_t name = 0; name < DOODLE_MODEL_NAMES; name++) {
			known = known || strcmp(doodle_model_names[name], label) == 0;
		}
		CHECK(known);
		CHECK(doodle_pack_painting(&gallery.pack, index, &painting));
		CHECK((painting.width == WIDTH && painting.height == HEIGHT) ||
		      (painting.width == SMALL && painting.height == SMALL));
	}
	for (size_t name = 0; name < DOODLE_MODEL_NAMES; name++) {
		bool writing = strcmp(doodle_model_names[name], "writing") == 0;

		CHECK_EQUAL(writing, doodle_pack_find(&gallery.pack, doodle_model_names[name]) < 0);
	}
}

static const struct doodle_area corners[] = DOODLE_SMALL_CORNERS;

static void corners_lie_inside_the_canvas(void)
{
	CHECK_EQUAL(276, corners[0].x);
	CHECK_EQUAL(14, corners[0].y);
	CHECK_EQUAL(20, corners[1].x);
	CHECK_EQUAL(14, corners[1].y);
	CHECK_EQUAL(276, corners[2].x);
	CHECK_EQUAL(132, corners[2].y);
	CHECK_EQUAL(20, corners[3].x);
	CHECK_EQUAL(132, corners[3].y);
	for (size_t corner = 0; corner < 4; corner++) {
		CHECK_EQUAL(SMALL, corners[corner].width);
		CHECK_EQUAL(SMALL, corners[corner].height);
		CHECK(corners[corner].x + SMALL <= WIDTH && corners[corner].y + SMALL <= HEIGHT);
	}
}

static void pictures_paint_as_trained(void)
{
	unsigned char *copy;
	struct doodle_painting painting;
	const struct doodle_frame over = {whole, WIDTH, HEIGHT};
	const struct doodle_frame corner = {small, SMALL, SMALL};
	int cat;

	CHECK(start());
	for (size_t index = 0; index < gallery.pack.count; index++) {
		CHECK(doodle_gallery_as_trained(&gallery, index));
		CHECK(!doodle_gallery_painting(&gallery));
	}
	CHECK(!doodle_gallery_as_trained(&gallery, gallery.pack.count));

	/* One other colour in the palette of the cat must show as a picture that is not as trained.
	 */
	copy = malloc(pack_size);
	memcpy(copy, pack_bytes, pack_size);
	CHECK(doodle_gallery_init(&gallery, copy, pack_size, over, corner));
	cat = doodle_pack_find(&gallery.pack, "cat");
	CHECK(cat >= 0);
	CHECK(doodle_pack_painting(&gallery.pack, (size_t)cat, &painting));
	copy[painting.palette - copy] ^= 0x80;
	CHECK(!doodle_gallery_as_trained(&gallery, (size_t)cat));
	CHECK(doodle_gallery_as_trained(&gallery, (size_t)cat == 0 ? 1 : 0));
	free(copy);
}

static void empty_drawing_takes_first_corner(void)
{
	const struct doodle_drawing nothing = {NULL, 0, NULL, 0};

	CHECK_EQUAL(0, doodle_gallery_free_corner(&nothing, corners, 4, 4));
}

static void ink_in_a_corner_moves_the_picture(void)
{
	const struct doodle_point points[] = {{300, 30}, {340, 60}, {60, 60}, {60, 61}};
	const uint16_t one[] = {2};
	const uint16_t two[] = {2, 4};
	const struct doodle_drawing first = {points, 2, one, 1};
	const struct doodle_drawing both = {points, 4, two, 2};

	CHECK_EQUAL(1, doodle_gallery_free_corner(&first, corners, 4, 4));
	CHECK_EQUAL(2, doodle_gallery_free_corner(&both, corners, 4, 4));
}

static void line_between_far_points_counts(void)
{
	/* Two points outside every corner, and the line between them crosses the first two. */
	const struct doodle_point points[] = {{10, 60}, {385, 60}};
	const uint16_t ends[] = {2};
	const struct doodle_drawing drawing = {points, 2, ends, 1};

	CHECK_EQUAL(2, doodle_gallery_free_corner(&drawing, corners, 4, 4));
}

static void ink_beside_a_corner_reaches_into_it(void)
{
	/* The line runs three pixels left of the first corner, and its ink reaches four pixels far.
	 */
	const struct doodle_point points[] = {{273, 20}, {273, 100}};
	const uint16_t ends[] = {2};
	const struct doodle_drawing drawing = {points, 2, ends, 1};

	CHECK_EQUAL(1, doodle_gallery_free_corner(&drawing, corners, 4, 4));
	CHECK_EQUAL(0, doodle_gallery_free_corner(&drawing, corners, 4, 2));
}

static void least_ink_wins_when_every_corner_has_some(void)
{
	const struct doodle_point points[] = {
		{300, 30},  {360, 30},  {30, 30},  {100, 30},
		{300, 150}, {310, 150}, {30, 150}, {100, 150},
	};
	const uint16_t ends[] = {2, 4, 6, 8};
	const struct doodle_drawing drawing = {points, 8, ends, 4};

	CHECK_EQUAL(2, doodle_gallery_free_corner(&drawing, corners, 4, 4));
}

int main(void)
{
	RUN(object_grows_small, "the picture of an object grows in the small frame, row after row");
	RUN(word_grows_whole, "the picture of a word grows over the whole canvas");
	RUN(unsure_word_shows_none, "a word that the network is not sure of keeps its ink");
	RUN(name_without_picture_shows_none,
	    "a name without a picture, or with one of another size, shows none");
	RUN(stop_ends_growing_picture, "new ink ends a picture that is still growing");
	RUN(new_picture_replaces_growing_one, "a new guess replaces the picture that is in work");
	RUN(bytes_that_are_no_pack_are_refused, "bytes that are no pack of pictures are refused");
	RUN(pack_holds_the_pictures_of_the_names,
	    "each name of the model has a picture in one of the two sizes, except the writing");
	RUN(pictures_paint_as_trained, "each picture paints the pixels that the trainer measured");
	RUN(corners_lie_inside_the_canvas,
	    "the four places of the small picture lie inside the canvas");
	RUN(empty_drawing_takes_first_corner, "a drawing without ink leaves the first corner free");
	RUN(ink_in_a_corner_moves_the_picture,
	    "the small picture takes the first corner that is free of ink");
	RUN(line_between_far_points_counts,
	    "a line counts along its whole length, not only at its points");
	RUN(ink_beside_a_corner_reaches_into_it, "ink beside a corner counts as far as it reaches");
	RUN(least_ink_wins_when_every_corner_has_some,
	    "the small picture takes the corner with the least ink");
	free(pack_bytes);
	return test_result("gallery");
}
