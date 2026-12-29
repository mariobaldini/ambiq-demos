"""Check a linked AP510B image and the asset-free M55 run without a probe."""
import sys
sys.dont_write_bytecode = True

import hashlib
import os
import re
import selectors
import subprocess
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BASE = 0x00410000
LIMIT = 0x007F8000  # leave 32 KiB at the top of MRAM untouched
SLOT = 2_533_634
MIB = 1024 * 1024


def check(value, message):
    if not value:
        raise SystemExit("FAIL " + message)


def cmd(*args):
    return subprocess.check_output(args, text=True, env={**os.environ, "LC_ALL": "C"})


def memory(mode):
    out = ROOT / "build" / mode / "zephyr"
    elf = out / "zephyr.elf"
    flags = next(line for line in (out.parent / "build.ninja").read_text().splitlines()
                 if "FLAGS =" in line and "-fstack-usage" in line)
    opt = re.findall(r" -O([0-3sg])\b", flags)
    check(opt and opt[-1] == ("2" if mode == "speed" else "s"), f"wrong {mode} build flags")
    binary = (out / "zephyr.bin").read_bytes()
    check('Tag_CPU_name: "cortex-m55"' in cmd("readelf", "-A", elf), "wrong CPU")
    cfg = set((out / ".config").read_text().splitlines())
    for key in ["BOARD_APOLLO510B_EVB", "INPUT_CHSC5X", "MSPI_XIP",
                "MEMC_MSPI_APS51216BA", "MIPI_DSI_AMBIQ", "DISPLAY", "CPP"]:
        check(f"CONFIG_{key}=y" in cfg, f"{key} missing")
    for key in ["BT", "AUDIO", "I2S", "SOC_APOLLO510B_EM9305_EXTREF_INIT"]:
        check(f"# CONFIG_{key} is not set" in cfg, f"{key} was not disabled")
    check("CONFIG_MAIN_STACK_SIZE=65536" in cfg, "stack reservation changed")
    segments = []
    for row in cmd("readelf", "-lW", elf).splitlines():
        if row.strip().startswith("LOAD "):
            _, vma, lma, size, memory_size = [int(v, 16) for v in row.split()[1:6]]
            segments.append((vma, lma, size, memory_size))
    loads = [(p, p + n) for _, p, n, _ in segments if n]
    check(min(a for a, _ in loads) == BASE, "unexpected image base")
    end = max(b for _, b in loads)
    check(end == BASE + len(binary) and end <= LIMIT, "image length or reserved MRAM")
    symbols = cmd("nm", "-S", "-C", "--defined-only", elf)
    check(re.search(r"^00410000 T _vector_table$", symbols, re.M), "vector table")
    for name in ("study_level", "TR::Level::loadTR1_PC(", "Game::init(Stream*)",
                 "Game::updateTick()", "Game::render()", "Level::renderRooms(",
                 "Input::setDown(", "Input::update()", "GAPI::drawTriangle(",
                 "GAPI::drawQuad(", "co5300_write", "chsc5x_init", "memc_mspi_aps_z8_init",
                 "__wrap__Znwj", "__wrap__Znaj", "__wrap__ZdlPv", "__wrap__ZdaPv"):
        check(" " + name in symbols, f"linker discarded {name}")
    for name in ("mp3_decode", "stb_vorbis", "em9305", "Sound::fill(", "bt_enable"):
        check(name not in symbols, f"unexpected symbol {name}")

    def obj(name):
        m = re.search(r"^([0-9a-f]+) ([0-9a-f]+) [brBR] " + name + r"$", symbols, re.M)
        check(m, f"missing symbol {name}")
        return tuple(int(f, 16) for f in m.groups())

    addr, n = obj("level_placeholder")
    check(n == SLOT and BASE <= addr <= end - n and addr % 32 == 0, "level size or placement")
    check(binary[addr - BASE:addr - BASE + n] == bytes(n), "expected empty level reservation")
    for name, size in (("frame", 320*240*2), ("panel", 468*468*2)):
        buf, length = obj(name)
        check(length == size and 0x20200000 <= buf <= 0x20380000 - length
              and buf % 32 == 0, f"{name} size/alignment or placement")
    check(obj("arena") == (0x60000000, 32 * MIB), "PSRAM heap reservation")
    check((0x60000000, 0x60000000, 0, 32 * MIB) in segments, "PSRAM must be NOLOAD")
    print(f"PASS {mode} MRAM 0x{BASE:08x}..0x{end:08x} (end exclusive)")
    print(f"  image {len(binary):,} B = {len(binary) - n:,} B + {n:,} B empty slot")
    print(f"  free {LIMIT - end:,} B before 0x{LIMIT:08x}")
    print("  RGB565 153,600 + 438,048 B in SSRAM, 32 MiB reserved in PSRAM")
    print(f"  SHA256 {hashlib.sha256(binary).hexdigest()}")


def emulation():
    elf = ROOT / "build" / "m55" / "zephyr" / "zephyr.elf"
    proc = subprocess.Popen(["qemu-system-arm", "-M", "mps3-an547", "-nographic",
                             "-monitor", "none", "-kernel", str(elf)],
                            stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT)
    log = bytearray()
    until = time.monotonic() + 30
    try:
        with selectors.DefaultSelector() as sel:
            sel.register(proc.stdout, selectors.EVENT_READ)
            while time.monotonic() < until:
                if not sel.select(max(0, until - time.monotonic())):
                    break
                chunk = os.read(proc.stdout.fileno(), 4096)
                if not chunk:
                    break
                log.extend(chunk)
                if b"return to replay" in log or b"FAIL" in log or b"FATAL" in log:
                    break
    finally:
        proc.terminate()
        try:
            proc.wait(timeout=3)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait()
    output = log.decode(errors="replace").replace("\r", "")
    (ROOT / "build" / "m55-test.log").write_text(output)
    for lap in range(2):
        expected = f"replay {lap}: 240 ticks, 120 frames, hash 54eff90f, jump 1 draw 1 fire 1"
        check(expected in output, output[-1000:])
        print(expected)
    check("PASS OpenLara input, RGB565, one-finger controls and return to replay" in output, output[-1000:])
    print("PASS Cortex-M55 emulation, including allocator and gesture tests")


if __name__ == "__main__":
    for variant in sys.argv[1:] or ["board", "speed", "m55"]:
        if variant == "m55":
            emulation()
        elif variant in ("board", "speed"):
            memory(variant)
        else:
            raise SystemExit("Expected board, speed or m55")
