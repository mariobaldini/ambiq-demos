#include "controls.h"

// Only touch recognition is exposed. The preview has no engine or game data.
static pad::Touch touch;
extern "C" void contact(unsigned int ms, int active, int x, int y) {
    touch.contact(ms, active != 0, x, y);
}
extern "C" int sample(unsigned int ms) {
    auto c = touch.poll(ms);
    return c.motion | (c.leap ? pad::jump : 0) | (c.shoot ? pad::action : 0);
}
extern "C" void cancel() { touch.cancel(); }
