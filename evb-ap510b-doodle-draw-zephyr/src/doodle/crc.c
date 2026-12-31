#include "crc.h"

uint32_t doodle_crc32_update(uint32_t state, const uint8_t *bytes, size_t count)
{
	/* Half a byte at a time: 16 words of table instead of 256, which the pictures do not miss.
	 */
	static const uint32_t table[16] = {
		0x00000000, 0x1db71064, 0x3b6e20c8, 0x26d930ac, 0x76dc4190, 0x6b6b51f4,
		0x4db26158, 0x5005713c, 0xedb88320, 0xf00f9344, 0xd6d6a3e8, 0xcb61b38c,
		0x9b64c2b0, 0x86d3d2d4, 0xa00ae278, 0xbdbdf21c,
	};

	for (size_t at = 0; at < count; at++) {
		state ^= bytes[at];
		state = table[state & 15] ^ (state >> 4);
		state = table[state & 15] ^ (state >> 4);
	}
	return state;
}
