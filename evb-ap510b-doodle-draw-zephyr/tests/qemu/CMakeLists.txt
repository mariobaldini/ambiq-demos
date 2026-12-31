cmake_minimum_required(VERSION 3.20.0)
find_package(Zephyr REQUIRED HINTS $ENV{ZEPHYR_BASE})
project(doodle_kernel_tests)
# Another file may stand in for the kernels, to show that the tests fail with a wrong one.
if(NOT DEFINED DOODLE_KERNELS)
  set(DOODLE_KERNELS ${CMAKE_CURRENT_SOURCE_DIR}/../../src/doodle/kernels.c)
endif()
target_include_directories(app PRIVATE ../../src/doodle)
target_sources(app PRIVATE main.c ${DOODLE_KERNELS})
# The demo builds its engine at a level of its own, which comes after the level of the image and so wins.
if(DEFINED DOODLE_KERNELS_LEVEL)
  set_source_files_properties(${DOODLE_KERNELS} PROPERTIES COMPILE_OPTIONS ${DOODLE_KERNELS_LEVEL})
endif()
