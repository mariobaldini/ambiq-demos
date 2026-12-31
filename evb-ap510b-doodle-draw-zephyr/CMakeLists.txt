cmake_minimum_required(VERSION 3.20.0)
find_package(Zephyr REQUIRED HINTS $ENV{ZEPHYR_BASE})
project(doodle)
if(DOODLE_APP STREQUAL "panel")
  target_sources(app PRIVATE src/panel.c src/pad.c src/doodle/touch.c)
  target_include_directories(app PRIVATE src/doodle)
else()
  set(engine
    src/doodle/check.c src/doodle/crc.c src/doodle/gallery.c src/doodle/game.c src/doodle/kernels.c src/doodle/lines.c
    src/doodle/model.c src/doodle/net.c src/doodle/painter.c src/doodle/picture.c src/doodle/scores.c
    src/doodle/sketch.c src/doodle/strokes.c src/doodle/touch.c src/doodle/tour.c)
  target_sources(app PRIVATE src/main.c src/pad.c src/port.c src/ui.c src/data.S ${engine})
  target_include_directories(app PRIVATE src/doodle data)
  # The network and the painter are the long loops of the demo, and the PC tests run them at this level too.
  set_source_files_properties(${engine} PROPERTIES COMPILE_OPTIONS -O3)
  file(GLOB fingers ${CMAKE_CURRENT_SOURCE_DIR}/data/fingers/*.txt)
  set_source_files_properties(src/data.S PROPERTIES OBJECT_DEPENDS
    "${CMAKE_CURRENT_SOURCE_DIR}/data/weights.bin;${CMAKE_CURRENT_SOURCE_DIR}/data/samples.bin;${CMAKE_CURRENT_SOURCE_DIR}/data/pictures.bin;${fingers}")
endif()
