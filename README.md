# Generative C++ (gcpp)

Reproducible builds of the two experimental C++ compilers of Generative C++ (gcpp) that implement token-sequence
injection (P4380R1 "Token Sequence Injection" plus extensions) on top of C++26 reflection:

| Compiler | Source |
|---|---|
| GCC fork | [YiRanMushroom/gcc-token-injection](https://github.com/YiRanMushroom/gcc-token-injection), branch `token-injection` |
| Clang fork | [YiRanMushroom/clang-token-injection](https://github.com/YiRanMushroom/clang-token-injection), tags `ti-tNNN` |

Each is built for two hosts, Linux (x86_64-linux-gnu) and Windows (x86_64-w64-mingw32, UCRT),
by the Dockerfiles in [`docker/`](docker/). The exact source commits are pinned in
[`versions.env`](versions.env).

## Getting a compiler

The [compilers workflow](.github/workflows/compilers.yml) builds all four packages on every
change to `versions.env` or `docker/`, smoke-tests the Linux ones, and uploads them as workflow
artifacts, and publishes them as a GitHub Release titled "Generative C++ (gcpp) <tag>"
with the packages `gcpp-gcc-linux-x86_64.tar.xz`, `gcpp-gcc-win64-ucrt.zip`,
`gcpp-clang-linux-x86_64.tar.xz` and `gcpp-clang-win64-ucrt.zip`. It can also be started by hand (Actions → compilers → Run workflow) with other refs.

## Building locally

With Docker (BuildKit), from this directory:

    docker build -f docker/gcc-linux.Dockerfile --output type=local,dest=out docker

The other targets are `gcc-windows`, `clang-linux` and `clang-windows`. Source refs, build
options, expected time and disk use, and the smoke test are described in
[`docker/BUILDING.md`](docker/BUILDING.md).
