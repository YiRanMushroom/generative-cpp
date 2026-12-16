# syntax=docker/dockerfile:1
#
# Generative C++ (gcpp): the Clang fork for Windows hosts (x86_64-w64-mingw32, UCRT), built with
# the fork's own script clang/utils/token-injection/win/build-win.sh (RUNTIMES=llvm-mingw): the
# pinned llvm-mingw release cross-compiles clang + lld, and its mingw-w64 UCRT sysroot, libc++
# and compiler-rt go into the zip. Settings (Release, stripped, assertions on, bytecode constant
# interpreter) are the script's.
#
#   docker build -f docker/clang-windows.Dockerfile --output type=local,dest=out docker
#       -> out/gcpp-clang-win64-ucrt.zip
#
# ubuntu:24.04 as of 2026-12-03 (multi-arch index digest from Docker Hub).
ARG BASE=ubuntu:24.04@sha256:168a88cc61bdd95c8f871e3903d4e0a525e340c2b28a70dadd6d1503ecc7c391

FROM ${BASE} AS build
SHELL ["/bin/bash", "-o", "pipefail", "-c"]
# Ubuntu packages from snapshot.ubuntu.com at this point in time (empty: the live archive).
# ca-certificates comes from the live archive first: the snapshot service is https only.
ARG APT_SNAPSHOT=20261201T000000Z
# apt: 3 tries 60 s apart (main 2026-12-16): the live archive sometimes serves an index or a pool that is out of
# step while a mirror syncs ("File has unexpected size", 404 on a just-published package).
# clang-20 builds the native tablegens; the cross compiler is llvm-mingw's clang.
# hadolint ignore=DL3008
RUN echo 'Acquire::Retries "10";' > /etc/apt/apt.conf.d/80retries \
 && for i in 1 2 3; do apt-get update && apt-get install -y --no-install-recommends ca-certificates && break; [ $i = 3 ] && exit 1; echo "apt try $i failed, again in 60 s"; rm -rf /var/lib/apt/lists/*; sleep 60; done \
 && if [ -n "$APT_SNAPSHOT" ]; then echo "APT::Snapshot \"$APT_SNAPSHOT\";" > /etc/apt/apt.conf.d/50snapshot; fi \
 && for i in 1 2 3; do apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      clang-20 lld-20 libc6-dev libstdc++-13-dev binutils \
      ninja-build python3 git curl xz-utils zip ccache && break; [ $i = 3 ] && exit 1; echo "apt try $i failed, again in 60 s"; rm -rf /var/lib/apt/lists/*; sleep 60; done \
 && rm -rf /var/lib/apt/lists/*

# LLVM needs CMake >= 3.31; Ubuntu 24.04 has 3.28. Official Kitware build, sha256-checked.
ARG CMAKE_VERSION=3.31.10
ARG CMAKE_SHA256=3cb3dd247b6a1de2d0f4b20c6fd4326c9024e894cebc9dc8699758887e566ca7
RUN curl -fsSL --retry 3 -o /tmp/cmake.tar.gz \
      https://github.com/Kitware/CMake/releases/download/v$CMAKE_VERSION/cmake-$CMAKE_VERSION-linux-x86_64.tar.gz \
 && echo "$CMAKE_SHA256  /tmp/cmake.tar.gz" | sha256sum -c - \
 && mkdir -p /opt/cmake && tar -C /opt/cmake --strip-components=1 -xzf /tmp/cmake.tar.gz \
 && rm /tmp/cmake.tar.gz
ENV PATH=/opt/cmake/bin:$PATH

# Pinned llvm-mingw release (the script checks the same sha256 again).
ARG LLVM_MINGW=llvm-mingw-20261202-ucrt-ubuntu-22.04-x86_64
ARG LLVM_MINGW_SHA256=a6e2251b0e80035795726afe6b8f5be7c095826ff28434188ce18c4b82f0802b
RUN mkdir -p /dl \
 && curl -fsSL --retry 3 -o /dl/$LLVM_MINGW.tar.xz \
      https://github.com/mstorsjo/llvm-mingw/releases/download/20261202/$LLVM_MINGW.tar.xz \
 && echo "$LLVM_MINGW_SHA256  /dl/$LLVM_MINGW.tar.xz" | sha256sum -c

# What to build: a tag (ti-tNNN are the verified ones), a full commit hash or a branch.
ARG CLANG_REPO=https://github.com/YiRanMushroom/clang-token-injection.git
ARG CLANG_REF=ti-t053
RUN git init -q /src/llvm-project \
 && git -C /src/llvm-project fetch -q --depth 1 "$CLANG_REPO" "$CLANG_REF" \
 && git -C /src/llvm-project checkout -q --detach FETCH_HEAD \
 && git -C /src/llvm-project log -1 --format='%H %cI'

ARG JOBS=
# The work dir is removed in the same step (only the zip is kept), so the layer stays small.
# On a failure the script prints the tail of the failing step's log.
# ccache (build-win.sh CCACHE) for the Windows compiler built with the pinned llvm-mingw clang and its native
# tablegens, in a cache mount kept between CI runs by compilers.yml. COMPILERCHECK=content: llvm-mingw is unpacked
# anew in each run, and ccache's default check (the compiler's mtime) would miss every time.
RUN --mount=type=cache,id=ccache-windows,target=/ccache \
    export CCACHE_DIR=/ccache CCACHE_MAXSIZE=3G CCACHE_COMPRESS=1 CCACHE_COMPILERCHECK=content \
 && ccache -z \
 && W=/work J=${JOBS:-$(nproc)} HOST_CC=clang-20 HOST_CXX=clang++-20 CCACHE=ccache \
      LLVM_MINGW_TARBALL=/dl/$LLVM_MINGW.tar.xz \
      bash /src/llvm-project/clang/utils/token-injection/win/build-win.sh /src/llvm-project \
 && ccache -s \
 && mkdir -p /out && cp /work/*.zip /out/ && rm -rf /work && ls -l /out

# Default (last) stage: only the zip, for --output type=local.
FROM scratch AS artifact
COPY --from=build /out/ /
