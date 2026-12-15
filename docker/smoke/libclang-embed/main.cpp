#include <meta>
#include <string>

consteval std::meta::decorator_result nc(std::meta::info f) {
  return std::meta::native_consteval_as(f, "");
}

namespace gen {
@nc consteval std::string name(std::meta::info);
} // namespace gen

struct Row {};
static_assert(gen::name(^^Row) == "n:Row");
