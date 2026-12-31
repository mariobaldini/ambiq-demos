#include "model.h"

#include "picture.h"

#define CONV(count)  {.kind = DOODLE_CONV, .channels = (count), .step = 1}
#define DOWN(count)  {.kind = DOODLE_CONV, .channels = (count), .step = 2}
#define KEEP(count)  {.kind = DOODLE_CONV, .channels = (count), .step = 1, .keep = true}
#define ADD(count)   {.kind = DOODLE_CONV, .channels = (count), .step = 1, .add = true}
/* Each block is two layers, and the second adds the input of the first. */
#define BLOCK(count) KEEP(count), ADD(count)

/*
 * The digits, the letters, "writing" (any written word) and the two words "ambiq" and "ces" come
 * from EMNIST and from characters written with a pen, all others from Quick, Draw!. The list holds
 * things that people draw often and no two that look alike, so each is guessed well. Each name but
 * "writing" has a picture.
 */
const char *const doodle_model_names[DOODLE_MODEL_NAMES] = {
	"airplane",   "ambiq",      "apple",         "axe",         "backpack",   "banana",
	"basketball", "bat",        "bathtub",       "bed",         "bee",        "bicycle",
	"bird",       "book",       "bread",         "bridge",      "broom",      "bucket",
	"bus",        "butterfly",  "cactus",        "cake",        "camera",     "campfire",
	"candle",     "car",        "carrot",        "castle",      "cat",        "cell phone",
	"ces",        "chair",      "church",        "circle",      "clock",      "cloud",
	"cookie",     "couch",      "cow",           "crab",        "crown",      "cup",
	"diamond",    "dog",        "donut",         "door",        "drums",      "duck",
	"ear",        "elephant",   "envelope",      "eye",         "eyeglasses", "fish",
	"flashlight", "flower",     "flying saucer", "foot",        "fork",       "frog",
	"giraffe",    "grapes",     "guitar",        "hamburger",   "hammer",     "hand",
	"hat",        "headphones", "heart",         "helicopter",  "horse",      "hot dog",
	"hourglass",  "house",      "ice cream",     "key",         "knife",      "ladder",
	"laptop",     "leaf",       "letter a",      "letter b",    "letter c",   "letter d",
	"letter e",   "letter f",   "letter g",      "letter h",    "letter i",   "letter j",
	"letter k",   "letter l",   "letter m",      "letter n",    "letter p",   "letter q",
	"letter r",   "letter s",   "letter t",      "letter u",    "letter v",   "letter w",
	"letter x",   "letter y",   "letter z",      "light bulb",  "lightning",  "lion",
	"lollipop",   "microphone", "monkey",        "moon",        "mountain",   "mouse",
	"mouth",      "mushroom",   "nose",          "number 0",    "number 1",   "number 2",
	"number 3",   "number 4",   "number 5",      "number 6",    "number 7",   "number 8",
	"number 9",   "octopus",    "owl",           "palm tree",   "pants",      "paper clip",
	"parachute",  "pear",       "pencil",        "penguin",     "piano",      "pig",
	"pineapple",  "pizza",      "rabbit",        "rain",        "rainbow",    "sailboat",
	"saw",        "scissors",   "sea turtle",    "shark",       "sheep",      "shoe",
	"skateboard", "skull",      "skyscraper",    "smiley face", "snail",      "snake",
	"snowflake",  "snowman",    "soccer ball",   "sock",        "spider",     "spoon",
	"square",     "star",       "stick figure",  "stop sign",   "strawberry", "sun",
	"sword",      "t-shirt",    "table",         "teapot",      "teddy-bear", "television",
	"tent",       "toilet",     "tooth",         "toothbrush",  "tornado",    "traffic light",
	"train",      "tree",       "triangle",      "truck",       "trumpet",    "umbrella",
	"watermelon", "whale",      "wheel",         "wine glass",  "writing",
};

static const struct doodle_layer layers[] = {
	CONV(16),
	DOWN(48),
	BLOCK(48),
	BLOCK(48),
	DOWN(96),
	BLOCK(96),
	BLOCK(96),
	DOWN(192),
	BLOCK(192),
	BLOCK(192),
	BLOCK(192),
	DOWN(256),
	{.kind = DOODLE_MEAN},
	{.kind = DOODLE_DENSE, .channels = DOODLE_MODEL_NAMES},
};

const char *doodle_model_plan(struct doodle_net *net)
{
	return doodle_net_plan(net, DOODLE_PICTURE_SIDE, layers,
			       sizeof(layers) / sizeof(layers[0]));
}

struct doodle_net_buffers doodle_model_buffers(struct doodle_model_memory *memory)
{
	struct doodle_net_buffers buffers = {.sums = memory->sums, .kernel = memory->kernel};

	for (size_t at = 0; at < DOODLE_NET_BUFFERS; at++) {
		buffers.values[at] = memory->values[at];
	}
	return buffers;
}
