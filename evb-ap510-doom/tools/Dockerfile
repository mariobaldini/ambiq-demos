FROM ubuntu:24.04

# Flashing uses the host J-Link driver. This image only builds firmware.
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates curl diffutils gawk git make python3 tar xz-utils \
 && rm -rf /var/lib/apt/lists/*

WORKDIR /work
