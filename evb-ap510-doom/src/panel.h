#ifndef PANEL_H
#define PANEL_H

#include <stdint.h>

#define PANEL_WIDTH 468
#define PANEL_HEIGHT 468
#define PANEL_GAME_WIDTH 360
#define PANEL_GAME_HEIGHT 270

int panel_init(void);
int panel_start_frame(uintptr_t fb_phys, int full);
void panel_wait_frame(void);
int panel_wait_refresh(void);

#endif
