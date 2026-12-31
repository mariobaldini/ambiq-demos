#ifndef DOODLE_TOUCH_H
#define DOODLE_TOUCH_H

#include <stdint.h>

#define DOODLE_TOUCH_BYTES 12

/* The finger that touched first. Other fingers and the palm draw nothing. */
struct doodle_touch {
	enum {
		DOODLE_TOUCH_UP,
		DOODLE_TOUCH_DOWN,
		/* The followed finger was lifted, and others are still on the glass. */
		DOODLE_TOUCH_RESTING
	} state;
	uint8_t finger;
	int16_t x;
	int16_t y;
};

enum doodle_touch_news {
	DOODLE_TOUCH_SAME,
	DOODLE_TOUCH_MOVED,
	DOODLE_TOUCH_LIFTED
};

/* Takes one report of the touch chip CHSC5816. A report that makes no sense ends the stroke. */
enum doodle_touch_news doodle_touch_take(struct doodle_touch *touch,
					 const uint8_t report[DOODLE_TOUCH_BYTES]);

/* Ends the stroke, because a report was lost that may have held the lift. */
enum doodle_touch_news doodle_touch_lost(struct doodle_touch *touch);

#endif
