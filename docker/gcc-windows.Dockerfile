# syntax=docker/dockerfile:1
#
# Generative C++ (gcpp): the GCC fork for Windows hosts (x86_64-w64-mingw32, UCRT, posix threads,
# SEH), cross-compiled on Linux exactly as /opt/p3294/win/build-win.sh does: a mingw-w64 UCRT
# cross toolchain from the same gcc source, then the Windows-hosted binutils + gcc, then a zip.
# The steps are in gcc-windows/build-steps.sh; the build context is the docker/ directory.
#
#   docker build -f docker/gcc-windows.Dockerfile --output type=local,dest=out docker
#       -> out/gcpp-gcc-win64-ucrt.zip
#
# ubuntu:24.04 as of 2026-12-03 (multi-arch index digest from Docker Hub).
ARG BASE=ubuntu:24.04@sha256:168a88cc61bdd95c8f871e3903d4e0a525e340c2b28a70dadd6d1503ecc7c391

FROM ${BASE} AS build
SHELL ["/bin/bash", "-o", "pipefail", "-c"]
# Ubuntu packages from snapshot.ubuntu.com at this point in time (empty: the live archive).
# ca-certificates comes from the live archive first: the snapshot service is https only.
ARG APT_SNAPSHOT=20261201T000000Z
# hadolint ignore=DL3008
RUN echo 'Acquire::Retries "10";' > /etc/apt/apt.conf.d/80retries \
 && apt-get update && apt-get install -y --no-install-recommends ca-certificates \
 && if [ -n "$APT_SNAPSHOT" ]; then echo "APT::Snapshot \"$APT_SNAPSHOT\";" > /etc/apt/apt.conf.d/50snapshot; fi \
 && apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      build-essential flex bison m4 texinfo git curl xz-utils bzip2 patch zip file \
      libgmp-dev libmpfr-dev libmpc-dev zlib1g-dev \
 && rm -rf /var/lib/apt/lists/*

# Pinned sources (versions of build-win.sh; sha256 of the tarballs it downloaded and verified
# with the GNU keyring / the mingw-w64 release key).
ENV BINUTILS=binutils-2.47 MINGW=mingw-w64-v14.0.0 GMP=gmp-6.3.0 MPFR=mpfr-4.2.2 MPC=mpc-1.4.1
WORKDIR /work/src
# hadolint ignore=SC2086
# GNU tarballs: ftp.gnu.org first, then the GNU mirror redirector and kernel.org's GNU mirror
# (the sha256 check below makes any mirror as good as the origin).
RUN gnu() { for m in https://ftp.gnu.org/gnu https://ftpmirror.gnu.org https://mirrors.kernel.org/gnu; do \
        curl -fsSL --retry 5 --retry-all-errors --connect-timeout 30 -o "$2" "$m/$1/$2" && return 0; \
        echo "download of $2 from $m failed, trying the next mirror" >&2; \
      done; return 1; } \
 && gnu binutils $BINUTILS.tar.xz \
 && gnu gmp      $GMP.tar.xz \
 && gnu mpfr     $MPFR.tar.xz \
 && gnu mpc      $MPC.tar.xz \
 && curl -fsSL --retry 3 -o $MINGW.tar.bz2 \
      https://sourceforge.net/projects/mingw-w64/files/mingw-w64/mingw-w64-release/$MINGW.tar.bz2/download \
 && printf '%s  %s\n' \
      154ab23b60070e8f27013c22977f1129425d67d1e8acd6e13010e617811e4cff $BINUTILS.tar.xz \
      a3c2b80201b89e68616f4ad30bc66aee4927c3ce50e33929ca819d5c43538898 $GMP.tar.xz \
      b67ba0383ef7e8a8563734e2e889ef5ec3c3b898a01d00fa0a6869ad81c6ce01 $MPFR.tar.xz \
      91204cd32f164bd3b7c992d4a6a8ce6519511aadab30f78b6982d0bf8d73e931 $MPC.tar.xz \
      6eaf921d9eb987d3820b364ea9775bc19b965ec81490b6fdd716526c28e1995c $MINGW.tar.bz2 \
    | sha256sum -c \
 && for f in $BINUTILS $GMP $MPFR $MPC; do tar xf $f.tar.xz; done \
 && tar xf $MINGW.tar.bz2 \
 && rm -f ./*.tar.*

# GCC 16+ predeclares __stack_chk_guard as uintptr_t; mingw-w64 v14.0.0 defines it as void*.
COPY gcc-windows/mingw-w64-stack_chk_guard-uintptr.patch /work/patches/
RUN patch -d $MINGW -p0 < /work/patches/mingw-w64-stack_chk_guard-uintptr.patch

COPY gcc-windows/build-steps.sh /work/build-steps.sh
ARG JOBS=
# Steps that do not depend on the gcc commit (cached across commits).
RUN J=${JOBS:-$(nproc)} bash /work/build-steps.sh binutils_cross headers

# What to build: a full commit hash, a tag or a branch (token-injection = the current tip).
ARG GCC_REPO=https://github.com/YiRanMushroom/gcc-token-injection.git
ARG GCC_REF=e3d88ce1c4c8006cd8c1820de27dd7469395eb89
RUN git init -q /src/gcc \
 && git -C /src/gcc fetch -q --depth 1 "$GCC_REPO" "$GCC_REF" \
 && git -C /src/gcc checkout -q --detach FETCH_HEAD \
 && git -C /src/gcc log -1 --format='%H %cI'

# OPT_FLAGS/STRIP: "-O2"/1 as build-win.sh; "-O2 -g"/0 keeps debug info (larger zip).
ARG OPT_FLAGS=-O2
ARG STRIP=1
ENV OPT_FLAGS=${OPT_FLAGS} STRIP=${STRIP}
RUN J=${JOBS:-$(nproc)} bash /work/build-steps.sh gcc_cross_compiler crt winpthreads gcc_cross_all
RUN J=${JOBS:-$(nproc)} bash /work/build-steps.sh deps_win binutils_win
RUN J=${JOBS:-$(nproc)} bash /work/build-steps.sh prefix_base gcc_win package

# Default (last) stage: only the zip, for --output type=local.
FROM scratch AS artifact
COPY --from=build /out/ /
