#include "game.h"
#include "test.h"

/* A network of one convolution, the mean and four scores, as small as the game allows. */
static const struct doodle_layer tiny_layers[] = {
	{.kind = DOODLE_CONV, .channels = 2, .step = 2},
	{.kind = DOODLE_MEAN},
	{.kind = DOODLE_DENSE, .channels = 4},
};

struct bench {
	struct doodle_net net;
	uint8_t *weights;
	int8_t *values[DOODLE_NET_BUFFERS];
	uint32_t *sums;
	int8_t *kernel;
	struct doodle_game *game;
};

static struct doodle_net_buffers bench_buffers(const struct bench *bench)
{
	struct doodle_net_buffers buffers = {.sums = bench->sums, .kernel = bench->kernel};

	for (size_t at = 0; at < DOODLE_NET_BUFFERS; at++) {
		buffers.values[at] = bench->values[at];
	}
	return buffers;
}

static struct doodle_game *bench_start(struct bench *bench)
{
	static const int32_t first_bias[] = {100, -50};
	static const int32_t first_multiplier[] = {1 << 30, 1 << 30};
	static const uint8_t first_shift[] = {36, 36};
	static const int32_t last_bias[] = {1, 2, 3, 4};
	static const int32_t last_multiplier[] = {1 << 30, 1 << 30, 1 << 30, 1 << 30};
	static const uint8_t last_shift[] = {30, 30, 30, 30};
	static const int8_t last_kernel[] = {3, -2, 1, 5, -4, 2, 7, 1};
	int8_t kernel[2 * 9];
	uint64_t seed = 4;
	size_t used;

	if (doodle_net_plan(&bench->net, DOODLE_PICTURE_SIDE, tiny_layers, 3) != NULL) {
		return NULL;
	}
	for (size_t at = 0; at < sizeof(kernel); at++) {
		kernel[at] = (int8_t)test_random(&seed);
	}
	bench->weights = malloc(bench->net.weight_bytes);
	for (size_t at = 0; at < DOODLE_NET_BUFFERS; at++) {
		bench->values[at] = aligned_alloc(16, (bench->net.widest + 15) / 16 * 16);
	}
	bench->sums = malloc(bench->net.pooled * sizeof(uint32_t));
	bench->kernel = aligned_alloc(16, (bench->net.largest_kernel + 15) / 16 * 16);
	bench->game = malloc(sizeof(*bench->game));
	used = doodle_net_write_layer(bench->weights, 128, 2, first_bias, first_multiplier,
				      first_shift, NULL, kernel, sizeof(kernel));
	if (used == 0 ||
	    doodle_net_write_layer(bench->weights + used, 0, 4, last_bias, last_multiplier,
				   last_shift, NULL, last_kernel, sizeof(last_kernel)) == 0) {
		return NULL;
	}
	doodle_game_init(bench->game, &bench->net, bench->weights, bench_buffers(bench), 100, 80);
	return bench->game;
}

static void bench_end(struct bench *bench)
{
	free(bench->weights);
	for (size_t at = 0; at < DOODLE_NET_BUFFERS; at++) {
		free(bench->values[at]);
	}
	free(bench->sums);
	free(bench->kernel);
	free(bench->game);
}

static struct doodle_news touch(struct doodle_game *game, int16_t x, int16_t y)
{
	struct doodle_point point = {.x = x, .y = y};

	return doodle_game_touch(game, &point);
}

/* The steps until the guess is new, or 0 when none came. */
static size_t finish(struct doodle_game *game)
{
	for (size_t steps = 1; steps < 1000; steps++) {
		if (doodle_game_step(game)) {
			return steps;
		}
	}
	return 0;
}

#define START()                                                                                    \
	struct bench bench;                                                                        \
	struct doodle_game *game = bench_start(&bench);                                            \
	CHECK(game != NULL)

static void finger_draws_ink(void)
{
	START();
	struct doodle_news news = touch(game, 40, 30);

	CHECK_EQUAL(DOODLE_INK, news.change);
	CHECK_EQUAL(40, news.from.x);
	CHECK_EQUAL(30, news.from.y);
	CHECK_EQUAL(40, news.to.x);
	CHECK_EQUAL(30, news.to.y);
	news = touch(game, 50, 30);
	CHECK_EQUAL(DOODLE_INK, news.change);
	CHECK_EQUAL(40, news.from.x);
	CHECK_EQUAL(50, news.to.x);
	CHECK_EQUAL(30, news.to.y);
	CHECK_EQUAL(DOODLE_NO_CHANGE, touch(game, 50, 31).change);
	CHECK_EQUAL(50, doodle_sketch_drawing(&game->sketch).points[1].x);
	CHECK_EQUAL(30, doodle_sketch_drawing(&game->sketch).points[1].y);
	bench_end(&bench);
}

static void lifted_finger_starts_guess(void)
{
	START();
	static uint8_t scratch[DOODLE_SCRATCH_BYTES];
	static uint8_t seen[DOODLE_PICTURE_BYTES];
	struct doodle_drawing drawing;
	struct doodle_guess expected[3];
	int32_t raw[4];

	CHECK(!doodle_game_step(game));
	touch(game, 20, 10);
	touch(game, 60, 60);
	CHECK(!doodle_game_guessing(game));
	doodle_game_touch(game, NULL);
	CHECK(doodle_game_guessing(game));
	CHECK_EQUAL(bench.net.steps + 1, finish(game));
	CHECK(!doodle_game_guessing(game));
	CHECK(game->guessed);

	drawing = doodle_sketch_drawing(&game->sketch);
	doodle_picture_render(&drawing, scratch, seen);
	doodle_net_infer(&bench.net, bench.weights, seen, &game->buffers, raw);
	CHECK(raw[0] != raw[1]);
	doodle_scores_rank(raw, 4, expected);
	for (size_t place = 0; place < 3; place++) {
		CHECK_EQUAL(expected[place].class, game->guesses[place].class);
		CHECK_EQUAL(expected[place].per_mille, game->guesses[place].per_mille);
	}

	/* A finger that only rests on the glass afterwards changes nothing. */
	touch(game, -15, -25);
	doodle_game_touch(game, NULL);
	CHECK(!doodle_game_guessing(game));
	bench_end(&bench);
}

static void new_ink_stops_guess(void)
{
	START();

	touch(game, 20, 10);
	doodle_game_touch(game, NULL);
	CHECK(!doodle_game_step(game));
	touch(game, 40, 10);
	CHECK(!doodle_game_guessing(game));
	CHECK(!game->guessed);
	doodle_game_touch(game, NULL);
	CHECK_EQUAL(bench.net.steps + 1, finish(game));
	CHECK_EQUAL(2, doodle_sketch_drawing(&game->sketch).stroke_count);
	bench_end(&bench);
}

static void leaving_canvas_ends_stroke(void)
{
	START();
	struct doodle_drawing drawing;

	touch(game, 80, 30);
	CHECK_EQUAL(DOODLE_NO_CHANGE, touch(game, 100, 30).change);
	CHECK_EQUAL(DOODLE_NO_CHANGE, touch(game, 80, 80).change);
	CHECK_EQUAL(DOODLE_NO_CHANGE, touch(game, -1, 30).change);
	CHECK_EQUAL(DOODLE_NO_CHANGE, touch(game, 80, -1).change);
	CHECK(!doodle_game_guessing(game));
	touch(game, 80, 60);
	doodle_game_touch(game, NULL);
	drawing = doodle_sketch_drawing(&game->sketch);
	CHECK_EQUAL(2, drawing.stroke_count);
	CHECK_EQUAL(1, drawing.ends[0]);
	CHECK_EQUAL(2, drawing.ends[1]);
	CHECK(doodle_game_guessing(game));
	bench_end(&bench);
}

static void reset_removes_drawing(void)
{
	START();

	touch(game, 20, 10);
	doodle_game_touch(game, NULL);
	CHECK(finish(game) != 0);
	CHECK(game->guessed);
	doodle_game_reset(game);
	CHECK(!game->guessed);
	CHECK_EQUAL(0, doodle_sketch_drawing(&game->sketch).point_count);
	CHECK(!doodle_game_guessing(game));
	CHECK_EQUAL(DOODLE_INK, touch(game, 40, 30).change);
	bench_end(&bench);
}

static void reset_ends_guess_in_work(void)
{
	START();

	touch(game, 20, 10);
	doodle_game_touch(game, NULL);
	CHECK(!doodle_game_step(game));
	CHECK(doodle_game_guessing(game));
	doodle_game_reset(game);
	CHECK(!doodle_game_guessing(game));
	CHECK_EQUAL(0, finish(game));
	bench_end(&bench);
}

static void full_strokes_start_over(void)
{
	START();

	for (int tap = 0; tap < DOODLE_GAME_STROKES; tap++) {
		CHECK_EQUAL(DOODLE_INK, touch(game, (int16_t)(10 + tap % 80), 10).change);
		doodle_game_touch(game, NULL);
	}
	CHECK_EQUAL(DOODLE_CLEARED, touch(game, 40, 30).change);
	CHECK_EQUAL(0, doodle_sketch_drawing(&game->sketch).point_count);
	CHECK_EQUAL(DOODLE_NO_CHANGE, touch(game, 50, 30).change);
	doodle_game_touch(game, NULL);
	CHECK(!doodle_game_guessing(game));
	CHECK_EQUAL(DOODLE_INK, touch(game, 40, 30).change);
	bench_end(&bench);
}

static void full_points_end_stroke(void)
{
	START();

	for (int step = 0; step < DOODLE_GAME_POINTS; step++) {
		CHECK_EQUAL(DOODLE_INK, touch(game, (int16_t)(10 + (step * 2) % 80), 10).change);
	}
	CHECK_EQUAL(DOODLE_NO_CHANGE, touch(game, 40, 60).change);
	CHECK_EQUAL(DOODLE_GAME_POINTS, doodle_sketch_drawing(&game->sketch).point_count);
	doodle_game_touch(game, NULL);
	CHECK(doodle_game_guessing(game));
	CHECK_EQUAL(DOODLE_CLEARED, touch(game, 40, 30).change);
	CHECK(!doodle_game_guessing(game));
	CHECK_EQUAL(0, doodle_sketch_drawing(&game->sketch).point_count);
	bench_end(&bench);
}

static void draw(struct doodle_game *game, int16_t x, int16_t y, int16_t to_x, int16_t to_y)
{
	touch(game, x, y);
	touch(game, to_x, to_y);
	doodle_game_touch(game, NULL);
}

static void two_lines_lose_the_class(void)
{
	START();
	uint16_t first;

	draw(game, 10, 10, 90, 70);
	draw(game, 50, 10, 50, 14);
	CHECK(finish(game) != 0);
	first = game->guesses[0].class;
	game->one_line = first;
	draw(game, 52, 10, 52, 14);
	CHECK(finish(game) != 0);
	CHECK_EQUAL(first, game->guesses[0].class);
	draw(game, 90, 10, 10, 70);
	CHECK(finish(game) != 0);
	for (size_t at = 0; at < 3; at++) {
		CHECK(game->guesses[at].class != first);
	}
	bench_end(&bench);
}

static void waking_tap_leaves_no_ink(void)
{
	START();
	struct doodle_point at = {.x = 40, .y = 30};

	draw(game, 10, 10, 90, 70);
	doodle_game_wake(game, at);
	CHECK_EQUAL(0, game->sketch.count);
	CHECK_EQUAL(DOODLE_NO_CHANGE, touch(game, 40, 30).change);
	CHECK_EQUAL(DOODLE_NO_CHANGE, touch(game, 45, 26).change);
	doodle_game_touch(game, NULL);
	CHECK_EQUAL(0, game->sketch.count);
	CHECK(!doodle_game_guessing(game));
	CHECK_EQUAL(DOODLE_INK, touch(game, 45, 26).change);
	CHECK_EQUAL(1, game->sketch.count);
	bench_end(&bench);
}

static void waking_finger_draws_its_whole_way(void)
{
	START();
	struct doodle_point at = {.x = 40, .y = 30};
	struct doodle_news news;

	doodle_game_wake(game, at);
	touch(game, 44, 30);
	news = touch(game, 60, 33);
	CHECK_EQUAL(DOODLE_INK, news.change);
	CHECK_EQUAL(40, news.from.x);
	CHECK_EQUAL(30, news.from.y);
	CHECK_EQUAL(60, news.to.x);
	CHECK_EQUAL(2, game->sketch.count);
	CHECK_EQUAL(1, game->sketch.strokes);
	doodle_game_touch(game, NULL);
	CHECK(finish(game) != 0);
	bench_end(&bench);
}

static void waking_finger_from_outside_starts_inside(void)
{
	START();
	struct doodle_point at = {.x = -20, .y = 30};
	struct doodle_news news;

	doodle_game_wake(game, at);
	news = touch(game, 5, 30);
	CHECK_EQUAL(DOODLE_INK, news.change);
	CHECK_EQUAL(5, news.from.x);
	CHECK_EQUAL(1, game->sketch.count);
	bench_end(&bench);
}

int main(void)
{
	RUN(waking_tap_leaves_no_ink, "a tap that ends the demo leaves an empty canvas");
	RUN(waking_finger_draws_its_whole_way,
	    "a finger that ends the demo and moves draws from its first place");
	RUN(waking_finger_from_outside_starts_inside,
	    "a finger that comes from outside starts where it enters");
	RUN(finger_draws_ink, "a finger draws a line of ink from its last place to its place");
	RUN(lifted_finger_starts_guess,
	    "a lifted finger starts a guess that equals the direct one");
	RUN(two_lines_lose_the_class, "a drawing with two long lines loses the class of one line");
	RUN(new_ink_stops_guess, "new ink stops a guess, and the next lift starts it again");
	RUN(leaving_canvas_ends_stroke,
	    "leaving the canvas ends the stroke, and coming back starts another");
	RUN(reset_removes_drawing, "a reset removes the drawing and its guess");
	RUN(reset_ends_guess_in_work, "a reset ends a guess that is in work");
	RUN(full_strokes_start_over,
	    "a touch on a drawing with all its strokes starts over, and the next touch draws");
	RUN(full_points_end_stroke,
	    "a stroke ends when the drawing has all its points, and the next touch starts over");
	return test_result("game");
}
