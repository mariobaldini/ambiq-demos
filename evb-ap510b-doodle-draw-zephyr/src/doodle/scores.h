#ifndef DOODLE_SCORES_H
#define DOODLE_SCORES_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/* The network gives its scores in steps of 1/256 of a natural logarithm. */
#define DOODLE_SCORES_UNIT 256

/*
 * A best guess with less than this share of 1000 is weak. On the test drawings the limit hides 1 of
 * 100 right guesses and 3 of 10 wrong ones. A higher limit hides as many right ones as wrong ones.
 */
#define DOODLE_SCORES_SURE 400

struct doodle_guess {
	uint16_t class;
	uint16_t per_mille;
};

/* The three highest of at least three scores, highest first, each with its share of the whole. */
void doodle_scores_rank(const int32_t *scores, size_t count, struct doodle_guess best[3]);

bool doodle_scores_sure(const struct doodle_guess best[3]);

#endif
