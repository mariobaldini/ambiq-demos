#ifndef DOODLE_LAYOUT_H
#define DOODLE_LAYOUT_H

/* The canvas on the round 468 x 468 panel. The PC tool feeds the game the same size as the board.
 */
#define DOODLE_SCREEN_SIDE   468
#define DOODLE_CANVAS_X      38
#define DOODLE_CANVAS_Y      88
#define DOODLE_CANVAS_WIDTH  392
#define DOODLE_CANVAS_HEIGHT 242
/* The corners of the canvas are as round as the glass needs, so the canvas is as wide as it allows.
 */
#define DOODLE_CANVAS_CORNER 48
/* How far the ink reaches from the middle of a line. */
#define DOODLE_BRUSH         4
#define DOODLE_SMALL_SIDE    96

/*
 * The places of the small picture inside the round corners, in pixels of the canvas: upper right,
 * upper left, lower right, lower left.
 */
#define DOODLE_SMALL_LEFT   20
#define DOODLE_SMALL_RIGHT  (DOODLE_CANVAS_WIDTH - 20 - DOODLE_SMALL_SIDE)
#define DOODLE_SMALL_TOP    14
#define DOODLE_SMALL_BOTTOM (DOODLE_CANVAS_HEIGHT - 14 - DOODLE_SMALL_SIDE)
#define DOODLE_SMALL_CORNERS                                                                       \
	{                                                                                          \
		{DOODLE_SMALL_RIGHT, DOODLE_SMALL_TOP, DOODLE_SMALL_SIDE, DOODLE_SMALL_SIDE},      \
		{DOODLE_SMALL_LEFT, DOODLE_SMALL_TOP, DOODLE_SMALL_SIDE, DOODLE_SMALL_SIDE},       \
		{DOODLE_SMALL_RIGHT, DOODLE_SMALL_BOTTOM, DOODLE_SMALL_SIDE, DOODLE_SMALL_SIDE},   \
		{DOODLE_SMALL_LEFT, DOODLE_SMALL_BOTTOM, DOODLE_SMALL_SIDE, DOODLE_SMALL_SIDE},    \
	}

#endif
