#include "game.h"

#include "lines.h"

#include <stddef.h>
#include <stdlib.h>

/* A tap wanders by less than this many pixels. */
#define TAP 10

void doodle_game_init(struct doodle_game *game, const struct doodle_net *net,
		      const uint8_t *weights, struct doodle_net_buffers buffers, uint16_t width,
		      uint16_t height)
{
	game->net = net;
	game->weights = weights;
	game->buffers = buffers;
	game->width = width;
	game->height = height;
	game->one_line = DOODLE_GAME_NO_CLASS;
	game->finger = DOODLE_FINGER_UP;
	doodle_sketch_init(&game->sketch, game->points, DOODLE_GAME_POINTS, game->ends,
			   DOODLE_GAME_STROKES);
	doodle_game_reset(game);
}

void doodle_game_reset(struct doodle_game *game)
{
	doodle_sketch_clear(&game->sketch);
	game->guessed = false;
	game->work = DOODLE_WORK_NONE;
}

void doodle_game_wake(struct doodle_game *game, struct doodle_point at)
{
	doodle_game_reset(game);
	game->finger = DOODLE_FINGER_WAKING;
	game->woken = at;
}

struct doodle_news doodle_game_touch(struct doodle_game *game, const struct doodle_point *finger)
{
	struct doodle_news news = {.change = DOODLE_NO_CHANGE};
	bool first;

	if (finger == NULL) {
		game->finger = DOODLE_FINGER_UP;
		doodle_sketch_lift(&game->sketch);
		if (game->work == DOODLE_WORK_WAITING) {
			game->work = DOODLE_WORK_PICTURE;
		}
		return news;
	}
	if (game->finger == DOODLE_FINGER_SPENT) {
		return news;
	}
	if (game->finger == DOODLE_FINGER_WAKING) {
		const struct doodle_point start = game->woken;

		if (abs(finger->x - start.x) < TAP && abs(finger->y - start.y) < TAP) {
			return news;
		}
		game->finger = DOODLE_FINGER_UP;
		(void)doodle_game_touch(game, &start);
	}
	first = game->finger == DOODLE_FINGER_UP;
	game->finger = DOODLE_FINGER_DOWN;
	if (finger->x < 0 || finger->y < 0 || finger->x >= game->width ||
	    finger->y >= game->height) {
		doodle_sketch_lift(&game->sketch);
		return news;
	}
	/* A full drawing would ignore the finger from here on, so the touch starts over. */
	if (first && doodle_sketch_full(&game->sketch)) {
		doodle_game_reset(game);
		game->finger = DOODLE_FINGER_SPENT;
		news.change = DOODLE_CLEARED;
		return news;
	}
	news.from = game->sketch.open ? game->sketch.points[game->sketch.count - 1] : *finger;
	news.to = *finger;
	if (!doodle_sketch_add(&game->sketch, *finger)) {
		return news;
	}
	game->work = DOODLE_WORK_WAITING;
	news.change = DOODLE_INK;
	return news;
}

bool doodle_game_guessing(const struct doodle_game *game)
{
	return game->work == DOODLE_WORK_PICTURE || game->work == DOODLE_WORK_NETWORK;
}

bool doodle_game_step(struct doodle_game *game)
{
	struct doodle_drawing drawing;

	switch (game->work) {
	case DOODLE_WORK_PICTURE:
		drawing = doodle_sketch_drawing(&game->sketch);
		doodle_picture_render(&drawing, game->scratch, game->seen);
		game->run = (struct doodle_net_run){0};
		game->work = DOODLE_WORK_NETWORK;
		return false;
	case DOODLE_WORK_NETWORK:
		if (!doodle_net_step(game->net, &game->run, game->weights, game->seen,
				     &game->buffers, game->raw)) {
			return false;
		}
		drawing = doodle_sketch_drawing(&game->sketch);
		if (game->one_line < game->net->outputs && doodle_lines_count(&drawing) > 1) {
			game->raw[game->one_line] = INT32_MIN;
		}
		doodle_scores_rank(game->raw, game->net->outputs, game->guesses);
		game->guessed = true;
		game->work = DOODLE_WORK_NONE;
		return true;
	default:
		return false;
	}
}
