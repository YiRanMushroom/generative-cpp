// The WebAssembly target (PKG-WASM-TARGET): reflection with no standard library (wasm32-unknown-unknown has
// none), compiled with -nostdlib and linked with wasm-ld --no-entry --export-all, as emscripten's tools would.
using info = decltype(^^int);
consteval bool same(info a, info b) { return a == b; }
static_assert(same(^^int, ^^int) && !same(^^int, ^^long));
extern "C" int answer() { return same(^^char, ^^char) ? 42 : 0; }
