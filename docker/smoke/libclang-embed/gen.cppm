module;
#include <meta>
#include <string>
export module gen;

consteval std::meta::decorator_result impl(std::meta::info f) {
  return std::meta::native_consteval_implementation_as(f, "");
}

export namespace gen {
@impl std::string name(std::meta::native::info t) {
  return "n:" + std::meta::native::identifier_of(t);
}
} // namespace gen
