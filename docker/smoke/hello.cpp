// Smoke test for the packaged compilers: C++26 reflection with the compiler's <meta>.
//   g++     -std=c++26 -freflection hello.cpp -o hello
//   clang++ -std=c++26 -freflection -stdlib=libc++ hello.cpp -o hello
#include <cstdio>
#include <meta>
#include <string_view>

struct Hello {};

int main() {
  constexpr std::string_view name = std::meta::identifier_of(^^Hello);
  std::printf("%.*s\n", static_cast<int>(name.size()), name.data());
  return name == "Hello" ? 0 : 1;
}
