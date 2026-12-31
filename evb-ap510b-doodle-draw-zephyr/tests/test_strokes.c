#include "strokes.h"
#include "test.h"

static struct doodle_point points[8];
static uint16_t ends[3];
static struct doodle_drawing drawing;

static const char *parse(const char *text)
{
	return doodle_strokes_parse(text, strlen(text), points, 8, ends, 3, &drawing);
}

static void each_line_is_a_stroke(void)
{
	CHECK(parse("1,2 30,40\n5,6\n") == NULL);
	CHECK_EQUAL(3, drawing.point_count);
	CHECK_EQUAL(2, drawing.stroke_count);
	CHECK(drawing.points == points);
	CHECK(drawing.ends == ends);
	CHECK_EQUAL(1, points[0].x);
	CHECK_EQUAL(2, points[0].y);
	CHECK_EQUAL(30, points[1].x);
	CHECK_EQUAL(40, points[1].y);
	CHECK_EQUAL(5, points[2].x);
	CHECK_EQUAL(6, points[2].y);
	CHECK_EQUAL(2, ends[0]);
	CHECK_EQUAL(3, ends[1]);
}

static void spare_space_is_skipped(void)
{
	CHECK(parse("\n  7,8\t9,10 \r\n\n11,12") == NULL);
	CHECK_EQUAL(3, drawing.point_count);
	CHECK_EQUAL(2, drawing.stroke_count);
	CHECK_EQUAL(2, ends[0]);
	CHECK_EQUAL(3, ends[1]);
	CHECK_EQUAL(11, points[2].x);
	CHECK_EQUAL(12, points[2].y);
	CHECK(parse("") == NULL);
	CHECK_EQUAL(0, drawing.point_count);
	CHECK_EQUAL(0, drawing.stroke_count);
}

static void notes_are_skipped(void)
{
	CHECK(parse("# A house: 1,2 3,4\n5,6 7,8\n  # the roof\n9,10\n#") == NULL);
	CHECK_EQUAL(3, drawing.point_count);
	CHECK_EQUAL(2, drawing.stroke_count);
	CHECK_EQUAL(5, points[0].x);
	CHECK_EQUAL(9, points[2].x);
	CHECK_EQUAL(2, ends[0]);
	CHECK_EQUAL(3, ends[1]);
	/* A note starts a line. After points the sign is wrong text. */
	CHECK_TEXT("a point is two numbers with a comma between them, such as 12,34",
		   parse("1,2 # the first point"));
}

static void text_ends_at_its_length(void)
{
	CHECK(doodle_strokes_parse("1,2\n3,4\n", 3, points, 8, ends, 3, &drawing) == NULL);
	CHECK_EQUAL(1, drawing.point_count);
	CHECK(doodle_strokes_parse("1,25", 3, points, 8, ends, 3, &drawing) == NULL);
	CHECK_EQUAL(2, points[0].y);
}

static void wrong_text_is_named(void)
{
	CHECK_TEXT("a point is two numbers with a comma between them, such as 12,34", parse("1;2"));
	CHECK_TEXT("a point is two numbers with a comma between them, such as 12,34", parse("1,"));
	CHECK_TEXT("a point is two numbers with a comma between them, such as 12,34", parse(",2"));
	CHECK_TEXT("a point is two numbers with a comma between them, such as 12,34",
		   parse("1,2,3"));
	CHECK_TEXT("a point is two numbers with a comma between them, such as 12,34",
		   parse("-1,2"));
	CHECK_TEXT("a point is two numbers with a comma between them, such as 12,34",
		   parse("1,2x"));
	CHECK_TEXT("a number is larger than 32767", parse("32768,1"));
	CHECK_TEXT("a number is larger than 32767", parse("1,99999999999999999999"));
	CHECK(parse("32767,32767") == NULL);
	CHECK_EQUAL(32767, points[0].x);
}

static void long_drawing_is_refused(void)
{
	CHECK(parse("1,1 2,2 3,3 4,4\n5,5 6,6 7,7 8,8") == NULL);
	CHECK_TEXT("the drawing has more points than fit",
		   parse("1,1 2,2 3,3 4,4\n5,5 6,6 7,7 8,8 9,9"));
	CHECK(parse("1,1\n2,2\n3,3") == NULL);
	CHECK_TEXT("the drawing has more strokes than fit", parse("1,1\n2,2\n3,3\n4,4"));
}

int main(void)
{
	RUN(each_line_is_a_stroke, "each line of the text is one stroke of x,y points");
	RUN(spare_space_is_skipped, "empty lines and spare space make no stroke");
	RUN(notes_are_skipped, "a line that starts with # is a note and makes no stroke");
	RUN(text_ends_at_its_length, "the text ends at its length, not at a zero byte");
	RUN(wrong_text_is_named, "text that is no point is refused with what is wrong");
	RUN(long_drawing_is_refused, "a drawing with more points or strokes than fit is refused");
	return test_result("strokes");
}
