# ============================================================================
# MULTI-STAGE BUILD: Compile Luanti with Prometheus, then runtime-only image
# ============================================================================
# Stage 1 (builder): Compiles from source with Prometheus enabled
# Stage 2 (runtime): Minimal image (~500MB) vs ~2GB with build tools
# ============================================================================

FROM debian:bookworm-slim AS builder

# Build tools + dependencies needed to compile Luanti
RUN apt-get update && apt-get install -y --no-install-recommends \
    git cmake g++ make \
    libirrlicht-dev libgettextpo-dev libfreetype6-dev \
    libsqlite3-dev libleveldb-dev libhiredis-dev \
    libcurl4-openssl-dev liblua5.1-0-dev libluajit-5.1-dev \
    libpng-dev libjpeg-dev libzstd-dev zlib1g-dev \
    libprotobuf-dev protobuf-compiler \
    ca-certificates \
    && rm -rf /var/lib/apt/lists/*

# Build Prometheus C++ client library (needed at compile-time only)
WORKDIR /build
RUN git clone --depth 1 --branch v1.1.0 https://github.com/jupp0r/prometheus-cpp.git \
    && cd prometheus-cpp \
    && git submodule init && git submodule update --depth 1 \
    && mkdir build && cd build \
    && cmake .. \
        -DCMAKE_BUILD_TYPE=Release \
        -DENABLE_TESTING=OFF \
        -DENABLE_PUSH=OFF \
        -DENABLE_COMPRESSION=OFF \
        -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
    && make -j$(nproc) && make install

# Clone Luanti server source
RUN git clone --depth 1 --branch 5.11.0 https://github.com/minetest/minetest.git luanti

# Compile with Prometheus support
# CRITICAL: -DENABLE_PROMETHEUS=ON must be set at BUILD-TIME, not runtime
# Prometheus is compiled INTO the binary, not a plugin/module
WORKDIR /build/luanti
RUN cmake . \
    -DBUILD_SERVER=TRUE \
    -DBUILD_CLIENT=FALSE \
    -DENABLE_PROMETHEUS=ON \
    -DCMAKE_BUILD_TYPE=Release \
    -DRUN_IN_PLACE=FALSE \
    && make -j$(nproc) && make install

# Clone default game
RUN git clone --depth 1 --branch 5.8.0 https://github.com/minetest/minetest_game.git /usr/local/share/luanti/games/minetest_game

# ============================================================================
# RUNTIME STAGE: Minimal production image (only .so libraries needed to RUN)
# ============================================================================

FROM debian:bookworm-slim

# Runtime dependencies only (no gcc, cmake, git, headers)
RUN apt-get update && apt-get install -y --no-install-recommends \
    libsqlite3-0 libleveldb1d libhiredis0.14 \
    libcurl4 libluajit-5.1-2 libfreetype6 libpng16-16 libjpeg62-turbo \
    libzstd1 zlib1g libprotobuf32 libncursesw6 \
    && rm -rf /var/lib/apt/lists/*

# Copy artifacts from builder
COPY --from=builder /usr/local/bin/minetestserver /usr/local/bin/luantiserver
COPY --from=builder /usr/local/lib/libprometheus* /usr/local/lib/
COPY --from=builder /usr/local/share/luanti /usr/local/share/luanti

RUN ldconfig

# Setup directories
RUN mkdir -p /etc/minetest /var/lib/minetest/worlds /usr/local/share/luanti/games

EXPOSE 30000/udp
EXPOSE 30000/tcp

CMD ["luantiserver", "--config", "/etc/minetest/minetest.conf", "--gameid", "minetest_game", "--worldname", "world"]