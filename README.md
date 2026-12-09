# Generative C++ (gcpp)

Reproducible builds of the experimental Clang compiler of Generative C++ (gcpp), which implements
token-sequence injection (P4380R1 "Token Sequence Injection" plus extensions) on top of C++26
reflection:

| Compiler | Source |
|---|---|
| Clang fork | [YiRanMushroom/clang-token-injection](https://github.com/YiRanMushroom/clang-token-injection), tags `ti-tNNN` |

It is built for two hosts, Linux (x86_64-linux-gnu) and Windows (x86_64-w64-mingw32, UCRT), by the
Dockerfiles in [`docker/`](docker/). The exact source tag is pinned in [`versions.env`](versions.env).

## Getting a compiler

The [compilers workflow](.github/workflows/compilers.yml) builds both packages on every change to
`versions.env` or `docker/`, smoke-tests them (the Linux package on Linux, the Windows package on a
Windows runner), uploads them as workflow artifacts, and publishes them as a GitHub Release named
after the Clang tag (`clang-ti-tNNN`, titled "Generative C++ (gcpp) clang-ti-tNNN") with the
packages `gcpp-clang-linux-x86_64.tar.xz` and `gcpp-clang-win64-ucrt.zip`. It can also be started
by hand (Actions → compilers → Run workflow) with another ref.

Each release also carries the design paper, [`paper/generative-cpp.pdf`](paper/generative-cpp.pdf)
(Generative C++: design, rationale, the Clang implementation and proposed wording). When the PDF
changes, the [paper workflow](.github/workflows/paper.yml) replaces it on the latest release.

Releases up to `gcc-ae23e41720e-clang-ti-t177` also carried a GCC fork build; GCC is no longer
built or released here.

## Building locally

With Docker (BuildKit), from this directory:

    docker build -f docker/clang-linux.Dockerfile --output type=local,dest=out docker

The other target is `clang-windows`. Source refs, build options, expected time and disk use, and
the smoke test are described in [`docker/BUILDING.md`](docker/BUILDING.md).
