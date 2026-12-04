# syntax=docker/dockerfile:1
#
# GCC fork with C++ token injection, built for x86_64-linux-gnu hosts.
# Same configure as the release build (/opt/p3294/build-rel), but CFLAGS/CXXFLAGS="-O2 -g"
# (optimized compiler with debug info).
#
#   docker build -f docker/gcc-linux.Dockerfile --output type=local,dest=out docker
#       -> out/gcc-token-injection-<hash>-x86_64-linux-gnu.tar.xz
#   docker build -f docker/gcc-linux.Dockerfile --target image -t gcc-ti docker
#       -> runnable image with the compiler in /opt/gcc-token-injection
#
# ubuntu:24.04 as of 2026-12-03 (multi-arch index digest from Docker Hub).
ARG BASE=ubuntu:24.04@sha256:168a88cc61bdd95c8f871e3903d4e0a525e340c2b28a70dadd6d1503ecc7c391

FROM ${BASE} AS base
SHELL ["/bin/bash", "-o", "pipefail", "-c"]
# Ubuntu packages come from snapshot.ubuntu.com at this point in time (reproducible package set;
# apt verifies them against the archive signing keys). Empty value: the live archive.
# ca-certificates is installed from the live archive first: the snapshot service is https only.
ARG APT_SNAPSHOT=20261201T000000Z
# hadolint ignore=DL3008
RUN echo 'Acquire::Retries "10";' > /etc/apt/apt.conf.d/80retries \
 && apt-get update && apt-get install -y --no-install-recommends ca-certificates \
 && if [ -n "$APT_SNAPSHOT" ]; then echo "APT::Snapshot \"$APT_SNAPSHOT\";" > /etc/apt/apt.conf.d/50snapshot; fi \
 && rm -rf /var/lib/apt/lists/*

FROM base AS build
SHELL ["/bin/bash", "-o", "pipefail", "-c"]
# hadolint ignore=DL3008
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      build-essential flex bison git xz-utils file \
      libgmp-dev libmpfr-dev libmpc-dev zlib1g-dev \
 && rm -rf /var/lib/apt/lists/*

# What to build: a full commit hash, a tag or a branch (token-injection = the current tip).
ARG GCC_REPO=https://github.com/YiRanMushroom/gcc-token-injection.git
ARG GCC_REF=e3d88ce1c4c8006cd8c1820de27dd7469395eb89
RUN git init -q /src/gcc \
 && git -C /src/gcc fetch -q --depth 1 "$GCC_REPO" "$GCC_REF" \
 && git -C /src/gcc checkout -q --detach FETCH_HEAD \
 && git -C /src/gcc log -1 --format='%H %cI'

ARG JOBS=
ARG PREFIX=/opt/gcc-token-injection
ARG OPT_FLAGS="-O2 -g"
# hadolint ignore=DL3003
RUN SHA=$(git -C /src/gcc rev-parse --short=11 HEAD) \
 && mkdir -p /build && cd /build \
 && /src/gcc/configure --prefix="$PREFIX" \
      --enable-languages=c++ --disable-bootstrap --disable-multilib --enable-checking=release \
      --disable-nls --disable-libsanitizer --disable-libgomp --disable-libitm --disable-libvtv \
      --disable-libquadmath --disable-libssp --disable-lto \
      --with-pkgversion="token-injection $SHA" \
      CFLAGS="$OPT_FLAGS" CXXFLAGS="$OPT_FLAGS" \
 && make -j"${JOBS:-$(nproc)}" \
 && make install \
 && { echo "gcc source commit: $(git -C /src/gcc log -1 --format='%H %cI')"; \
      echo "host/target: x86_64-linux-gnu; CFLAGS/CXXFLAGS: $OPT_FLAGS"; \
      echo "built by docker/gcc-linux.Dockerfile"; } > "$PREFIX/BUILD-INFO.txt" \
 && rm -rf /build

# Tarball with reproducible metadata (sorted names, commit time, numeric root owner).
RUN SHA=$(git -C /src/gcc rev-parse --short=11 HEAD) \
 && EPOCH=$(git -C /src/gcc log -1 --format=%ct) \
 && mkdir -p /out \
 && tar -C "$(dirname "$PREFIX")" --sort=name --mtime="@$EPOCH" --owner=0 --group=0 --numeric-owner \
      -cf - "$(basename "$PREFIX")" | xz -T0 -6 > "/out/gcc-token-injection-$SHA-x86_64-linux-gnu.tar.xz" \
 && ls -l /out

# Runnable image: the installed tree plus the system assembler, linker and C library headers.
FROM base AS image
# hadolint ignore=DL3008
RUN apt-get update && apt-get install -y --no-install-recommends binutils libc6-dev libgmp10 libmpfr6 libmpc3 zlib1g \
 && rm -rf /var/lib/apt/lists/*
ARG PREFIX=/opt/gcc-token-injection
COPY --from=build ${PREFIX} ${PREFIX}
ENV PATH=${PREFIX}/bin:${PATH}

# Default (last) stage: only the tarball, for --output type=local.
FROM scratch AS artifact
COPY --from=build /out/ /
