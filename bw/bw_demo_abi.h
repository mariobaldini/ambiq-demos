/* BW demo ABI 1. Keep identical in both repositories. Little-endian M55.
 * No file-supplied addresses and no pointers, handles or GPU commands in IPC. */
#ifndef BW_DEMO_ABI_H
#define BW_DEMO_ABI_H

#include <stdint.h>

#define BW_DEMO_BASE        0x63880000u
#define BW_DEMO_HEADER      256u
#define BW_DEMO_ENTRY       (BW_DEMO_BASE + BW_DEMO_HEADER + 1u)
#define BW_DEMO_WAD         0x63900000u
#define BW_DEMO_SHARED      0x63c80000u
#define BW_DEMO_PRIVATE     0x63ca0000u
#define BW_DEMO_STACK       0x63eb0000u
#define BW_DEMO_FB          0x63ec0000u
#define BW_DEMO_END         0x64000000u
#define BW_DEMO_MAGIC       0x4d445742u /* BWDM */
#define BW_DEMO_TARGET      0x25310001u /* AC2531 EVT1 */
#define BW_DEMO_ABI         1u
#define BW_DEMO_SVC         77

typedef struct {
    uint32_t magic, version, target, code_bytes, wad_bytes, code_crc;
    char build[32];
    uint8_t reserved[196];
    uint32_t header_crc;
} bw_demo_header_t;

enum {
    BW_DONE = 0,
    BW_TICKS,
    BW_SLEEP,
    BW_PRESENT,
    BW_EXIT,
};

typedef struct {
    volatile uint32_t request, argument, ticks, gpu_us, dc_us;
    uint32_t reserved[3];
    uint8_t frame[320 * 200];
    uint8_t strips[2][160 * 20];
    uint32_t palette[256], text_palette[256]; /* 0x00RRGGBB */
} bw_demo_exchange_t;

#define BW_EXCHANGE ((bw_demo_exchange_t *)(uintptr_t)BW_DEMO_SHARED)
_Static_assert(sizeof(bw_demo_header_t) == BW_DEMO_HEADER, "Bad BW header");
_Static_assert(sizeof(bw_demo_exchange_t) <= BW_DEMO_PRIVATE - BW_DEMO_SHARED, "BW exchange overflow");

#endif
