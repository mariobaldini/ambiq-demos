# The network leaves no room for a Debug program, so the release profile is the default here.
PROFILE ?= release
include haltk/Makefile
# The network is sized for the 250 MHz clock of the processor. FAST=false keeps 96 MHz.
FAST ?= true
OPTIONS += -Dap510-cpu-high-performance=$(FAST)
