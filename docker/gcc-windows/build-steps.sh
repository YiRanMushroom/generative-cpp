#!/bin/bash
# The steps of the Windows (x86_64-w64-mingw32, UCRT, posix threads, SEH) build of the GCC fork,
# taken from /opt/p3294/win/build-win.sh (a Canadian cross on Linux): a linux -> mingw cross
# toolchain from the same gcc source, then the Windows-hosted binutils and gcc, then a zip.
# Split into steps so that each Dockerfile RUN is cached separately; the downloads and their
# sha256 checks are done in gcc-windows.Dockerfile.
#
#   usage: build-steps.sh <step>...
#   env:   SRC (gcc source tree), W (work dir with src/ unpacked), J (jobs, default nproc),
#          BINUTILS MINGW GMP MPFR MPC (versions, set by the Dockerfile),
#          OPT_FLAGS (default -O2, as build-win.sh), STRIP (1: strip binaries, as build-win.sh)
set -euo pipefail

T=x86_64-w64-mingw32
BLD=x86_64-linux-gnu
SRC=${SRC:-/src/gcc}
W=${W:-/work}
J=${J:-$(nproc)}
OPT_FLAGS=${OPT_FLAGS:--O2}
STRIP=${STRIP:-1}
: "${BINUTILS:?}" "${MINGW:?}" "${GMP:?}" "${MPFR:?}" "${MPC:?}"
S=$W/src B=$W/build X=$W/cross D=$W/deps-win
PFX=gcc-token-injection-win64-ucrt
P=$W/$PFX
mkdir -p "$B" "$X" "$D"
export PATH=$X/bin:$PATH

# shellcheck disable=SC2054  # the commas are part of --enable-languages=c,c++
GCC_COMMON=(--target="$T" --enable-languages=c,c++ --disable-multilib --disable-nls
  --enable-checking=release --disable-bootstrap --enable-threads=posix --disable-lto
  --disable-libgomp --disable-libssp --disable-libquadmath --disable-libvtv --disable-libitm
  --disable-libstdcxx-pch --with-gnu-as --with-gnu-ld --without-isl
  "--with-pkgversion=token-injection win64-ucrt"
  CFLAGS="$OPT_FLAGS" CXXFLAGS="$OPT_FLAGS"
  CFLAGS_FOR_TARGET="$OPT_FLAGS" CXXFLAGS_FOR_TARGET="$OPT_FLAGS")
GX=$B/gcc-cross
GW=$B/gcc-win

# ---------------------------------------------------------------- stage 1: linux -> mingw cross
binutils_cross() {
  mkdir -p "$B/binutils-cross"; cd "$B/binutils-cross"
  "$S/$BINUTILS/configure" --prefix="$X" --target=$T --disable-multilib --disable-nls \
    --disable-werror --disable-gprofng
  make -j"$J"; make install
}
headers() {
  mkdir -p "$B/mingw-headers"; cd "$B/mingw-headers"
  "$S/$MINGW/mingw-w64-headers/configure" --host=$T --prefix=/$T --with-default-msvcrt=ucrt
  make install DESTDIR="$X"
}
gcc_cross_compiler() {
  mkdir -p "$GX"; cd "$GX"
  "$SRC/configure" --prefix="$X" "${GCC_COMMON[@]}"
  make -j"$J" all-gcc; make install-gcc
}
crt() {
  mkdir -p "$B/mingw-crt"; cd "$B/mingw-crt"
  "$S/$MINGW/mingw-w64-crt/configure" --host=$T --prefix=/$T --with-default-msvcrt=ucrt \
    --disable-lib32 --enable-lib64
  make -j"$J"; make install DESTDIR="$X"
}
winpthreads() {
  mkdir -p "$B/winpthreads"; cd "$B/winpthreads"
  "$S/$MINGW/mingw-w64-libraries/winpthreads/configure" --host=$T --prefix=/$T \
    --enable-shared --enable-static CFLAGS=-O2
  make -j"$J"; make install DESTDIR="$X"
}
gcc_cross_all() { cd "$GX"; make -j"$J"; make install; }

# ---------------------------------------------------------------- stage 2: mingw-hosted pieces
deps_win() {
  mkdir -p "$B/gmp-win"; cd "$B/gmp-win"     # -std=gnu17: gmp 6.3.0 configure is not C23 clean
  "$S/$GMP/configure" --build=$BLD --host=$T --prefix="$D" --disable-shared --enable-static \
    CC="$T-gcc -std=gnu17" CC_FOR_BUILD=gcc
  make -j"$J"; make install
  mkdir -p "$B/mpfr-win"; cd "$B/mpfr-win"
  "$S/$MPFR/configure" --build=$BLD --host=$T --prefix="$D" --disable-shared --enable-static \
    --with-gmp="$D"
  make -j"$J"; make install
  mkdir -p "$B/mpc-win"; cd "$B/mpc-win"
  "$S/$MPC/configure" --build=$BLD --host=$T --prefix="$D" --disable-shared --enable-static \
    --with-gmp="$D" --with-mpfr="$D"
  make -j"$J"; make install
}
binutils_win() {
  mkdir -p "$B/binutils-win"; cd "$B/binutils-win"
  "$S/$BINUTILS/configure" --build=$BLD --host=$T --target=$T --prefix="$P" --disable-multilib \
    --disable-nls --disable-werror --disable-gprofng CFLAGS=-O2 CXXFLAGS=-O2 LDFLAGS=-static
  make -j"$J"
}
# The final prefix: mingw-w64 runtime + binutils first (the gcc build wants the system headers
# at <sysroot>/x86_64-w64-mingw32/include), gcc is installed afterwards.
prefix_base() {
  rm -rf "$P"; mkdir -p "$P"
  for d in mingw-headers mingw-crt winpthreads; do make -C "$B/$d" install DESTDIR="$P"; done
  make -C "$B/binutils-win" install
}
gcc_win() {
  mkdir -p "$GW"; cd "$GW"
  "$SRC/configure" --build=$BLD --host=$T --prefix="$P" \
    --with-sysroot="$P" --with-native-system-header-dir=/$T/include \
    --with-gmp="$D" --with-mpfr="$D" --with-mpc="$D" "${GCC_COMMON[@]}" LDFLAGS=-static
  make -j"$J"; make install
}
package() {
  local SHA EPOCH
  SHA=$(git -C "$SRC" rev-parse --short=11 HEAD)
  EPOCH=$(git -C "$SRC" log -1 --format=%ct)
  cd "$P"
  # runtime DLLs for users' programs next to the compiler
  for f in libstdc++-6.dll libgcc_s_seh-1.dll libwinpthread-1.dll; do
    [ -e "bin/$f" ] || cp -v "$(find . -name $f | head -1)" bin/
  done
  find . -name '*.la' -delete
  if [ "$STRIP" = 1 ]; then
    find . -name '*.exe' -exec $T-strip {} +
    find . -name '*.dll' -exec $T-strip --strip-unneeded {} +
  fi
  rm -rf "$P/share/man" "$P/share/info"
  # CMake helper (target_native_macros) and example, when the source has them
  if [ -d "$SRC/contrib/token-injection/cmake" ]; then
    mkdir -p share/token-injection
    cp -r "$SRC/contrib/token-injection/cmake" "$SRC/contrib/token-injection/example" share/token-injection/
  fi
  { echo "gcc source commit: $SHA ($(git -C "$SRC" log -1 --format=%cd --date=short))"
    echo "target/host: $T, UCRT, posix threads (winpthreads), SEH"
    echo "$BINUTILS, $MINGW (--with-default-msvcrt=ucrt), $GMP, $MPFR, $MPC"
    echo "flags: $OPT_FLAGS, strip=$STRIP"
    echo "built by docker/gcc-windows.Dockerfile (steps of build-win.sh)"; } > BUILD-INFO.txt
  cd "$W"
  # zip with the commit time on every entry, in sorted order, without extra attributes
  find "$PFX" -exec touch -h -d "@$EPOCH" {} +
  mkdir -p /out
  find "$PFX" -print | LC_ALL=C sort | zip -qX "/out/gcc-token-injection-$SHA-$T-ucrt.zip" -@
  ls -l /out
}

for step in "$@"; do
  echo "=== $step"
  "$step"
done
