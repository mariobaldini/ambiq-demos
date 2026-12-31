#ifndef DOODLE_TEST_H
#define DOODLE_TEST_H

#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int test_failures;
static int test_count;
static const char *test_name;

#define CHECK(condition)                                                                           \
	do {                                                                                       \
		if (!(condition)) {                                                                \
			printf("%s:%d: %s: %s is false\n", __FILE__, __LINE__, test_name,          \
			       #condition);                                                        \
			test_failures += 1;                                                        \
			return;                                                                    \
		}                                                                                  \
	} while (0)

#define CHECK_EQUAL(expected, actual)                                                              \
	do {                                                                                       \
		long long test_expected = (long long)(expected);                                   \
		long long test_actual = (long long)(actual);                                       \
		if (test_expected != test_actual) {                                                \
			printf("%s:%d: %s: expected %lld, found %lld\n", __FILE__, __LINE__,       \
			       test_name, test_expected, test_actual);                             \
			test_failures += 1;                                                        \
			return;                                                                    \
		}                                                                                  \
	} while (0)

#define CHECK_TEXT(expected, actual)                                                               \
	do {                                                                                       \
		if (strcmp((expected), (actual)) != 0) {                                           \
			printf("%s:%d: %s: expected \"%s\", found \"%s\"\n", __FILE__, __LINE__,   \
			       test_name, (expected), (actual));                                   \
			test_failures += 1;                                                        \
			return;                                                                    \
		}                                                                                  \
	} while (0)

#define CHECK_BYTES(expected, actual, count)                                                       \
	do {                                                                                       \
		const unsigned char *test_expected = (const unsigned char *)(expected);            \
		const unsigned char *test_actual = (const unsigned char *)(actual);                \
		for (size_t test_at = 0; test_at < (size_t)(count); test_at++) {                   \
			if (test_expected[test_at] != test_actual[test_at]) {                      \
				printf("%s:%d: %s: byte %zu: expected %u, found %u\n", __FILE__,   \
				       __LINE__, test_name, test_at, test_expected[test_at],       \
				       test_actual[test_at]);                                      \
				test_failures += 1;                                                \
				return;                                                            \
			}                                                                          \
		}                                                                                  \
	} while (0)

/* A test is a function of no arguments, and its text says what the code must do. */
#define RUN(function, text)                                                                        \
	do {                                                                                       \
		test_name = (text);                                                                \
		test_count += 1;                                                                   \
		function();                                                                        \
	} while (0)

static inline int test_result(const char *file)
{
	if (test_failures != 0) {
		printf("%s: %d of %d tests failed\n", file, test_failures, test_count);
		return 1;
	}
	printf("%s: all %d tests passed\n", file, test_count);
	return 0;
}

/* The same numbers on every machine and compiler, unlike rand(). */
static inline uint64_t test_random(uint64_t *state)
{
	uint64_t value = (*state += 0x9e3779b97f4a7c15u);

	value = (value ^ (value >> 30)) * 0xbf58476d1ce4e5b9u;
	value = (value ^ (value >> 27)) * 0x94d049bb133111ebu;
	return value ^ (value >> 31);
}

/* A number from `low` to `high`, both included. */
static inline int64_t test_between(uint64_t *state, int64_t low, int64_t high)
{
	return low + (int64_t)(test_random(state) % (uint64_t)(high - low + 1));
}

/* A whole file in memory that the caller frees, or NULL. */
static inline unsigned char *test_read(const char *path, size_t *size)
{
	FILE *file = fopen(path, "rb");
	unsigned char *bytes = NULL;
	long length;

	if (file == NULL) {
		return NULL;
	}
	if (fseek(file, 0, SEEK_END) == 0 && (length = ftell(file)) >= 0 &&
	    fseek(file, 0, SEEK_SET) == 0) {
		bytes = malloc((size_t)length + 1);
		if (bytes != NULL && fread(bytes, 1, (size_t)length, file) != (size_t)length) {
			free(bytes);
			bytes = NULL;
		}
		*size = (size_t)length;
	}
	fclose(file);
	return bytes;
}

#endif
