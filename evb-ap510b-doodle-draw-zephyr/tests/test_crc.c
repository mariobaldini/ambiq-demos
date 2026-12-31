#include "crc.h"
#include "test.h"

static void check_value_of_the_standard(void)
{
	const uint8_t digits[] = "123456789";

	CHECK_EQUAL(0xcbf43926u,
		    doodle_crc32_end(doodle_crc32_update(DOODLE_CRC32_START, digits, 9)));
}

static void parts_give_the_sum_of_the_whole(void)
{
	const uint8_t digits[] = "123456789";
	uint32_t state = doodle_crc32_update(DOODLE_CRC32_START, digits, 4);

	state = doodle_crc32_update(state, digits + 4, 0);
	state = doodle_crc32_update(state, digits + 4, 5);
	CHECK_EQUAL(0xcbf43926u, doodle_crc32_end(state));
}

static void no_bytes_give_zero(void)
{
	CHECK_EQUAL(0, doodle_crc32_end(DOODLE_CRC32_START));
}

int main(void)
{
	RUN(check_value_of_the_standard, "the digits 1 to 9 give the check value of the standard");
	RUN(parts_give_the_sum_of_the_whole, "bytes given in parts give the sum of the whole");
	RUN(no_bytes_give_zero, "no bytes give the sum 0");
	return test_result("crc");
}
