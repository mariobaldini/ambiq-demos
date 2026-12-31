#include "scores.h"
#include "test.h"

#include <math.h>
#include <stdbool.h>

#define COUNT(array) (sizeof(array) / sizeof((array)[0]))
#define ONE          ((uint64_t)1 << 24)
#define WHOLE_STEPS  18
/* From this gap on a class weighs nothing, whatever the tables hold. */
#define CUT          (WHOLE_STEPS * DOODLE_SCORES_UNIT)

static uint32_t whole_steps[WHOLE_STEPS];
static uint32_t fine_steps[DOODLE_SCORES_UNIT];

static void expect_rank(const struct doodle_guess expected[3], const int32_t *scores, size_t count)
{
	struct doodle_guess actual[3];

	doodle_scores_rank(scores, count, actual);
	for (size_t at = 0; at < 3; at++) {
		CHECK_EQUAL(expected[at].class, actual[at].class);
		CHECK_EQUAL(expected[at].per_mille, actual[at].per_mille);
	}
}

static void equal_scores_share_equally(void)
{
	const int32_t scores[] = {40, 40, 40};
	const struct doodle_guess expected[3] = {{0, 333}, {1, 333}, {2, 333}};

	expect_rank(expected, scores, COUNT(scores));
}

static void natural_steps_give_shares_of_e(void)
{
	/*
	 * 1, 1/e and 1/e^2 add up to 1.503215, so the shares are 0.665241, 0.244728 and
	 * 0.090031.
	 */
	const int32_t scores[] = {-256, -512, 0};
	const struct doodle_guess expected[3] = {{2, 665}, {0, 245}, {1, 90}};

	expect_rank(expected, scores, COUNT(scores));
}

static void half_step_uses_fine_table(void)
{
	/*
	 * 1 and 0.606531 add up to 1.606531, so the shares are 0.622459 and 0.377541. The third
	 * class is too far below to count.
	 */
	const int32_t scores[] = {-90000, 1000, -2000000000, 872};
	const struct doodle_guess expected[3] = {{1, 622}, {3, 378}, {0, 0}};

	expect_rank(expected, scores, COUNT(scores));
}

static void equal_scores_keep_class_order(void)
{
	const int32_t scores[] = {5, 9, 9, 9, 9};
	struct doodle_guess actual[3];

	doodle_scores_rank(scores, COUNT(scores), actual);
	CHECK_EQUAL(1, actual[0].class);
	CHECK_EQUAL(2, actual[1].class);
	CHECK_EQUAL(3, actual[2].class);
	/*
	 * The other class is 4/256 of a step lower and weighs 0.984496, so each of the four gets
	 * 1/4.984496 = 0.200622.
	 */
	CHECK_EQUAL(201, actual[0].per_mille);
}

static void widest_gap_does_not_overflow(void)
{
	const int32_t scores[] = {INT32_MIN, INT32_MAX, INT32_MIN};
	const struct doodle_guess expected[3] = {{1, 1000}, {0, 0}, {2, 0}};

	expect_rank(expected, scores, COUNT(scores));
}

static void half_a_thousandth_rounds_up(void)
{
	/* Each of 16 equal scores has 62.5 thousandths. */
	const int32_t scores[16] = {0};
	const struct doodle_guess expected[3] = {{0, 63}, {1, 63}, {2, 63}};

	expect_rank(expected, scores, COUNT(scores));
}

static void fewer_than_three_give_no_guess(void)
{
	const int32_t scores[] = {7, 9};

	for (size_t count = 0; count < 3; count++) {
		struct doodle_guess actual[3] = {{77, 77}, {77, 77}, {77, 77}};

		doodle_scores_rank(scores, count, actual);
		for (size_t at = 0; at < 3; at++) {
			CHECK_EQUAL(0, actual[at].class);
			CHECK_EQUAL(0, actual[at].per_mille);
		}
	}
}

/*
 * Rounding settles a value only when it lies further from a half than `long double` can be wrong.
 * Its error stays below a millionth of a unit even where it is no wider than `double`.
 */
static bool recompute(uint32_t *steps, size_t count, long double step)
{
	for (size_t index = 0; index < count; index++) {
		long double value = expl(-step * (long double)index) * (long double)ONE;

		if (fabsl(value - floorl(value) - 0.5L) < 1e-6L) {
			printf("long double cannot settle value %zu of %zu\n", index, count);
			return false;
		}
		steps[index] = (uint32_t)roundl(value);
	}
	return true;
}

static bool tables_recomputed(void)
{
	return recompute(whole_steps, WHOLE_STEPS, 1.0L) &&
	       recompute(fine_steps, DOODLE_SCORES_UNIT, 1.0L / DOODLE_SCORES_UNIT);
}

static uint64_t share(uint64_t weight, uint64_t total)
{
	return (weight * 1000 + total / 2) / total;
}

static bool guess_is(int32_t gap, struct doodle_guess actual, unsigned int class,
		     uint64_t per_mille)
{
	if (actual.class == class && actual.per_mille == per_mille) {
		return true;
	}
	printf("gap %" PRId32 ": expected class %u with %" PRIu64 ", found class %u with %u\n", gap,
	       class, per_mille, (unsigned int)actual.class, (unsigned int)actual.per_mille);
	return false;
}

static bool pair_shares(int32_t gap, uint64_t weight)
{
	const int32_t scores[] = {0, -gap, INT32_MIN};
	const uint64_t total = ONE + weight;
	struct doodle_guess actual[3];

	doodle_scores_rank(scores, COUNT(scores), actual);
	return guess_is(gap, actual[0], 0, share(ONE, total)) &&
	       guess_is(gap, actual[1], 1, share(weight, total)) && guess_is(gap, actual[2], 2, 0);
}

/* A gap that needs one table takes 1.0 from the other, so its weight is the table value. */
static void table_values_give_pair_shares(void)
{
	CHECK(tables_recomputed());
	for (int32_t index = 0; index < WHOLE_STEPS; index++) {
		CHECK(pair_shares(index * DOODLE_SCORES_UNIT, whole_steps[index]));
	}
	for (int32_t index = 0; index < DOODLE_SCORES_UNIT; index++) {
		CHECK(pair_shares(index, fine_steps[index]));
	}
}

static uint64_t weight_of(int32_t gap)
{
	if (gap >= CUT) {
		return 0;
	}

	const uint64_t whole = whole_steps[gap / DOODLE_SCORES_UNIT];
	const uint64_t fine = fine_steps[gap % DOODLE_SCORES_UNIT];

	return (whole * fine + ONE / 2) >> 24;
}

/*
 * A share shows a weight to a thousandth only, so the test weighs each gap on a balance. More
 * classes bring the sum of all weights to the last sum at which the best class keeps its share.
 * There a weight that is one unit too heavy costs the best class a thousandth. One more class of
 * weight 1 costs it too, unless the weight is too light.
 */
static void gaps_weigh_exactly(void)
{
	CHECK(tables_recomputed());
	/* The classes that fill the sum must weigh what the whole steps hold, down to 1. */
	CHECK_EQUAL(ONE, whole_steps[0]);
	CHECK_EQUAL(ONE, fine_steps[0]);
	CHECK_EQUAL(1, whole_steps[WHOLE_STEPS - 1]);
	for (int32_t gap = 0; gap <= CUT; gap++) {
		int32_t scores[40] = {0, -gap, INT32_MIN};
		size_t count = 3;
		const uint64_t total = ONE + weight_of(gap);
		const uint64_t kept = share(ONE, total);
		uint64_t missing = 0;
		struct doodle_guess actual[3];

		while (share(ONE, total + missing + 1) == kept) {
			missing += 1;
		}
		for (int32_t step = 0; step < WHOLE_STEPS; step++) {
			while (missing >= whole_steps[step]) {
				CHECK(count + 1 < COUNT(scores));
				scores[count] = -step * DOODLE_SCORES_UNIT;
				count += 1;
				missing -= whole_steps[step];
			}
		}
		doodle_scores_rank(scores, count, actual);
		CHECK(guess_is(gap, actual[0], 0, kept));

		scores[count] = -(WHOLE_STEPS - 1) * DOODLE_SCORES_UNIT;
		doodle_scores_rank(scores, count + 1, actual);
		CHECK(guess_is(gap, actual[0], 0, kept - 1));
	}
}

static void weak_best_is_not_sure(void)
{
	const struct doodle_guess weak[3] = {{4, 399}, {2, 300}, {7, 100}};
	const struct doodle_guess enough[3] = {{4, 400}, {2, 300}, {7, 100}};
	const struct doodle_guess strong[3] = {{4, 1000}, {2, 0}, {7, 0}};

	CHECK(!doodle_scores_sure(weak));
	CHECK(doodle_scores_sure(enough));
	CHECK(doodle_scores_sure(strong));
}

int main(void)
{
	RUN(equal_scores_share_equally, "equal scores share the whole equally");
	RUN(natural_steps_give_shares_of_e,
	    "one and two natural steps below the best give the shares of e");
	RUN(half_step_uses_fine_table, "half a natural step uses the fine table");
	RUN(equal_scores_keep_class_order, "equal scores keep the order of their classes");
	RUN(widest_gap_does_not_overflow, "the widest gap between two scores does not overflow");
	RUN(half_a_thousandth_rounds_up, "a share of half a thousandth rounds up");
	RUN(fewer_than_three_give_no_guess,
	    "fewer than three scores give three guesses of class 0 with no share");
	RUN(table_values_give_pair_shares,
	    "a pair of scores with the gap of a table value gives the shares of that value, "
	    "recomputed");
	RUN(gaps_weigh_exactly,
	    "each gap weighs what the recomputed tables give, to the last unit");
	RUN(weak_best_is_not_sure, "a best guess with less than 40% of the whole is not sure");
	return test_result("scores");
}
