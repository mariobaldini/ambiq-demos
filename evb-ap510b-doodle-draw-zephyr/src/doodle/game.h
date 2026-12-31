#ifndef DOODLE_GAME_H
#define DOODLE_GAME_H

#include <stdbool.h>
#include <stdint.h>

#include "net.h"
#include "picture.h"
#include "scores.h"
#include "sketch.h"

#define DOODLE_GAME_POINTS   4096
#define DOODLE_GAME_STROKES  128
#define DOODLE_GAME_NO_CLASS UINT16_MAX

enum doodle_change {
	DOODLE_NO_CHANGE,
	DOODLE_INK,
	DOODLE_CLEARED,
};

struct doodle_news {
	enum doodle_change change;
	/* The new line of ink, in pixels of the canvas. A new stroke starts as a line of no length.
	 */
	struct doodle_point from;
	struct doodle_point to;
};

enum doodle_finger {
	DOODLE_FINGER_UP,
	DOODLE_FINGER_DOWN,
	/* The finger that started the drawing over does nothing more until it is lifted. */
	DOODLE_FINGER_SPENT,
	/* The finger that ended the demo draws from its first place once it moves. */
	DOODLE_FINGER_WAKING,
};

enum doodle_work {
	DOODLE_WORK_NONE,
	DOODLE_WORK_WAITING,
	DOODLE_WORK_PICTURE,
	DOODLE_WORK_NETWORK,
};

struct doodle_game {
	const struct doodle_net *net;
	const uint8_t *weights;
	/* The buffers of the network must be fast, so the owner gives them their own memory. */
	struct doodle_net_buffers buffers;
	uint16_t width;
	uint16_t height;
	struct doodle_sketch sketch;
	struct doodle_point points[DOODLE_GAME_POINTS];
	uint16_t ends[DOODLE_GAME_STROKES];
	/* The class that a drawing with two long lines or more never gets. */
	uint16_t one_line;
	bool guessed;
	struct doodle_guess guesses[3];
	enum doodle_finger finger;
	struct doodle_point woken;
	enum doodle_work work;
	struct doodle_net_run run;
	uint8_t scratch[DOODLE_SCRATCH_BYTES];
	uint8_t seen[DOODLE_PICTURE_BYTES];
	int32_t raw[DOODLE_NET_MOST_OUTPUTS];
};

/* The canvas has `width` and `height` pixels. The game starts empty. */
void doodle_game_init(struct doodle_game *game, const struct doodle_net *net,
		      const uint8_t *weights, struct doodle_net_buffers buffers, uint16_t width,
		      uint16_t height);

/* Removes the drawing and its guess. */
void doodle_game_reset(struct doodle_game *game);

/*
 * Removes the drawing for a finger that is down at `at` already. A tap leaves the canvas empty, and
 * a finger that moves on draws its whole way.
 */
void doodle_game_wake(struct doodle_game *game, struct doodle_point at);

/*
 * Takes the place of the finger in pixels of the canvas, or NULL once it is lifted. A place outside
 * the canvas ends the stroke.
 */
struct doodle_news doodle_game_touch(struct doodle_game *game, const struct doodle_point *finger);

/* True while `doodle_game_step` has work to do. */
bool doodle_game_guessing(const struct doodle_game *game);

/* Does one bounded piece of the work. It returns true when `guesses` is new. */
bool doodle_game_step(struct doodle_game *game);

#endif
