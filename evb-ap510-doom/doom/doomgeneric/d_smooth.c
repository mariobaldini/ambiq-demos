// Only the renderer sees the intermediate positions. Demo commands, collisions
// and animation states still advance at the original rate.
#include <stdint.h>
#include <string.h>

#include "doomdef.h"
#include "doomstat.h"
#include "d_smooth.h"
#include "i_timer.h"
#include "i_video.h"
#include "r_local.h"

extern boolean advancedemo;
extern int DG_BeginRefresh(void);

int smooth_refresh;
static fixed_t fraction = FRACUNIT;
static struct {
    int tic;
    player_t *player;
    mobj_t *actor;
    fixed_t x, y, z;
    angle_t angle;
    pspdef_t weapon[NUMPSPRITES];
} old;

static volatile struct {
    uint32_t sync, extra, blended, moved, last_tic;
} render_stats;

static int playing(void)
{
    return demoplayback && !singletics && !advancedemo && screenvisible &&
           !nodrawers && !paused && !menuactive && !automapactive &&
           gamestate == GS_LEVEL && wipegamestate == GS_LEVEL && leveltime > 1;
}

void D_BeginSmoothFrame(void)
{
    smooth_refresh = playing() && DG_BeginRefresh();
    fraction = FRACUNIT;
    if (!smooth_refresh)
        old.actor = NULL;
}

void D_CaptureView(void)
{
    if (!smooth_refresh)
        return;
    player_t *p = &players[displayplayer];
    old.player = p;
    old.actor = p->mo;
    if (!p->mo)
        return;
    old.tic = gametic;
    old.x = p->mo->x;
    old.y = p->mo->y;
    old.z = p->viewz;
    old.angle = p->mo->angle;
    memcpy(old.weapon, p->psprites, sizeof(old.weapon));
}

// Teleports and large vertical steps are discontinuities, not a camera path.
static int continuous(fixed_t a, fixed_t b)
{
    int64_t d = (int64_t)b - a;
    return d >= -32 * FRACUNIT && d <= 32 * FRACUNIT;
}

void D_SetFrameFraction(void)
{
    if (!smooth_refresh || !playing())
        return;
    ++render_stats.sync;
    if (render_stats.last_tic == (unsigned)gametic)
        ++render_stats.extra;
    render_stats.last_tic = gametic;

    player_t *p = &players[displayplayer];
    if (!old.actor || p != old.player || p->mo != old.actor || old.tic + 1 != gametic ||
        !continuous(old.x, p->mo->x) || !continuous(old.y, p->mo->y) || !continuous(old.z, p->viewz))
        return;
    // Use the same epoch as NetUpdate, including on frames without a new tick.
#ifdef BW_WATCH
    extern uint64_t board_ticks_us(void);
    unsigned ms = (unsigned)((board_ticks_us() / 1000) % 1000);
#else
    unsigned ms = (unsigned)I_GetTimeMS();
#endif
    fraction = (ms % 1000 * TICRATE % 1000) * FRACUNIT / 1000;
    ++render_stats.blended;
}

static fixed_t blend(fixed_t a, fixed_t b)
{
    return a + FixedMul(b - a, fraction);
}

void D_SmoothView(player_t *player)
{
    static fixed_t last_x, last_y, last_z;
    static angle_t last_angle;
    if (fraction < FRACUNIT && player == old.player)
    {
        viewx = blend(old.x, viewx);
        viewy = blend(old.y, viewy);
        viewz = blend(old.z, viewz);
        // Doom angles wrap at 2^32. Take the signed shortest turn.
        int32_t turn = (int32_t)(player->mo->angle - old.angle);
        viewangle = old.angle + viewangleoffset + (angle_t)(((int64_t)turn * fraction) >> FRACBITS);
        if (last_x != viewx || last_y != viewy || last_z != viewz || last_angle != viewangle)
            ++render_stats.moved;
        last_x = viewx;
        last_y = viewy;
        last_z = viewz;
        last_angle = viewangle;
    }
}

void D_SmoothThing(const mobj_t *thing, fixed_t *x, fixed_t *y, fixed_t *z)
{
    if (fraction >= FRACUNIT || thing->prev_tic != leveltime ||
        !continuous(thing->prev_x, *x) || !continuous(thing->prev_y, *y) || !continuous(thing->prev_z, *z))
        return;
    *x = blend(thing->prev_x, *x);
    *y = blend(thing->prev_y, *y);
    *z = blend(thing->prev_z, *z);
}

void D_SmoothWeapon(const pspdef_t *psp, fixed_t *x, fixed_t *y)
{
    if (fraction >= FRACUNIT || viewplayer != old.player)
        return;
    const pspdef_t *last = &old.weapon[psp - viewplayer->psprites];
    if (last->state && last->state->sprite == psp->state->sprite)
    {
        *x = blend(last->sx, *x);
        *y = blend(last->sy, *y);
    }
}
