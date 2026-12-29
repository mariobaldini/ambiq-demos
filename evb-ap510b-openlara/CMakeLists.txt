cmake_minimum_required(VERSION 3.20.0)
find_package(Zephyr REQUIRED HINTS $ENV{ZEPHYR_BASE})
project(openlara_study)
set(OL "${OPENLARA}/components/openlara/src")
# Include a generated configuration first. The upstream include guard then
# keeps the platform defaults out of all nested includes.
file(READ "${OL}/core.h" CORE_CONFIG)
string(REPLACE "#define OS_PTHREAD_MT" "" CORE_CONFIG "${CORE_CONFIG}")
string(REPLACE "#define OS_FILEIO_CACHE" "" CORE_CONFIG "${CORE_CONFIG}")
string(REPLACE "#include \"video.h\"" "#include \"without_video.h\"" CORE_CONFIG "${CORE_CONFIG}")
# The software upload consumes four bytes per pixel. Expand the core's
# 8 x 8 luminance tile before the upload so it never reads stack padding.
set(DITHER_OLD "ditherTex = new Texture(8, 8, 1, FMT_LUMINANCE, OPT_REPEAT | OPT_NEAREST, &ditherData);")
string(FIND "${CORE_CONFIG}" "${DITHER_OLD}" DITHER_LINE)
if(DITHER_LINE EQUAL -1)
  message(FATAL_ERROR "Unexpected core.h. Use the pinned revision and review the dither upload.")
endif()
string(REPLACE "${DITHER_OLD}" [=[Color32 expanded[64];
            for (int i = 0; i < 64; ++i) {
                uint8 v = ditherData[i];
                expanded[i] = Color32(v, v, v, 255);
            }
            ditherTex = new Texture(8, 8, 1, FMT_RGBA, OPT_REPEAT | OPT_NEAREST, expanded);
]=] CORE_CONFIG "${CORE_CONFIG}")
set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${OL}/core.h")
file(CONFIGURE OUTPUT "${CMAKE_CURRENT_BINARY_DIR}/board_core.h" CONTENT "@CORE_CONFIG@" @ONLY)
target_include_directories(app PRIVATE src)
target_include_directories(app SYSTEM PRIVATE "${CMAKE_CURRENT_BINARY_DIR}" "${OL}")
target_compile_definitions(app PRIVATE __SDL12__ NO_SOUND)
zephyr_ld_options(-Wl,--wrap=_Znwj -Wl,--wrap=_Znaj -Wl,--wrap=_ZdlPv -Wl,--wrap=_ZdaPv)
target_sources(app PRIVATE src/heap.c src/engine.cpp "${OL}/libs/tinf/tinflate.c")
set_source_files_properties(src/engine.cpp PROPERTIES COMPILE_OPTIONS "-fno-strict-aliasing;-fno-threadsafe-statics;-fstack-usage")
if(CONFIG_BOARD_APOLLO510B_EVB)
  target_sources(app PRIVATE src/board.c)
  option(FAST_ENGINE "Use -O2 for the engine instead of Zephyr's -Os" OFF)
  if(FAST_ENGINE)
    set_property(SOURCE src/engine.cpp APPEND PROPERTY COMPILE_OPTIONS -O2)
  endif()
  set(SLOT_BYTES 2533634 CACHE STRING "Bytes reserved for the level in MRAM")
  target_compile_definitions(app PRIVATE SLOT_BYTES=${SLOT_BYTES})
  zephyr_ld_options(-Wl,--undefined=study_level -Wl,--undefined=level_placeholder)
else()
  target_sources(app PRIVATE tests/m55.c)
endif()
