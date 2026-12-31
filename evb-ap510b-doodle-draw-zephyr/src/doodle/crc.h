#ifndef DOODLE_CRC_H
#define DOODLE_CRC_H

#include <stddef.h>
#include <stdint.h>

/* CRC-32 of IEEE 802.3, as zlib and the trainers compute it. */
#define DOODLE_CRC32_START 0xffffffffu

uint32_t doodle_crc32_update(uint32_t state, const uint8_t *bytes, size_t count);

static inline uint32_t doodle_crc32_end(uint32_t state)
{
	return state ^ 0xffffffffu;
}

#endif
