#pragma once
#include <stdint.h>

namespace pad {
enum Key : uint8_t {
    up = 1, down = 2, left = 4, right = 8, walk = 16,
    jump = 32, draw = 64, action = 128
};

struct Command {
    uint8_t motion;
    bool leap;
    bool shoot;
};

// One contact is sufficient. The sensor reports 466 x 466, the panel has a
// separate 468 x 468 scanout. All times are modulo 2^32 milliseconds.
class Touch {
    static constexpr uint32_t hold_ms = 140;
    static constexpr uint32_t double_ms = 230;
    static constexpr int center = 233;
    static constexpr int dead = 42;
    static constexpr int slop = 20;
    static constexpr int pair_radius = 54;
    bool pressed = false, moved = false, pending = false, paired = false;
    uint32_t began = 0, ended = 0;
    int x = 0, y = 0, origin_x = 0, origin_y = 0, first_x = 0, first_y = 0;
    Command out = {};

    static bool far(int ax, int ay, int bx, int by, int limit) {
        const int dx = ax - bx, dy = ay - by;
        return dx * dx + dy * dy > limit * limit;
    }

    void direction() {
        const int dx = x - center, dy = y - center;
        const int ax = dx < 0 ? -dx : dx, ay = dy < 0 ? -dy : dy;
        if (dx * dx + dy * dy <= dead * dead) {
            out.motion = 0;
            return;
        }
        // Near a diagonal keep the current axis to absorb touch jitter.
        bool horizontal = ax > ay;
        if (ax - ay < 12 && ay - ax < 12 && out.motion)
            horizontal = (out.motion & (left | right)) != 0;
        out.motion = horizontal ? (dx < 0 ? left : right)
                                : (walk | (dy < 0 ? up : down));
    }

    void finish_single() {
        pending = paired = false;
        out.leap = true;
    }

    void advance(uint32_t now) {
        if (pressed && now - began >= hold_ms) {
            if (paired) finish_single();
            direction();
        }
        if (pending && !paired && now - ended >= double_ms) finish_single();
    }

public:
    void cancel() { *this = Touch{}; }

    void contact(uint32_t now, bool active, int px, int py) {
        if (active && (px < 0 || py < 0 || px >= 466 || py >= 466)) {
            cancel();
            return;
        }
        advance(now);
        if (active) {
            x = px;
            y = py;
            if (!pressed) {
                if (pending && far(x, y, first_x, first_y, pair_radius)) finish_single();
                paired = pending;
                pressed = true;
                began = now;
                origin_x = x;
                origin_y = y;
                moved = false;
            }
            moved |= far(x, y, origin_x, origin_y, slop);
            if (moved && paired) finish_single();
            if (now - began >= hold_ms) direction();
            return;
        }
        if (!pressed) return;
        pressed = false;
        out.motion = 0;
        if (now - began < hold_ms && !moved) {
            if (paired) {
                out.shoot = true;
                pending = paired = false;
            } else {
                first_x = origin_x;
                first_y = origin_y;
                ended = now;
                pending = true;
            }
        }
    }

    Command poll(uint32_t now) {
        advance(now);
        const Command result = out;
        out.shoot = out.leap = false;
        return result;
    }
};

enum class Arms { unavailable, holstered, changing, ready };

// One request can span both the draw and aim animations. Stop on the first
// volley, or after 1.5 simulation seconds if the shot never becomes possible.
struct Fire {
    int remaining = 0;
    bool drew = false;
    uint32_t initial = 0;

    uint8_t tick(bool request, Arms arms, uint32_t used) {
        if (request && remaining == 0) {
            initial = used;
            remaining = 45;
            drew = false;
        }
        if (arms == Arms::unavailable || used != initial) remaining = 0;
        if (!remaining) return 0;
        --remaining;
        if (arms == Arms::holstered && !drew) {
            drew = true;
            return draw;
        }
        return arms == Arms::ready ? action : 0;
    }
};

// A timing fixture, not a recorded route. Each row lasts a fixed number
// of simulation ticks, independent of how often the screen is refreshed.
inline Command replay(unsigned tick) {
    tick %= 240;
    Command c = {};
    if (tick < 60) c.motion = up | walk;
    else if (tick < 90) c.motion = right;
    else if (tick < 150) c.motion = down | walk;
    else if (tick < 180) c.motion = left;
    c.leap = tick == 180;
    c.shoot = tick == 210;
    return c;
}
} // namespace pad
