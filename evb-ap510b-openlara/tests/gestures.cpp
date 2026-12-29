#include "controls.h"
#include <assert.h>
#include <stdio.h>
using namespace pad;

static void test_hold(int x, int y, uint8_t expected) {
    Touch t;
    t.contact(5, true, x, y);
    assert(t.poll(144).motion == 0);
    assert(t.poll(145).motion == expected);
    assert(t.poll(5000).motion == expected);
    t.contact(5001, false, 0, 0);
    const auto end = t.poll(5500);
    assert(!end.shoot && !end.leap && end.motion == 0);
}

static void tap(Touch &t, uint32_t start, int x = 200, int y = 200) {
    t.contact(start, true, x, y);
    t.contact(start + 60, false, 0, 0);
}

int main() {
    test_hold(233, 30, up | walk);
    test_hold(233, 432, down | walk);
    test_hold(30, 230, left);
    test_hold(432, 236, right);
    test_hold(232, 234, 0);
    Touch t;
    t.contact(0, true, 220, 45);
    assert(t.poll(200).motion == (up | walk));
    t.contact(250, true, 129, 132);
    assert(t.poll(251).motion == (up | walk)); // small diagonal jitter
    t.contact(255, true, 80, 211);
    assert(t.poll(256).motion == left);
    t.contact(260, true, 231, 234);
    assert(t.poll(261).motion == 0);
    t.contact(262, false, 0, 0);
    tap(t, 500);
    assert(!t.poll(789).leap);
    auto command = t.poll(790);
    assert(command.leap && !command.shoot && !command.motion);
    assert(!t.poll(801).leap);
    tap(t, 900);
    tap(t, 1020, 207, 208);
    command = t.poll(1100);
    assert(!command.leap && command.shoot && !command.motion);
    command = t.poll(1450);
    assert(!command.leap && !command.shoot);
    tap(t, 1500);
    t.contact(1780, true, 210, 212);
    assert(!t.poll(1815).leap); // second press came in before the deadline
    t.contact(1850, false, 0, 0);
    assert(t.poll(1850).shoot);
    tap(t, 2000, 25, 220);
    tap(t, 2110, 410, 210);
    command = t.poll(2180);
    assert(!command.shoot && command.leap);
    assert(t.poll(2500).leap);
    t.contact(2600, true, 200, 230);
    t.contact(2630, true, 160, 225);
    t.contact(2650, false, 0, 0);
    assert(!t.poll(3000).leap); // quick drag
    tap(t, 3100);
    t.contact(3200, true, 200, 200);
    command = t.poll(3350);
    assert(command.leap && !command.shoot);
    t.contact(3400, true, 466, 120);
    assert(!t.poll(3800).motion);
    tap(t, 4000);
    t.cancel();
    assert(!t.poll(4500).leap);
    tap(t, UINT32_MAX - 89);
    tap(t, 50);
    assert(t.poll(120).shoot);
    Fire f;
    assert(f.tick(true, Arms::unavailable, 0) == 0);
    assert(f.tick(false, Arms::ready, 0) == 0);
    assert(f.tick(true, Arms::holstered, 4) == draw);
    assert(!f.tick(false, Arms::holstered, 4));
    assert(!f.tick(false, Arms::changing, 4));
    assert(f.tick(false, Arms::ready, 4) == action);
    assert(f.tick(false, Arms::ready, 6) == 0);
    assert(f.tick(true, Arms::ready, 6) == action);
    for (int i = 1; i < 45; ++i) assert(f.tick(false, Arms::ready, 6) == action);
    assert(!f.tick(false, Arms::ready, 6));
    printf("PASS holds, slide, dead zone, tap timing, cancel, clock wrap and fire sequencing\n");
}
