#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "check.h"
#include "gallery.h"
#include "game.h"
#include "layout.h"
#include "model.h"
#include "strokes.h"
#include "tour.h"

static const char usage[] =
	"usage: doodle <command>\n"
	"\n"
	"  check <weights.bin> <samples.bin> <pictures.bin>   print the two lines that the board "
	"prints\n"
	"  guess <weights.bin> <strokes.txt>                  guess a drawing of one stroke on "
	"each line,\n"
	"                                                     as x,y points on the drawing area\n"
	"  tour <weights.bin> <tour.bin>                      guess each drawing of the demo and "
	"compare it with its name\n"
	"  names                                              print the names of the network\n";

static void refuse(const char *path, const char *problem, const char *fix)
{
	fprintf(stderr, "%s: %s. %s\n", path, problem, fix);
	exit(1);
}

static unsigned char *read_file(const char *path, const char *fix, size_t *size)
{
	FILE *file = fopen(path, "rb");
	unsigned char *bytes;
	long length;

	if (file == NULL) {
		refuse(path, "the file does not open", fix);
	}
	if (fseek(file, 0, SEEK_END) != 0 || (length = ftell(file)) < 0 ||
	    fseek(file, 0, SEEK_SET) != 0) {
		refuse(path, "the file has no size", fix);
	}
	bytes = malloc((size_t)length + 1);
	if (bytes == NULL || fread(bytes, 1, (size_t)length, file) != (size_t)length) {
		refuse(path, "the file does not read", fix);
	}
	fclose(file);
	*size = (size_t)length;
	return bytes;
}

static struct doodle_net net;
static struct doodle_model_memory memory;

static unsigned char *load_weights(const char *path)
{
	const char *fix = "Give data/weights.bin of this folder";
	const char *wrong = doodle_model_plan(&net);
	unsigned char *weights;
	size_t size;

	if (wrong != NULL) {
		refuse("src/doodle/model.c", wrong, "Correct the layers of the network there");
	}
	weights = read_file(path, fix, &size);
	if (size != net.weight_bytes) {
		fprintf(stderr,
			"%s: the file has %zu bytes, and the network of src/doodle/model.c has "
			"%zu. %s\n",
			path, size, net.weight_bytes, fix);
		exit(1);
	}
	return weights;
}

static int check(const char *weights_path, const char *samples_path, const char *pack_path)
{
	static struct doodle_check checking;
	static struct doodle_gallery gallery;
	static uint8_t whole[DOODLE_CANVAS_WIDTH * DOODLE_CANVAS_HEIGHT * 2];
	static uint8_t small[DOODLE_SMALL_SIDE * DOODLE_SMALL_SIDE * 2];
	const struct doodle_frame over = {whole, DOODLE_CANVAS_WIDTH, DOODLE_CANVAS_HEIGHT};
	const struct doodle_frame corner = {small, DOODLE_SMALL_SIDE, DOODLE_SMALL_SIDE};
	const struct doodle_net_buffers buffers = doodle_model_buffers(&memory);
	unsigned char *weights = load_weights(weights_path);
	unsigned char *samples;
	unsigned char *pack;
	size_t size;
	unsigned int equal = 0;

	samples = read_file(samples_path, "Give data/samples.bin of this folder", &size);
	doodle_check_begin(&checking, samples, size);
	while (doodle_check_step(&checking, &net, weights, &buffers)) {
	}
	if (checking.left != 0) {
		refuse(samples_path, "a stored drawing is cut, or longer than the check takes",
		       "Give data/samples.bin of this folder");
	}
	printf(DOODLE_CHECK_REPORT "\n", checking.report.drawings, checking.report.first,
	       checking.report.third, checking.report.digest);

	pack = read_file(pack_path, "Give data/pictures.bin of this folder", &size);
	if (!doodle_gallery_init(&gallery, pack, size, over, corner)) {
		refuse(pack_path, "the file is no pack of pictures",
		       "Give data/pictures.bin of this folder");
	}
	for (size_t index = 0; index < gallery.pack.count; index++) {
		equal += doodle_gallery_as_trained(&gallery, index);
	}
	printf(DOODLE_GALLERY_REPORT "\n", equal, (unsigned int)gallery.pack.count);
	free(weights);
	free(samples);
	free(pack);
	return equal == gallery.pack.count ? 0 : 1;
}

static int guess(const char *weights_path, const char *strokes_path)
{
	static struct doodle_game game;
	static struct doodle_point points[DOODLE_GAME_POINTS];
	static uint16_t ends[DOODLE_GAME_STROKES];
	const char *fix = "Write one stroke on each line, as x,y points on the drawing area";
	unsigned char *weights = load_weights(weights_path);
	struct doodle_drawing drawing;
	const char *wrong;
	unsigned char *text;
	size_t size;
	size_t first = 0;

	text = read_file(strokes_path, fix, &size);
	wrong = doodle_strokes_parse((const char *)text, size, points, DOODLE_GAME_POINTS, ends,
				     DOODLE_GAME_STROKES, &drawing);
	if (wrong != NULL) {
		refuse(strokes_path, wrong, fix);
	}
	if (drawing.point_count == 0) {
		refuse(strokes_path, "the drawing has no point", fix);
	}
	for (size_t at = 0; at < drawing.point_count; at++) {
		if (points[at].x >= DOODLE_CANVAS_WIDTH || points[at].y >= DOODLE_CANVAS_HEIGHT) {
			fprintf(stderr,
				"%s: the point %d,%d is off the drawing area. Keep x below %d and "
				"y below %d\n",
				strokes_path, points[at].x, points[at].y, DOODLE_CANVAS_WIDTH,
				DOODLE_CANVAS_HEIGHT);
			return 1;
		}
	}
	doodle_game_init(&game, &net, weights, doodle_model_buffers(&memory), DOODLE_CANVAS_WIDTH,
			 DOODLE_CANVAS_HEIGHT);
	game.one_line = DOODLE_MODEL_ZERO;
	/* The points go the way of a finger on the board, so the tool guesses what the board
	 * guesses. */
	for (size_t stroke = 0; stroke < drawing.stroke_count; stroke++) {
		for (size_t at = first; at < ends[stroke]; at++) {
			doodle_game_touch(&game, &points[at]);
		}
		first = ends[stroke];
		doodle_game_touch(&game, NULL);
	}
	while (doodle_game_guessing(&game)) {
		doodle_game_step(&game);
	}
	for (size_t place = 0; place < 3; place++) {
		printf("%s %u.%u%%\n", doodle_model_names[game.guesses[place].class],
		       game.guesses[place].per_mille / 10u, game.guesses[place].per_mille % 10u);
	}
	free(weights);
	free(text);
	return 0;
}

/* Draws the whole demo as the board does. Its line for a drawing is the one of the board's console.
 */
static int tour(const char *weights_path, const char *tour_path)
{
	static struct doodle_game game;
	static struct doodle_tour touring;
	static bool seen[DOODLE_MODEL_NAMES];
	const char *fix = "Give data/tour.bin of this folder";
	unsigned char *weights = load_weights(weights_path);
	unsigned char *samples;
	size_t size;
	unsigned int drawings = 0;
	unsigned int right = 0;
	unsigned int sure = 0;
	unsigned int names = 0;

	samples = read_file(tour_path, fix, &size);
	doodle_game_init(&game, &net, weights, doodle_model_buffers(&memory), DOODLE_CANVAS_WIDTH,
			 DOODLE_CANVAS_HEIGHT);
	game.one_line = DOODLE_MODEL_ZERO;
	doodle_tour_begin(&touring, samples, size, DOODLE_CANVAS_WIDTH, DOODLE_CANVAS_HEIGHT);
	do {
		enum doodle_tour_move move;
		struct doodle_point at;

		if (!doodle_tour_load(&touring) || touring.sample.class >= DOODLE_MODEL_NAMES) {
			refuse(tour_path, "a stored drawing is cut or has no name", fix);
		}
		doodle_game_reset(&game);
		while ((move = doodle_tour_move(&touring, &at)) != DOODLE_TOUR_DONE) {
			if (doodle_game_touch(&game, move == DOODLE_TOUR_INK ? &at : NULL).change ==
			    DOODLE_CLEARED) {
				refuse(tour_path, "a stored drawing is too long for the game", fix);
			}
		}
		while (doodle_game_guessing(&game)) {
			doodle_game_step(&game);
		}
		printf("%s, %s, %s\n", doodle_model_names[game.guesses[0].class],
		       doodle_model_names[game.guesses[1].class],
		       doodle_model_names[game.guesses[2].class]);
		if (game.guesses[0].class != touring.sample.class) {
			fprintf(stderr, "%s: the drawing of \"%s\" gets the name \"%s\"\n",
				tour_path, doodle_model_names[touring.sample.class],
				doodle_model_names[game.guesses[0].class]);
		}
		drawings += 1;
		right += game.guesses[0].class == touring.sample.class;
		sure += doodle_scores_sure(game.guesses);
		names += !seen[touring.sample.class];
		seen[touring.sample.class] = true;
	} while (touring.next != touring.size);
	printf("demo: %u drawings of %u names, first guess right %u, sure %u\n", drawings, names,
	       right, sure);
	free(weights);
	free(samples);
	return right == drawings && sure == drawings && names == DOODLE_MODEL_NAMES ? 0 : 1;
}

int main(int count, char **arguments)
{
	if (count == 5 && strcmp(arguments[1], "check") == 0) {
		return check(arguments[2], arguments[3], arguments[4]);
	}
	if (count == 4 && strcmp(arguments[1], "guess") == 0) {
		return guess(arguments[2], arguments[3]);
	}
	if (count == 4 && strcmp(arguments[1], "tour") == 0) {
		return tour(arguments[2], arguments[3]);
	}
	if (count == 2 && strcmp(arguments[1], "names") == 0) {
		for (size_t name = 0; name < DOODLE_MODEL_NAMES; name++) {
			printf("%s\n", doodle_model_names[name]);
		}
		return 0;
	}
	fputs(usage, stderr);
	return 2;
}
