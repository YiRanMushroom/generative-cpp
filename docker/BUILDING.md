# Docker builds of the token-injection compilers

Reproducible builds of the two compiler forks, each for Linux and Windows hosts:

| File | Compiler | Host | Output |
|---|---|---|---|
| `gcc-linux.Dockerfile` | [GCC fork](https://github.com/YiRanMushroom/gcc-token-injection) (branch `token-injection`) | x86_64-linux-gnu | `gcc-token-injection-<hash>-x86_64-linux-gnu.tar.xz` |
| `gcc-windows.Dockerfile` | same | x86_64-w64-mingw32 (UCRT) | `gcc-token-injection-<hash>-x86_64-w64-mingw32-ucrt.zip` |
| `clang-linux.Dockerfile` | [Clang fork](https://github.com/YiRanMushroom/clang-token-injection) (tags `ti-tNNN`) | x86_64-linux-gnu | `clang-token-injection-<hash>-x86_64-linux-gnu.tar.xz` |
| `clang-windows.Dockerfile` | same | x86_64-w64-mingw32 (UCRT) | `clang-token-injection-<hash>-x86_64-w64-mingw32-ucrt.zip` |

What each build is:
- **gcc-linux**: the release build's configure (`--enable-languages=c++ --disable-bootstrap
  --disable-multilib --disable-nls --enable-checking=release`, libsanitizer/libgomp/libitm/libvtv/
  libquadmath/libssp and LTO disabled), with `CFLAGS`/`CXXFLAGS="-O2 -g"` (build arg `OPT_FLAGS`).
  Installed to `/opt/gcc-token-injection`; it uses the system's binutils and C library.
- **gcc-windows**: the steps of the project's original `build-win.sh` (in `gcc-windows/build-steps.sh`): a
  linux -> mingw-w64 UCRT cross toolchain from the same GCC source, then the Windows-hosted
  binutils 2.47 and GCC (gmp 6.3.0, mpfr 4.2.2, mpc 1.4.1, mingw-w64 v14.0.0 with the
  `__stack_chk_guard` patch), posix threads, SEH, then a self-contained zip. `-O2`, stripped, as
  the script; `--build-arg OPT_FLAGS="-O2 -g" --build-arg STRIP=0` keeps debug info.
- **clang-linux**: built with clang 20 + lld; RelWithDebInfo with `-O2 -gline-tables-only` (as the
  tag builds), X86 target, assertions on (`ASSERTIONS`), the bytecode constant interpreter as the
  default evaluator (`CONST_INTERP`, `CLANG_USE_EXPERIMENTAL_CONST_INTERP=ON` as the tag builds),
  `BUILD_SHARED_LIBS=OFF` (one self-contained `clang` binary), libc++/libc++abi/libunwind built
  with the new clang (`LLVM_ENABLE_RUNTIMES`). Installed to `/opt/clang-token-injection`: clang,
  clang++, the resource headers (with `<meta>`) and the runtimes. `--build-arg CLANG_TOOLS_EXTRA=1`
  also builds clang-tools-extra and packages `clangd`. The default C++ library stays libstdc++;
  use `-stdlib=libc++` for the packaged one.
- **clang-windows**: the fork's own `clang/utils/token-injection/win/build-win.sh` with the pinned
  llvm-mingw 20261202 release: clang + lld for Windows, with the mingw-w64 UCRT sysroot, libc++ and
  compiler-rt; runs on Windows 10+ with nothing else installed. Release, stripped, assertions on,
  bytecode interpreter (the script's settings; see its README in the fork).

Reproducibility: the base image is pinned by digest, Ubuntu packages come from
`snapshot.ubuntu.com` at a fixed date (`APT_SNAPSHOT`, empty = live archive), every download is
sha256-checked, the source is fetched by commit hash or tag, and tarballs/zips get sorted entries
with the commit time as mtime. Builds are not guaranteed bit-identical (compiler outputs and zip
metadata were not audited for that).

## Prerequisites

- Docker with BuildKit (Docker Desktop, or Docker Engine 23+ / `docker buildx`), on an x86_64 host.
- Network access (Docker Hub, GitHub, ftp.gnu.org, sourceforge.net, snapshot.ubuntu.com).
- Disk and time per target: see the table below. RAM: 16 GB is enough with the defaults.

## One command per target

Run from the repository root; the build context is `docker/`. `--output type=local,dest=out` writes
only the tarball or zip to `out/`.

    docker build -f docker/gcc-linux.Dockerfile     --output type=local,dest=out docker
    docker build -f docker/gcc-windows.Dockerfile   --output type=local,dest=out docker
    docker build -f docker/clang-linux.Dockerfile   --output type=local,dest=out docker
    docker build -f docker/clang-windows.Dockerfile --output type=local,dest=out docker

Build args (all files): `GCC_REF` / `CLANG_REF` (what to build: a full commit hash, a tag or a
branch; defaults `e3d88ce1c4c8006cd8c1820de27dd7469395eb89` and `ti-t044`; `GCC_REF=token-injection`
builds the current tip), `JOBS` (default: `nproc`), `APT_SNAPSHOT`, `BASE`. clang-linux also has
`LINK_JOBS` (default 1), `ASSERTIONS` (ON), `CONST_INTERP` (ON), `CLANG_TOOLS_EXTRA` (0).
Example:

    docker build -f docker/clang-linux.Dockerfile --build-arg CLANG_REF=ti-t045 \
      --build-arg CLANG_TOOLS_EXTRA=1 --output type=local,dest=out docker

The Linux files also have a runnable image (`--target image`): Ubuntu 24.04 with the installed
compiler on the PATH, used for the smoke test below.

## Expected time and disk

Estimates (none of these builds has been run in Docker yet). Time is on 4 cores. Disk is the
peak use in Docker's storage, including the base image and the source.

| Target | Time (4 cores) | Peak disk | Output size |
|---|---|---|---|
| gcc-linux | 0.5–1 h | ~8 GB | ~150–300 MB |
| gcc-windows | 1.5–2.5 h | ~12 GB (build dirs stay in layers for caching) | ~100 MB |
| clang-linux | 3–5 h | ~15 GB | ~150–300 MB |
| clang-windows | 3–5 h | ~25 GB (script's ~20 GB work dir + source) | ~250 MB |

The Clang builds remove their build directories in the same step, so the cached layers stay
small but an interrupted build starts again from the configure step. For repeated builds,
consider a self-hosted runner with a persistent Docker cache, or adding ccache with a BuildKit
cache mount (`RUN --mount=type=cache,target=/ccache` and `-DCMAKE_CXX_COMPILER_LAUNCHER=ccache`).

## Smoke test

`smoke/hello.cpp` uses C++26 reflection through the compiler's `<meta>` and prints `Hello`.

GCC (Linux):

    docker build -f docker/gcc-linux.Dockerfile --target image -t gcc-ti docker
    docker run --rm -v "$PWD/docker/smoke:/s:ro" gcc-ti \
      sh -c 'g++ --version && g++ -std=c++26 -freflection /s/hello.cpp -o /tmp/h && /tmp/h'

Clang (Linux), with libstdc++ and with the packaged libc++:

    docker build -f docker/clang-linux.Dockerfile --target image -t clang-ti docker
    docker run --rm -v "$PWD/docker/smoke:/s:ro" clang-ti sh -c '
      clang++ --version &&
      clang++ -std=c++26 -freflection /s/hello.cpp -o /tmp/h && /tmp/h &&
      clang++ -std=c++26 -freflection -stdlib=libc++ /s/hello.cpp -o /tmp/h2 &&
      LD_LIBRARY_PATH=/opt/clang-token-injection/lib/x86_64-unknown-linux-gnu /tmp/h2'

From a tarball on any x86_64 Linux host: unpack it to `/opt` and use the same commands with
`/opt/gcc-token-injection/bin/g++` or `/opt/clang-token-injection/bin/clang++`.

Windows zips: unzip on Windows and run, from the unpacked directory,

    bin\g++ -std=c++26 -freflection hello.cpp -o hello.exe && hello.exe
    bin\clang++ -std=c++26 -freflection hello.cpp -o hello.exe && hello.exe

(the GCC zip needs its `bin\` on the PATH for `libstdc++-6.dll` at run time, or `-static`). The
Clang fork also has `clang/utils/token-injection/win/smoke-win.ps1`, which runs a set of lit tests
against an unpacked zip (see the README next to it).

## GitHub Actions

[`.github/workflows/compilers.yml`](../.github/workflows/compilers.yml) builds the four targets as
a matrix and uploads each output as an artifact. On a standard GitHub-hosted runner (4 cores,
16 GB RAM, about 14 GB free disk) the limits are disk and RAM, not time: the workflow first frees
disk by removing preinstalled toolchains (about 45 GB free afterwards), and the Clang Linux build
links one binary at a time (`LINK_JOBS=1`). Larger or self-hosted runners avoid both limits.
