#include "touch.h"

#include "layout.h"

#define CONTACTS 0xff
#define GESTURE  0xfe
#define HEALTH   0xfd
#define PALM     0xde

#define MOST_FINGERS 2

enum event {
	EVENT_PRESS = 0,
	EVENT_RELEASE = 4,
	EVENT_MOVE = 8
};

struct contact {
	int16_t x;
	int16_t y;
	uint8_t finger;
};

/* Returns the number of fingers on the glass, or -1 for a report that makes no sense. */
static int read_contacts(const uint8_t *report, struct contact *contacts)
{
	int count = 0;

	if (report[1] > MOST_FINGERS) {
		return -1;
	}
	for (int at = 0; at < report[1]; at++) {
		const uint8_t *slot = report + 2 + 5 * at;
		const int event = slot[4] >> 4;
		const int x = (slot[3] & 0x0f) << 8 | slot[0];
		const int y = (slot[3] >> 4) << 8 | slot[1];

		if (event == EVENT_RELEASE) {
			continue;
		}
		if ((event != EVENT_PRESS && event != EVENT_MOVE) || x >= DOODLE_SCREEN_SIDE ||
		    y >= DOODLE_SCREEN_SIDE) {
			return -1;
		}
		contacts[count++] = (struct contact){
			.x = (int16_t)x, .y = (int16_t)y, .finger = slot[4] & 0x0f};
	}
	return count;
}

enum doodle_touch_news doodle_touch_lost(struct doodle_touch *touch)
{
	touch->state = DOODLE_TOUCH_UP;
	return DOODLE_TOUCH_LIFTED;
}

enum doodle_touch_news doodle_touch_take(struct doodle_touch *touch,
					 const uint8_t report[DOODLE_TOUCH_BYTES])
{
	struct contact contacts[MOST_FINGERS];
	int count;

	if (report[0] == HEALTH || (report[0] == GESTURE && report[1] != PALM)) {
		return DOODLE_TOUCH_SAME;
	}
	count = report[0] == CONTACTS ? read_contacts(report, contacts) : -1;
	if (count <= 0) {
		return doodle_touch_lost(touch);
	}
	if (touch->state == DOODLE_TOUCH_RESTING) {
		return DOODLE_TOUCH_SAME;
	}
	if (touch->state == DOODLE_TOUCH_UP) {
		touch->state = DOODLE_TOUCH_DOWN;
		touch->finger = contacts[0].finger;
	}
	for (int at = 0; at < count; at++) {
		if (contacts[at].finger == touch->finger) {
			touch->x = contacts[at].x;
			touch->y = contacts[at].y;
			return DOODLE_TOUCH_MOVED;
		}
	}
	touch->state = DOODLE_TOUCH_RESTING;
	return DOODLE_TOUCH_LIFTED;
}
