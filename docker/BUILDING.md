# Docker builds of the Generative C++ (gcpp) Clang compiler

Reproducible builds of the Clang fork for Linux and Windows hosts:

| File | Compiler | Host | Output |
|---|---|---|---|
| `clang-linux.Dockerfile` | [Clang fork](https://github.com/YiRanMushroom/clang-token-injection) (tags `ti-tNNN`) | x86_64-linux-gnu | `gcpp-clang-linux-x86_64.tar.xz` |
| `clang-windows.Dockerfile` | same | x86_64-w64-mingw32 (UCRT) | `gcpp-clang-win64-ucrt.zip` |

What each build is:
- **clang-linux**: built with clang 20 + lld; RelWithDebInfo with `-O2 -gline-tables-only` (as the
  tag builds), X86 target, assertions on (`ASSERTIONS`), the bytecode constant interpreter as the
  default evaluator (`CONST_INTERP`, `CLANG_USE_EXPERIMENTAL_CONST_INTERP=ON` as the tag builds),
  `BUILD_SHARED_LIBS=OFF` (one self-contained `clang` binary), libc++/libc++abi/libunwind built
  with the new clang (`LLVM_ENABLE_RUNTIMES`). Installed to `/opt/gcpp-clang-linux-x86_64`: clang,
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
- Network access (Docker Hub, GitHub, snapshot.ubuntu.com).
- Disk and time per target: see the table below. RAM: 16 GB is enough with the defaults.

## One command per target

Run from the repository root; the build context is `docker/`. `--output type=local,dest=out` writes
only the tarball or zip to `out/`.

    docker build -f docker/clang-linux.Dockerfile   --output type=local,dest=out docker
    docker build -f docker/clang-windows.Dockerfile --output type=local,dest=out docker

Build args (both files): `CLANG_REF` (what to build: a full commit hash, a tag or a branch; default
`ti-t053`, CI passes the one in `versions.env`), `JOBS` (default: `nproc`), `APT_SNAPSHOT`, `BASE`. clang-linux also has `LINK_JOBS`
(default 1), `ASSERTIONS` (ON), `CONST_INTERP` (ON), `CLANG_TOOLS_EXTRA` (1: clangd). Example:

    docker build -f docker/clang-linux.Dockerfile --build-arg CLANG_REF=ti-t045 \
      --build-arg CLANG_TOOLS_EXTRA=1 --output type=local,dest=out docker

clang-linux also has a runnable image (`--target image`): Ubuntu 24.04 with the installed compiler
on the PATH, used for the smoke test below.

## Expected time and disk

Time is on 4 cores. Disk is the peak use in Docker's storage, including the base image and the
source.

| Target | Time (4 cores) | Peak disk | Output size |
|---|---|---|---|
| clang-linux | 3–5 h | ~15 GB | ~150–300 MB |
| clang-windows | 3–5 h | ~25 GB (script's ~20 GB work dir + source) | ~250 MB |

The builds remove their build directories in the same step, so the cached layers stay small but an
interrupted build starts again from the configure step. For repeated builds, consider a
self-hosted runner with a persistent Docker cache, or adding ccache with a BuildKit cache mount
(`RUN --mount=type=cache,target=/ccache` and `-DCMAKE_CXX_COMPILER_LAUNCHER=ccache`).

## Smoke test

`smoke/hello.cpp` uses C++26 reflection through the compiler's `<meta>` and prints `Hello`.

Linux, with libstdc++ and with the packaged libc++:

    docker build -f docker/clang-linux.Dockerfile --target image -t clang-ti docker
    docker run --rm -v "$PWD/docker/smoke:/s:ro" clang-ti sh -c '
      clang++ --version &&
      clang++ -std=c++26 -freflection /s/hello.cpp -o /tmp/h && /tmp/h &&
      clang++ -std=c++26 -freflection -stdlib=libc++ /s/hello.cpp -o /tmp/h2 &&
      LD_LIBRARY_PATH=/opt/gcpp-clang-linux-x86_64/lib/x86_64-unknown-linux-gnu /tmp/h2'

From the tarball on any x86_64 Linux host: unpack it to `/opt` and use the same commands with
`/opt/gcpp-clang-linux-x86_64/bin/clang++`.

Windows zip: unzip on Windows and run, from the unpacked directory,

    bin\clang++ -std=c++26 -freflection hello.cpp -o hello.exe && hello.exe

The Clang fork also has `clang/utils/token-injection/win/smoke-win.ps1`, which runs a set of lit
tests against an unpacked zip (see the README next to it), and `smoke/smoke-pkg.ps1` here builds
what a user builds with it: the fork's CMake example of native code, `std.all`, clang-format,
clangd, P3294's `examples/starter-native` (also with the static MSVC runtime), native code that
crashes, and installing it over an older package (`-Old`). The workflow runs both on a Windows
runner, on the zip it built.

## GitHub Actions

[`.github/workflows/compilers.yml`](../.github/workflows/compilers.yml) builds the two targets as a
matrix, uploads each output as an artifact, smoke-tests both (Linux: `smoke/hello.cpp` and the fork's
native example; Windows: the two scripts above) and publishes both as the release `clang-<CLANG_REF>`
once both smoke tests passed. `workflow_dispatch` with `packages_from_run=<run id>` reruns only the
smoke tests, on the packages of that run (no build, no release).
On a standard GitHub-hosted runner (4 cores, 16 GB RAM, about 14 GB free disk) the limits are disk
and RAM, not time: the workflow first frees disk by removing preinstalled toolchains (about 45 GB
free afterwards), and the Clang Linux build links one binary at a time (`LINK_JOBS=1`). Larger or
self-hosted runners avoid both limits.
