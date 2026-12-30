/* Flat file starts with a 256-byte header. All addresses fixed by ABI 1. */
ENTRY(bw_entry)
MEMORY
{
    CODE (rx) : ORIGIN = 0x63880100, LENGTH = 512K - 256
    RAM  (rw) : ORIGIN = 0x63ca0000, LENGTH = 0x20f000
}
__wad_start = 0x63900000;
__wad_end = 0x63c80000;
/* BWDM v1 exchange.frame. The matching layout is checked in watch.c. */
PROVIDE(bw_frame = __wad_end + 32);
SECTIONS
{
    .text : {
        KEEP(*(.bw_entry))
        *(.text .text.*)
        *(.rodata .rodata.*)
        . = ALIGN(8);
    } > CODE
    .ARM.exidx : { *(.ARM.exidx*) } > CODE
    .data : ALIGN(8) {
        __data_start = .;
        *(.data .data.*)
        . = ALIGN(8);
        __data_end = .;
    } > RAM AT > CODE
    __data_load = LOADADDR(.data);
    .bss (NOLOAD) : ALIGN(8) {
        __bss_start = .;
        *(.bss .bss.* COMMON)
        . = ALIGN(8);
        __bss_end = .;
    } > RAM
    .heap (NOLOAD) : ALIGN(32) {
        __heap_start = .;
        end = .;
        . += 320K;
        __heap_end = .;
    } > RAM
    .zone (NOLOAD) : ALIGN(32) {
        __zone_start = .;
        . = ORIGIN(RAM) + LENGTH(RAM);
        __zone_end = .;
    } > RAM
}
ASSERT((bw_entry & ~1) == ORIGIN(CODE), "Unexpected BW entry")
ASSERT(__zone_end - __zone_start >= 1344K, "BW game zone too small")
/* 4 KiB unmapped guard then a 64 KiB stack, both owned by the supervisor. */
ASSERT(__zone_end == 0x63eaf000, "BW stack collision")
