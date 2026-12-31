#include "touch.h"

#include "test.h"

/* One finger in a report: its place, its number from 0 to 15 and its event. */
#define PRESS   0
#define RELEASE 4
#define MOVE    8

static void slot(uint8_t *report, int at, int x, int y, int finger, int event)
{
	uint8_t *bytes = report + 2 + 5 * at;

	bytes[0] = (uint8_t)x;
	bytes[1] = (uint8_t)y;
	bytes[2] = 8;
	bytes[3] = (uint8_t)((x >> 8) | ((y >> 8) << 4));
	bytes[4] = (uint8_t)(event << 4 | finger);
}

static void one_finger_moves_and_lifts(void)
{
	struct doodle_touch touch = {0};
	uint8_t report[DOODLE_TOUCH_BYTES] = {0xff, 1};

	slot(report, 0, 300, 257, 1, PRESS);
	CHECK_EQUAL(DOODLE_TOUCH_MOVED, doodle_touch_take(&touch, report));
	CHECK_EQUAL(300, touch.x);
	CHECK_EQUAL(257, touch.y);
	slot(report, 0, 467, 0, 1, MOVE);
	CHECK_EQUAL(DOODLE_TOUCH_MOVED, doodle_touch_take(&touch, report));
	CHECK_EQUAL(467, touch.x);
	CHECK_EQUAL(0, touch.y);
	slot(report, 0, 467, 0, 1, RELEASE);
	CHECK_EQUAL(DOODLE_TOUCH_LIFTED, doodle_touch_take(&touch, report));
	CHECK_EQUAL(DOODLE_TOUCH_UP, touch.state);
}

/* The chip on the board gives this report while nothing touches it. */
static void idle_report_of_the_board_is_no_touch(void)
{
	struct doodle_touch touch = {0};
	const uint8_t report[DOODLE_TOUCH_BYTES] = {0xff, 0x00, 0x01, 0x90, 0x08, 0x10,
						    0x40, 0x0a, 0x00, 0x00, 0x00, 0x41};

	CHECK_EQUAL(DOODLE_TOUCH_LIFTED, doodle_touch_take(&touch, report));
}

/* These bytes came from the board when the address went out with its low byte first. */
static void bytes_from_a_wrong_address_are_no_touch(void)
{
	struct doodle_touch touch = {0};
	const uint8_t report[DOODLE_TOUCH_BYTES] = {0x50, 0x0e, 0xb0, 0x0d, 0x00, 0x00,
						    0x33, 0x1b, 0x64, 0x07, 0x7f, 0x5b};

	CHECK_EQUAL(DOODLE_TOUCH_LIFTED, doodle_touch_take(&touch, report));
}

static void second_finger_draws_nothing(void)
{
	struct doodle_touch touch = {0};
	uint8_t report[DOODLE_TOUCH_BYTES] = {0xff, 1};

	slot(report, 0, 100, 110, 2, PRESS);
	CHECK_EQUAL(DOODLE_TOUCH_MOVED, doodle_touch_take(&touch, report));
	report[1] = 2;
	slot(report, 0, 300, 310, 1, PRESS);
	slot(report, 1, 101, 111, 2, MOVE);
	CHECK_EQUAL(DOODLE_TOUCH_MOVED, doodle_touch_take(&touch, report));
	CHECK_EQUAL(101, touch.x);
	CHECK_EQUAL(111, touch.y);
}

static void finger_that_stays_after_the_first_one_draws_nothing(void)
{
	struct doodle_touch touch = {0};
	uint8_t report[DOODLE_TOUCH_BYTES] = {0xff, 1};

	slot(report, 0, 100, 110, 0, PRESS);
	CHECK_EQUAL(DOODLE_TOUCH_MOVED, doodle_touch_take(&touch, report));
	report[1] = 2;
	slot(report, 0, 100, 110, 0, RELEASE);
	slot(report, 1, 300, 310, 1, MOVE);
	CHECK_EQUAL(DOODLE_TOUCH_LIFTED, doodle_touch_take(&touch, report));
	report[1] = 1;
	slot(report, 0, 301, 311, 1, MOVE);
	CHECK_EQUAL(DOODLE_TOUCH_SAME, doodle_touch_take(&touch, report));
	slot(report, 0, 301, 311, 1, RELEASE);
	CHECK_EQUAL(DOODLE_TOUCH_LIFTED, doodle_touch_take(&touch, report));
	slot(report, 0, 20, 30, 0, PRESS);
	CHECK_EQUAL(DOODLE_TOUCH_MOVED, doodle_touch_take(&touch, report));
	CHECK_EQUAL(20, touch.x);
}

static void broken_reports_end_the_stroke(void)
{
	static const uint8_t broken[][DOODLE_TOUCH_BYTES] = {
		{0x00, 1},                         /* no class of the chip */
		{0xff, 3},                         /* more fingers than slots */
		{0xff, 1, 20, 30, 8, 0, 0x10},     /* no event of the chip */
		{0xff, 1, 212, 30, 8, 0x01, 0x80}, /* column 468 */
		{0xff, 1, 20, 212, 8, 0x10, 0x80}, /* row 468 */
	};

	for (size_t at = 0; at < sizeof(broken) / sizeof(broken[0]); at++) {
		struct doodle_touch touch = {0};
		uint8_t report[DOODLE_TOUCH_BYTES] = {0xff, 1};

		slot(report, 0, 100, 110, 0, PRESS);
		CHECK_EQUAL(DOODLE_TOUCH_MOVED, doodle_touch_take(&touch, report));
		CHECK_EQUAL(DOODLE_TOUCH_LIFTED, doodle_touch_take(&touch, broken[at]));
		CHECK_EQUAL(DOODLE_TOUCH_UP, touch.state);
	}
}

static void palm_ends_the_stroke_and_other_messages_change_nothing(void)
{
	struct doodle_touch touch = {0};
	uint8_t report[DOODLE_TOUCH_BYTES] = {0xff, 1};
	const uint8_t tap[DOODLE_TOUCH_BYTES] = {0xfe, 0x24};
	const uint8_t health[DOODLE_TOUCH_BYTES] = {0xfd};
	const uint8_t palm[DOODLE_TOUCH_BYTES] = {0xfe, 0xde};

	slot(report, 0, 100, 110, 0, PRESS);
	CHECK_EQUAL(DOODLE_TOUCH_MOVED, doodle_touch_take(&touch, report));
	CHECK_EQUAL(DOODLE_TOUCH_SAME, doodle_touch_take(&touch, tap));
	CHECK_EQUAL(DOODLE_TOUCH_SAME, doodle_touch_take(&touch, health));
	CHECK_EQUAL(DOODLE_TOUCH_DOWN, touch.state);
	CHECK_EQUAL(DOODLE_TOUCH_LIFTED, doodle_touch_take(&touch, palm));
	CHECK_EQUAL(DOODLE_TOUCH_UP, touch.state);
}

static void lost_report_ends_the_stroke(void)
{
	struct doodle_touch touch = {.state = DOODLE_TOUCH_DOWN};

	CHECK_EQUAL(DOODLE_TOUCH_LIFTED, doodle_touch_lost(&touch));
	CHECK_EQUAL(DOODLE_TOUCH_UP, touch.state);
}

int main(void)
{
	RUN(one_finger_moves_and_lifts, "a finger gives its places until it is lifted");
	RUN(idle_report_of_the_board_is_no_touch, "the idle report of the board is no touch");
	RUN(bytes_from_a_wrong_address_are_no_touch, "bytes from a wrong address are no touch");
	RUN(second_finger_draws_nothing, "a second finger draws nothing");
	RUN(finger_that_stays_after_the_first_one_draws_nothing,
	    "a finger that stays after the first one was lifted draws nothing");
	RUN(broken_reports_end_the_stroke, "a broken report ends the stroke");
	RUN(palm_ends_the_stroke_and_other_messages_change_nothing,
	    "a palm ends the stroke, and other messages change nothing");
	RUN(lost_report_ends_the_stroke, "a lost report ends the stroke");
	return test_result("touch");
}
