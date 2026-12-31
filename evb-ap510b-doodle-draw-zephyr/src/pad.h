#ifndef DOODLE_PAD_H
#define DOODLE_PAD_H

#include <stdbool.h>
#include <stdint.h>

/*
 * The touch chip CHSC5816 of the display module. The workspace has a driver for it, but its I2C
 * driver now sends the bytes of a register address in the opposite order from what that touch
 * driver was written for. The chip then answers from another address, and each answer looks like a
 * finger that rests on one place.
 */

/*
 * Starts the chip. `report` runs in the system work queue, once for each move and each lift.
 * Returns NULL, or what is wrong.
 */
const char *pad_start(void (*report)(int16_t x, int16_t y, bool down));

#endif
