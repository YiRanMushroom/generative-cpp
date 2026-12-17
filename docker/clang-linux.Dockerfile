# syntax=docker/dockerfile:1
#
# Generative C++ (gcpp): the Clang fork, built for x86_64-linux-gnu hosts with clang + lld.
# RelWithDebInfo with -O2 -gline-tables-only (as the tag builds), X86 target, static LLVM/Clang
# libraries (one self-contained clang binary), libc++/libc++abi/libunwind built with the new
# clang via LLVM_ENABLE_RUNTIMES, and the tag builds' defaults for assertions and the bytecode
# constant interpreter.
#
#   docker build -f docker/clang-linux.Dockerfile --output type=local,dest=out docker
#       -> out/gcpp-clang-linux-x86_64.tar.xz
#   docker build -f docker/clang-linux.Dockerfile --target image -t clang-ti docker
#       -> runnable image with the compiler in /opt/gcpp-clang-linux-x86_64
#
# ubuntu:24.04 as of 2026-12-03 (multi-arch index digest from Docker Hub).
ARG BASE=ubuntu:24.04@sha256:168a88cc61bdd95c8f871e3903d4e0a525e340c2b28a70dadd6d1503ecc7c391

FROM ${BASE} AS base
SHELL ["/bin/bash", "-o", "pipefail", "-c"]
# Ubuntu packages from snapshot.ubuntu.com at this point in time (empty: the live archive).
# ca-certificates comes from the live archive first: the snapshot service is https only.
ARG APT_SNAPSHOT=20261201T000000Z
# apt: 3 tries 60 s apart (main 2026-12-16): the live archive sometimes serves an index or a pool that is out of
# step while a mirror syncs ("File has unexpected size", 404 on a just-published package).
# hadolint ignore=DL3008
RUN echo 'Acquire::Retries "10";' > /etc/apt/apt.conf.d/80retries \
 && for i in 1 2 3; do apt-get update && apt-get install -y --no-install-recommends ca-certificates && break; [ $i = 3 ] && exit 1; echo "apt try $i failed, again in 60 s"; rm -rf /var/lib/apt/lists/*; sleep 60; done \
 && if [ -n "$APT_SNAPSHOT" ]; then echo "APT::Snapshot \"$APT_SNAPSHOT\";" > /etc/apt/apt.conf.d/50snapshot; fi \
 && rm -rf /var/lib/apt/lists/*

FROM base AS build
SHELL ["/bin/bash", "-o", "pipefail", "-c"]
# clang-20/lld-20 from noble-updates (the tag builds use clang 20 too).
# hadolint ignore=DL3008
RUN for i in 1 2 3; do apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      clang-20 lld-20 llvm-20 libc6-dev libstdc++-13-dev binutils \
      ninja-build python3 git curl xz-utils zlib1g-dev ccache && break; [ $i = 3 ] && exit 1; echo "apt try $i failed, again in 60 s"; rm -rf /var/lib/apt/lists/*; sleep 60; done \
 && rm -rf /var/lib/apt/lists/* \
 && ln -sf /usr/bin/ld.lld-20 /usr/bin/ld.lld
# The runtimes are configured with the freshly built clang and -fuse-ld=lld, which looks
# for an unversioned ld.lld; lld-20 only installs ld.lld-20.

# LLVM needs CMake >= 3.31; Ubuntu 24.04 has 3.28. Official Kitware build, sha256-checked.
ARG CMAKE_VERSION=3.31.10
ARG CMAKE_SHA256=3cb3dd247b6a1de2d0f4b20c6fd4326c9024e894cebc9dc8699758887e566ca7
RUN curl -fsSL --retry 3 -o /tmp/cmake.tar.gz \
      https://github.com/Kitware/CMake/releases/download/v$CMAKE_VERSION/cmake-$CMAKE_VERSION-linux-x86_64.tar.gz \
 && echo "$CMAKE_SHA256  /tmp/cmake.tar.gz" | sha256sum -c - \
 && mkdir -p /opt/cmake && tar -C /opt/cmake --strip-components=1 -xzf /tmp/cmake.tar.gz \
 && rm /tmp/cmake.tar.gz
ENV PATH=/opt/cmake/bin:$PATH

# What to build: a tag (ti-tNNN are the verified ones), a full commit hash or a branch.
ARG CLANG_REPO=https://github.com/YiRanMushroom/clang-token-injection.git
ARG CLANG_REF=ti-t053
RUN git init -q /src/llvm-project \
 && git -C /src/llvm-project fetch -q --depth 1 "$CLANG_REPO" "$CLANG_REF" \
 && git -C /src/llvm-project checkout -q --detach FETCH_HEAD \
 && git -C /src/llvm-project log -1 --format='%H %cI'

ARG JOBS=
# Link jobs: a static RelWithDebInfo clang link needs several GB of RAM. The build prints its peak memory use
# ("peak memory"): 4168 MB of 15701 MB with 1 link job (t232, run 49869136823), so 2 fit the 16 GB runner.
ARG LINK_JOBS=2
ARG ASSERTIONS=ON
# Bytecode constant interpreter as the default evaluator (CLANG_USE_EXPERIMENTAL_CONST_INTERP).
ARG CONST_INTERP=ON
# clang-scan-deps is always packaged (CMake's C++ module support); debug info stripped from it.
# 1: also build clang-tools-extra and package clangd (debug info stripped from clangd; clang keeps its line tables).
ARG CLANG_TOOLS_EXTRA=1
ARG PREFIX=/opt/gcpp-clang-linux-x86_64
# ccache in a BuildKit cache mount (/ccache), kept between CI runs by compilers.yml (buildkit-cache-dance), and no
# precompiled headers (ccache cannot cache a compile that uses one: t231's run had 3916 of 3960 uncacheable). The
# host compiler (clang-20) is the same from one tag to the next, so a tag rebuilds only what its lands changed.
RUN --mount=type=cache,id=ccache-linux,target=/ccache \
    export CCACHE_DIR=/ccache CCACHE_MAXSIZE=6G CCACHE_COMPRESS=1 CCACHE_SLOPPINESS=include_file_ctime,include_file_mtime,time_macros \
 && ccache -z \
 && { (p=0; while sleep 5; do u=$(free -m | awk '/^Mem:/{print $3}'); if [ "$u" -gt "$p" ]; then p=$u; echo $p > /tmp/peak; fi; done) & SAMPLER=$!; } \
 && PROJECTS="clang;lld" COMPONENTS="clang;clang-scan-deps;clang-native-helper;clang-resource-headers;gcpp-package;runtimes;libclang;libclang-headers;lld;llvm-ar;llvm-ranlib;llvm-nm;llvm-objcopy;llvm-strip;llvm-dwarfdump" \
 && if [ "$CLANG_TOOLS_EXTRA" = 1 ]; then PROJECTS="$PROJECTS;clang-tools-extra"; COMPONENTS="$COMPONENTS;clangd"; fi \
 && cmake -G Ninja -S /src/llvm-project/llvm -B /build \
      -DCMAKE_BUILD_TYPE=RelWithDebInfo \
      -DCMAKE_C_FLAGS_RELWITHDEBINFO="-O2 -gline-tables-only -DNDEBUG" \
      -DCMAKE_CXX_FLAGS_RELWITHDEBINFO="-O2 -gline-tables-only -DNDEBUG" \
      -DCMAKE_INSTALL_PREFIX="$PREFIX" \
      -DCMAKE_C_COMPILER=clang-20 -DCMAKE_CXX_COMPILER=clang++-20 -DLLVM_USE_LINKER=lld \
      -DCMAKE_C_COMPILER_LAUNCHER=ccache -DCMAKE_CXX_COMPILER_LAUNCHER=ccache -DCMAKE_DISABLE_PRECOMPILE_HEADERS=ON \
      -DLLVM_ENABLE_PROJECTS="$PROJECTS" \
      -DLLVM_ENABLE_RUNTIMES="libcxx;libcxxabi;libunwind" \
      -DLLVM_TARGETS_TO_BUILD="X86;WebAssembly" \
      -DLLVM_ENABLE_ASSERTIONS="$ASSERTIONS" \
      -DCLANG_USE_EXPERIMENTAL_CONST_INTERP="$CONST_INTERP" \
      -DBUILD_SHARED_LIBS=OFF \
      -DLLVM_DISTRIBUTION_COMPONENTS="$COMPONENTS" \
      -DLLVM_OPTIMIZED_TABLEGEN=ON -DLLVM_PARALLEL_LINK_JOBS="$LINK_JOBS" \
      -DLLVM_INCLUDE_TESTS=OFF -DLLVM_INCLUDE_BENCHMARKS=OFF -DLLVM_INCLUDE_EXAMPLES=OFF \
      -DLLVM_INCLUDE_DOCS=OFF \
      -DLLVM_ENABLE_ZLIB=ON -DLLVM_ENABLE_ZSTD=OFF -DLLVM_ENABLE_LIBXML2=OFF \
      -DCLANG_ENABLE_CIR=OFF -DCLANG_ENABLE_STATIC_ANALYZER=OFF -DCLANG_ENABLE_OBJC_REWRITER=OFF \
 && ninja -C /build -j"${JOBS:-$(nproc)}" install-distribution \
 && ccache -s \
 && kill $SAMPLER && echo "peak memory: $(cat /tmp/peak) MB used of $(free -m | awk '/^Mem:/{print $2}') MB" \
 && llvm-strip-20 --strip-debug "$PREFIX/bin/clang-scan-deps" \
 && if [ "$CLANG_TOOLS_EXTRA" = 1 ]; then llvm-strip-20 --strip-debug "$PREFIX/bin/clangd"; fi \
 && { echo "clang source commit: $(git -C /src/llvm-project log -1 --format='%H %cI')"; \
      echo "host/target: x86_64-linux-gnu; RelWithDebInfo (-O2 -gline-tables-only); assertions $ASSERTIONS;"; \
      echo "CLANG_USE_EXPERIMENTAL_CONST_INTERP=$CONST_INTERP; projects $PROJECTS; runtimes libcxx;libcxxabi;libunwind"; \
      echo "built by docker/clang-linux.Dockerfile"; } > "$PREFIX/BUILD-INFO.txt" \
 && rm -rf /build

# Tarball with reproducible metadata (sorted names, commit time, numeric root owner).
RUN SHA=$(git -C /src/llvm-project rev-parse --short=12 HEAD) \
 && EPOCH=$(git -C /src/llvm-project log -1 --format=%ct) \
 && mkdir -p /out \
 && tar -C "$(dirname "$PREFIX")" --sort=name --mtime="@$EPOCH" --owner=0 --group=0 --numeric-owner \
      -cf - "$(basename "$PREFIX")" | xz -T0 -6 > "/out/gcpp-clang-linux-x86_64.tar.xz" \
 && ls -l /out

# Runnable image: the installed tree plus binutils (ld), the C library and libstdc++ (the
# packaged libc++ is the alternative: -stdlib=libc++).
FROM base AS image
# hadolint ignore=DL3008
RUN apt-get update && apt-get install -y --no-install-recommends binutils libc6-dev libstdc++-13-dev \
 && rm -rf /var/lib/apt/lists/*
ARG PREFIX=/opt/gcpp-clang-linux-x86_64
COPY --from=build ${PREFIX} ${PREFIX}
ENV PATH=${PREFIX}/bin:${PATH}

# Default (last) stage: only the tarball, for --output type=local.
FROM scratch AS artifact
COPY --from=build /out/ /
