#include "study.h"
#include <stdio.h>

#define CHECK(expr) do { if (!(expr)) { printf("FAIL line %d\n", __LINE__); return 1; } } while (0)

// Hash every RGB565 pixel of each presented frame. Two loops must match
// even though the 30 Hz input clock advances twice per render.
static uint32_t fold(uint32_t h) {
    const uint16_t *p = study_draw();
    for (int i = 0; i < render_w * render_h; ++i) h = (h ^ p[i]) * 16777619u;
    return h;
}

static void touch(uint32_t t, bool down, int x, int y) {
    struct contact e = { t, x, y, down };
    study_contact(e);
}

int main(void) {
#ifdef __ZEPHYR__
    engine_heap_init();
    // Exercise a level-sized allocation as well as the small test scene.
    uint8_t *probe = engine_resize(NULL, 2533634);
    probe[0] = 11;
    probe[2533633] = 33;
    probe = engine_resize(probe, 2 * 2533634);
    CHECK(probe[0] == 11 && probe[2533633] == 33);
    CHECK(engine_peak() >= 2 * 2533634);
    engine_free(probe);
#endif
    study_begin();
    uint32_t previous = 0;
    for (int lap = 0; lap < 2; ++lap) {
        uint32_t hash = 2166136261u;
        int jumps = 0, draws = 0, shots = 0;
        for (int i = 0; i < 240; ++i) {
            const unsigned mask = study_tick(8000 * lap + (i * 1000) / 30);
            if (i < 60) CHECK(mask == 17);
            else if (i < 90) CHECK(mask == 8);
            else if (i < 150) CHECK(mask == 18);
            else if (i < 180) CHECK(mask == 4);
            jumps += !!(mask & 32);
            draws += !!(mask & 64);
            shots += !!(mask & 128);
            if (!(i & 1)) hash = fold(hash);
            if (i == 0) {
                const uint16_t *p = study_draw();
                CHECK(p[119 * render_w + 160] != 0 && p[0] == 0);
            }
        }
        printf("replay %d: 240 ticks, 120 frames, hash %08x, jump %d draw %d fire %d\n",
               lap, (unsigned)hash, jumps, draws, shots);
        CHECK(jumps == 1 && draws == 1 && shots == 1);
        CHECK(hash && (!lap || previous == hash));
        previous = hash;
    }
    touch(16000, true, 233, 22);
    CHECK(study_tick(16001) == 0);
    CHECK(study_tick(16140) == 17);
    touch(16200, true, 22, 233);
    CHECK(study_tick(16200) == 4);
    touch(16300, true, 445, 233);
    CHECK(study_tick(16300) == 8);
    touch(16400, true, 225, 421);
    CHECK(study_tick(16400) == 18);
    touch(16500, false, 0, 0);
    CHECK(study_tick(16500) == 0);
    touch(16600, true, 240, 30);
    touch(16660, false, 0, 0);
    CHECK(study_tick(16889) == 0);
    CHECK(study_tick(16890) == 32);
    CHECK(study_tick(16923) == 0);
    study_reset();
    touch(17000, true, 240, 213);
    touch(17050, false, 0, 0);
    touch(17150, true, 240, 214);
    touch(17220, false, 0, 0);
    CHECK(study_tick(17220) == 64);
    for (int i = 1; i <= 7; ++i) CHECK(study_tick(17220 + i * 33) == 0);
    CHECK(study_tick(17484) == 128);
    CHECK(study_tick(17517) == 0);
    CHECK(study_tick(25220) == 17);
    printf("PASS OpenLara input, RGB565, one-finger controls and return to replay\n");
    return 0;
}
