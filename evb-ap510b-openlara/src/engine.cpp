#include "study.h"
#include "controls.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>

#ifdef __ZEPHYR__
// Array<T> uses C allocation alongside C++ new and delete.
#define malloc(n) engine_resize(nullptr, n)
#define realloc(p,n) engine_resize(p, n)
#define free(p) engine_free(p)
#endif

// Only in-memory streams are available. Optional title art, media, settings
// and save slots must report a miss, including the asynchronous callbacks.
#define fopen(name, mode) ((FILE*)0)
#include "board_core.h"
#include "game.h"
#undef fopen
#undef free
#undef realloc
#undef malloc

static uint32_t clock_ms;
int osGetTimeMS() { return int(clock_ms & 0x7fffffffu); }
bool osJoyReady(int) { return false; }
void osJoyVibrate(int, float, float) {}
void *osMutexInit() { return nullptr; }
void osMutexFree(void *) {}
void osMutexLock(void *) {}
void osMutexUnlock(void *) {}
static void miss(Stream *s) {
    if (s->callback) s->callback(nullptr, s->userData);
    delete s;
}
void osCacheRead(Stream *s) { miss(s); }
void osCacheWrite(Stream *s) { miss(s); }
void osReadSlot(Stream *s) { miss(s); }
void osWriteSlot(Stream *s) { miss(s); }

static_assert(sizeof(GAPI::ColorSW) == 2, "RGB565 required");
#ifdef CONFIG_BOARD_APOLLO510B_EVB
__attribute__((section("SRAM_NO_CACHE"), aligned(32)))
#endif
static uint16_t frame[render_w * render_h];
static pad::Touch touch;
static pad::Fire fire;
static bool manual, touching;
static uint32_t last_touch, sequence;
static uint8_t keys;
static bool level_loaded;

// The diagnostic uses its own texture and a mock weapon state. Only the
// full engine can report an actual shot via the ammunition counter.
static Tile8 test_tile;
static unsigned simulated_draw, simulated_shots, simulated_jump;
static int marker_x, marker_y;

static void set_keys(uint8_t mask) {
    static constexpr InputKey bindings[] = {
        ikUp, ikDown, ikLeft, ikRight, ikShift, ikAlt, ikSpace, ikCtrl
    };
    for (unsigned i = 0; i < sizeof(bindings) / sizeof(*bindings); ++i)
        Input::setDown(bindings[i], (mask & (1u << i)) != 0);
}

static uint8_t read_keys() {
    static constexpr ControlKey controls[] = {
        cUp, cDown, cLeft, cRight, cWalk, cJump, cWeapon, cAction
    };
    uint8_t mask = 0;
    for (unsigned i = 0; i < sizeof(controls) / sizeof(*controls); ++i)
        if (Input::state[0][controls[i]]) mask |= 1u << i;
    return mask;
}

static void configure() {
    Core::width = render_w;
    Core::height = render_h;
    GAPI::swColor = frame;
    GAPI::resize();
}

// This entry is retained in the AP510B link to count the real parser,
// game logic and renderer. No placeholder bytes are ever parsed.
#ifdef CONFIG_BOARD_APOLLO510B_EVB
extern "C" void study_level(const void *data, int size) {
    configure();
    inventory = new Inventory();
    TR::isGameEnded = false;
    Game::init(new Stream("LEVEL1.PHD", data, size));
    level_loaded = true;
    study_reset();
}
#endif

void study_begin() {
    configure();
    Core::init();
    Color24 palette[256] = {};
    for (int i = 0; i < 256; ++i)
        palette[i] = Color24(i, 255 - i / 2, 252 - i / 2);
    for (int y = 0; y < 256; ++y)
        for (int x = 0; x < 256; ++x)
            test_tile.index[256 * y + x] = 24 + ((x ^ y) & 0x9f);
    uint8_t map[8192];
    for (int i = 0; i < 8192; ++i) map[i] = uint8_t(i);
    GAPI::initPalette(palette, map);
    study_reset();
}

void study_reset() {
    touch.cancel();
    fire = {};
    manual = touching = false;
    sequence = keys = 0;
    simulated_draw = simulated_shots = simulated_jump = 0;
    marker_x = 160;
    marker_y = 120;
    set_keys(0);
}

void study_contact(struct contact e) {
    if (!manual && !e.active) return;
    if (!manual) {
        fire = {};
        manual = true;
        set_keys(0);
    }
    touching = e.active;
    last_touch = e.ms;
    touch.contact(e.ms, e.active, e.x, e.y);
}

static pad::Arms arms_state() {
    if (level_loaded) {
        Lara *p = Game::level->players[0];
        if (!p || p->health <= 0 || !p->canDrawWeapon() || inventory->isActive())
            return pad::Arms::unavailable;
        if (p->emptyHands()) return pad::Arms::holstered;
        return p->wpnReady() ? pad::Arms::ready : pad::Arms::changing;
    }
    if (!simulated_draw) return pad::Arms::holstered;
    return simulated_draw > 1 ? pad::Arms::changing : pad::Arms::ready;
}

uint8_t study_tick(uint32_t now) {
    clock_ms = now;
    if (manual && !touching && now - last_touch >= 8000) study_reset();
    if (!manual && sequence == 240) study_reset();
    const pad::Command c = manual ? touch.poll(now) : pad::replay(sequence++);
    const uint32_t used = level_loaded ? saveStats.ammoUsed : simulated_shots;
    keys = c.motion | (c.leap ? pad::jump : 0) | fire.tick(c.shoot, arms_state(), used);
    set_keys(keys);
    Core::deltaTime = 1.0f / 30.0f;
    if (level_loaded) {
        Game::updateTick();
    } else {
        Input::update();
        const uint8_t input = read_keys();
        if (input & pad::draw) simulated_draw = 8;
        else if (simulated_draw > 1) --simulated_draw;
        if (input & pad::action) ++simulated_shots;
        if (input & pad::jump) simulated_jump = 18;
        if (simulated_jump) --simulated_jump;
        marker_x = clamp(marker_x + !!(input & pad::right) - !!(input & pad::left), 29, 290);
        marker_y = clamp(marker_y + !!(input & pad::down) - !!(input & pad::up), 62, 210);
    }
    return read_keys();
}

static void triangle(int x, int y, int radius, unsigned tint) {
    const int n = GAPI::swVertices.length;
    const int i = GAPI::swIndices.length;
    const int unit = 65536;
    const int t = int(tint) * unit;
    GAPI::swVertices.push({x * unit, y - radius, 0, 0, 63 * unit, t, 0});
    GAPI::swVertices.push({(x + radius) * unit, y + radius, 0, 0, 126 * unit, t + 126 * unit, 0});
    GAPI::swVertices.push({(x - radius) * unit, y + radius, 0, 0, 0, t + 126 * unit, 0});
    for (int k = 0; k < 3; ++k) GAPI::swIndices.push(Index(n + k));
    GAPI::swFaces.push(GAPI::FaceSW(1, i, 3, &test_tile));
}

const uint16_t *study_draw() {
    if (level_loaded) {
        Game::render();
        return frame;
    }
    GAPI::beginFrame();
    GAPI::clear(true, false);
    GAPI::swClipRect = short4(0, 0, render_w, render_h);
    const int lift = int(simulated_jump) * (18 - int(simulated_jump)) / 3;
    triangle(marker_x, marker_y - lift, 26, simulated_shots ? 128 : 0);
    for (int bit = 0; bit < 8; ++bit)
        if (keys & (1 << bit)) triangle(48 + 32 * bit, 226, 6, 128);
    GAPI::endFrame();
    return frame;
}
