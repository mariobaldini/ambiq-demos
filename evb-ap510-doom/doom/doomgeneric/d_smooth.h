#ifndef D_SMOOTH_H
#define D_SMOOTH_H

#include "d_player.h"

extern int smooth_refresh;
void D_BeginSmoothFrame(void);
void D_CaptureView(void);
void D_SetFrameFraction(void);
void D_SmoothView(player_t *player);
void D_SmoothThing(const mobj_t *thing, fixed_t *x, fixed_t *y, fixed_t *z);
void D_SmoothWeapon(const pspdef_t *psp, fixed_t *x, fixed_t *y);

#endif
