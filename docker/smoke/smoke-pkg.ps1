# Smoke test of an unpacked Windows package as a user gets it: CMake projects, std.all, clang-format,
# clangd, native code that crashes, libclang embedding, the static MSVC runtime and (with -Old) installing it over an older
# package. Run by CI (compilers.yml, clang-windows-smoke) on the zip it built, and by the integrator's
# local pre-tag check on the local zip. The lit part is the fork's smoke-win.ps1, run before this.
#
#   smoke-pkg.ps1 -Prefix <unpacked package> -Example <fork clang/utils/token-injection/example>
#                 -Starter <P3294 examples/starter-native> [-Old <older unpacked package>] [-Work <dir>]
#                 [-OldCMake <cmake.exe older than 4.5, for the toolchain file's CMake < 4.5 branch>]
#
# Needs Visual Studio (MSVC ABI sections), cmake 3.31 or later on the PATH, python. Every section prints
# name=ok, name=FAIL or name=skipped; the last line counts them, and the exit code is 1 when one failed.
param(
  [Parameter(Mandatory = $true)][string]$Prefix,
  [Parameter(Mandatory = $true)][string]$Example,
  [Parameter(Mandatory = $true)][string]$Starter,
  [string]$Old,
  [string]$Work,
  # A CMake older than 4.5 (CI: 3.31.1): the example through gcpp-toolchain.cmake, whose CMake < 4.5 branch sets the
  # language flags itself (t233: it broke MSVC-target configures on CMake 3.31; main 2026-12-16). Without it: skipped.
  [string]$OldCMake,
  # The integrator's local pre-tag smoke: skips the static MSVC runtime rebuilds (/MT, /MTd); CI runs them (main 2026-12-15).
  [switch]$Quick
)
$ErrorActionPreference = 'Continue'
$pfx = (Resolve-Path $Prefix).Path
$Example = (Resolve-Path $Example).Path
$Starter = (Resolve-Path $Starter).Path
if (-not $Work) { $Work = Join-Path ([IO.Path]::GetTempPath()) "gcpp-smoke-pkg-$PID" }
New-Item -ItemType Directory -Force $Work | Out-Null
$d = (Resolve-Path $Work).Path
# The example is built from a private copy: the clangd row touches geo.cppm, and smoke-win may be building from the
# same source beside this run (t237: the touch made smoke-win's mathc build see geo out of date).
Copy-Item -Recurse -Force $Example "$d\example-src"; $Example = "$d\example-src"
$T = [Diagnostics.Stopwatch]::StartNew()
$verdicts = [ordered]@{}
function Lap([string]$what, $sw) { "time $what = $([Math]::Round($sw.Elapsed.TotalSeconds))s" }
function Verdict([string]$name, [string]$v, [string]$why = '') {
  $script:verdicts[$name] = $v
  if ($why) { "$name=$v ($why)" } else { "$name=$v" }
}
function Run-App($dir) {  # runs the first app.exe under $dir: @(rc, output)
  $exe = Get-ChildItem $dir -Recurse -Filter app.exe | Select-Object -First 1
  if (-not $exe) { return @('noexe', '') }
  $out = (& $exe.FullName 2>&1 | Out-String).Trim() -replace "`r?`n", ' | '
  return @("$LASTEXITCODE", $out)
}
function Short([string]$s, [int]$n) { $s.Substring(0, [Math]::Min($n, $s.Length)) }
"package: $pfx"; Get-Content "$pfx\VERSION" -ErrorAction SilentlyContinue

$env:PATH = "$pfx\bin;$env:PATH"
$cxx = "$pfx\bin\clang++.exe" -replace '\\', '/'
$pp = $pfx -replace '\\', '/'

foreach ($k in @(@{n = 'mingw'; x = @('-DCMAKE_EXPORT_COMPILE_COMMANDS=ON') }, @{n = 'msvc'; x = @('-DCMAKE_CXX_COMPILER_TARGET=x86_64-pc-windows-msvc') })) {
  $n = $k.n; $b = "$d\example-$n"
  "== CMake example ($n): build, no-op rebuild, run (prints 12)"
  $sw = [Diagnostics.Stopwatch]::StartNew()
  cmake -G Ninja -B $b -S $Example "-DCMAKE_CXX_COMPILER=$cxx" "-DCMAKE_PREFIX_PATH=$pp" @($k.x) *> "$b.configure.log"
  if ($LASTEXITCODE -ne 0) { Get-Content "$b.configure.log" -Tail 20; Verdict "example-$n" FAIL configure; continue }
  cmake --build $b -v *> "$b.build.log"; $bl = $LASTEXITCODE
  Lap "example-$n build" $sw
  if ($bl -ne 0) { Select-String -Path "$b.build.log" -Pattern 'error|FAILED' | Select-Object -First 20 | ForEach-Object Line; Verdict "example-$n" FAIL build; continue }
  $re = cmake --build $b 2>&1
  $noop = ("$re" -match 'no work to do')
  if (-not $noop) { $re | Select-Object -Last 5 }
  $r, $out = Run-App $b
  "app rc=$r output=[$out] no-op-rebuild=$noop"
  if ($out -eq '12' -and $noop) { Verdict "example-$n" ok } else { Verdict "example-$n" FAIL }
}

# Native code edited after a build (main 2026-12-16; FIX-NATIVE-2-IMPLIB-RESTAT, 5eab90cd04e5): only Windows has the
# native library's import library, which an unchanged export set leaves as it was, so only here can an endless relink
# show. A copy of the example is built, geo.cppm's native body edited (not its exports), built again; then a build and
# the native step must have nothing to do.
foreach ($k in @(@{n = 'mingw'; x = @() }, @{n = 'msvc'; x = @('-DCMAKE_CXX_COMPILER_TARGET=x86_64-pc-windows-msvc') })) {
  $n = $k.n; $b = "$d\edit-noop-$n"; $src = "$d\edit-noop-$n-src"
  "== native edit, then no-op ($n): build, edit geo.cppm's native body, build, then nothing to do"
  $sw = [Diagnostics.Stopwatch]::StartNew()
  Copy-Item -Recurse $Example $src
  cmake -G Ninja -B $b -S $src "-DCMAKE_CXX_COMPILER=$cxx" "-DCMAKE_PREFIX_PATH=$pp" @($k.x) *> "$b.configure.log"
  if ($LASTEXITCODE -ne 0) { Get-Content "$b.configure.log" -Tail 20; Verdict "edit-noop-$n" FAIL configure; continue }
  cmake --build $b *> "$b.build1.log"
  if ($LASTEXITCODE -ne 0) { Select-String -Path "$b.build1.log" -Pattern 'error|FAILED' | Select-Object -First 10 | ForEach-Object Line; Verdict "edit-noop-$n" FAIL build; continue }
  Add-Content "$src\geo.cppm" "// edited"
  cmake --build $b *> "$b.build2.log"
  if ($LASTEXITCODE -ne 0) { Select-String -Path "$b.build2.log" -Pattern 'error|FAILED' | Select-Object -First 10 | ForEach-Object Line; Verdict "edit-noop-$n" FAIL 'build after the edit'; continue }
  $re = cmake --build $b 2>&1
  $noop = ("$re" -match 'no work to do')
  $nn = ninja -f "$b\gcpp\native.ninja" -n 2>&1
  $nnoop = ("$nn" -match 'no work to do')
  Lap "edit-noop-$n" $sw
  if (-not $noop) { $re | Select-Object -Last 5 }
  if (-not $nnoop) { $nn | Select-Object -Last 5 }
  $r, $out = Run-App $b
  "app rc=$r output=[$out] no-op-build=$noop native-step-no-op=$nnoop"
  if ($noop -and $nnoop -and $out -eq '12') { Verdict "edit-noop-$n" ok } else { Verdict "edit-noop-$n" FAIL }
}

$tcf = "$pfx\lib\cmake\gcpp\gcpp-toolchain.cmake" -replace '\\', '/'
foreach ($k in @(@{n = 'mingw'; x = @() }, @{n = 'msvc'; x = @('-DCMAKE_CXX_COMPILER_TARGET=x86_64-pc-windows-msvc') })) {
  $n = $k.n; $b = "$d\toolchain-oldcmake-$n"
  if (-not $OldCMake) { "== toolchain file with an old CMake ($n)"; Verdict "toolchain-oldcmake-$n" skipped 'no -OldCMake'; continue }
  $ver = ((& $OldCMake --version) | Select-Object -First 1) -replace 'cmake version ', ''
  "== toolchain file with CMake $ver ($n): the example configured with --toolchain gcpp-toolchain.cmake, build, run (prints 12)"
  $sw = [Diagnostics.Stopwatch]::StartNew()
  & $OldCMake -G Ninja -B $b -S $Example --toolchain $tcf @($k.x) *> "$b.configure.log"
  if ($LASTEXITCODE -ne 0) { Get-Content "$b.configure.log" -Tail 20; Verdict "toolchain-oldcmake-$n" FAIL configure; continue }
  & $OldCMake --build $b -v *> "$b.build.log"; $bl = $LASTEXITCODE
  Lap "toolchain-oldcmake-$n" $sw
  if ($bl -ne 0) { Select-String -Path "$b.build.log" -Pattern 'error|FAILED' | Select-Object -First 20 | ForEach-Object Line; Verdict "toolchain-oldcmake-$n" FAIL build; continue }
  $r, $out = Run-App $b
  "app rc=$r output=[$out]"
  if ($out -eq '12') { Verdict "toolchain-oldcmake-$n" ok } else { Verdict "toolchain-oldcmake-$n" FAIL }
}

"== std.all (spec 5.5) on the package's libc++: precompile prints nothing; vector, thread, println, memset run"
$sw = [Diagnostics.Stopwatch]::StartNew()
$sa = "$d\stdall"; New-Item -ItemType Directory -Force $sa | Out-Null
$f = @('-std=c++26', '-freflection', '-ftoken-injection', '-fdecorators')
Set-Content -Encoding ascii "$sa\main.cpp" @'
import std.all;
int main() {
  std::vector<int> v{1, 2, 3};
  int s = 0;
  std::thread t([&] { for (int x : v) s += x; });
  t.join();
  char b[4];
  ::memset(b, 0, sizeof b);
  std::println("{}", s + b[0]);
}
'@
$pre = & $cxx @f --precompile "$pfx\share\gcpp\std.all.cppm" -o "$sa\std.all.pcm" 2>&1 | Out-String
"precompile rc=$LASTEXITCODE output=[$($pre.Trim())]"
& $cxx @f -c "$sa\std.all.pcm" -o "$sa\std.all.o" 2>&1 | Select-Object -First 10
& $cxx @f "-fmodule-file=std.all=$sa\std.all.pcm" "$sa\main.cpp" "$sa\std.all.o" -o "$sa\stdall.exe" 2>&1 | Select-Object -First 20
$out = if (Test-Path "$sa\stdall.exe") { (& "$sa\stdall.exe" 2>&1 | Out-String).Trim() } else { 'noexe' }
"run output=[$out]"
if ($pre.Trim() -eq '' -and "$out" -eq '6') { Verdict std.all ok } else { Verdict std.all FAIL }
Lap 'std.all' $sw

"== wasm: --target=wasm32-unknown-unknown -nostdlib -c with -freflection, wasm-ld --no-entry --export-all; emscripten's tools"
$wd = "$d\wasm"; New-Item -ItemType Directory -Force $wd | Out-Null
$wtools = @('wasm-ld', 'llvm-ar', 'llvm-ranlib', 'llvm-nm', 'llvm-objcopy', 'llvm-strip', 'llvm-dwarfdump') | Where-Object { -not (Test-Path "$pfx\bin\$_.exe") }
& $cxx --target=wasm32-unknown-unknown -nostdlib -std=c++26 -freflection -c "$PSScriptRoot\wasm.cpp" -o "$wd\wasm.o" 2>&1 | Select-Object -First 10
$wr1 = $LASTEXITCODE
if (Test-Path "$pfx\bin\wasm-ld.exe") { & "$pfx\bin\wasm-ld.exe" --no-entry --export-all "$wd\wasm.o" -o "$wd\wasm.wasm" 2>&1 | Select-Object -First 10; $wr2 = $LASTEXITCODE } else { $wr2 = 'no wasm-ld' }
$magic = if (Test-Path "$wd\wasm.wasm") { -join ([IO.File]::ReadAllBytes("$wd\wasm.wasm")[0..3] | ForEach-Object { '{0:x2}' -f $_ }) } else { 'none' }
"compile rc=$wr1 link rc=$wr2 magic=$magic missing tools=[$($wtools -join ', ')]"
if ($wr1 -eq 0 -and $wr2 -eq 0 -and $magic -eq '0061736d' -and -not $wtools) { Verdict wasm ok } else { Verdict wasm FAIL }

"== clang-format: a file with ^^{ } and a decorator, LLVM style, formatting twice changes nothing"
$cf = "$pfx\bin\clang-format.exe"
$fd = "$d\fmt"; New-Item -ItemType Directory -Force $fd | Out-Null
Set-Content -Encoding ascii "$fd\in.cpp" @'
#include <meta>
consteval void log(std::meta::info r) {}
consteval std::meta::info tokens(  ) { return ^^{  int   x =  1 ; struct  P { int a,b; }; }; }
@log
struct   S { int  a ;  double b; };
@log  void f (int  x) {   }
'@
if (-not (Test-Path $cf)) { Verdict clang-format FAIL 'no clang-format.exe in the package' } else {
  Copy-Item -Force "$fd\in.cpp" "$fd\out.cpp"
  & $cf -style=LLVM -i "$fd\out.cpp"; $r1 = $LASTEXITCODE; $o1 = Get-Content -Raw "$fd\out.cpp"
  & $cf -style=LLVM -i "$fd\out.cpp"; $r2 = $LASTEXITCODE; $o2 = Get-Content -Raw "$fd\out.cpp"
  "rc=$r1/$r2 changed-first=$($o1 -ne (Get-Content -Raw "$fd\in.cpp")) same-second=$($o1 -eq $o2)"
  $o1.Trim() -split "`r?`n" | Select-Object -First 12
  $missing = @('bin\git-clang-format', 'share\clang\clang-format-diff.py', 'share\clang\clang-format.py', 'share\clang\clang-format.el') | Where-Object { -not (Test-Path "$pfx\$_") }
  if ($missing) { Verdict clang-format FAIL "missing helpers: $($missing -join ', ')" }
  elseif ($r1 -eq 0 -and $r2 -eq 0 -and $o1 -eq $o2 -and $o1 -match '\^\^\{' -and $o1 -match '@log') { Verdict clang-format ok }
  else { Verdict clang-format FAIL }
}

"== clangd on the CMake example (mingw build's compile_commands; isolated native calls)"
$sw = [Diagnostics.Stopwatch]::StartNew()
if ($verdicts['example-mingw'] -ne 'ok') { Verdict clangd FAIL 'the mingw example did not build' } else {
  $cl = python "$PSScriptRoot\clangd_check.py" "$pfx\bin\clangd.exe" $Example "$d\example-mingw" 2>&1
  $cl
  if ("$($cl | Select-Object -Last 1)" -eq 'clangd-check=ok') { Verdict clangd ok } else { Verdict clangd FAIL }
}
Lap 'clangd' $sw

"== starter-native (default preset: Debug, MSVC ABI): configure, build, run"
$sw = [Diagnostics.Stopwatch]::StartNew()
$sd = "$d\starter-native"
robocopy $Starter $sd /MIR /XD build build-release build-mingw out-* /NFL /NDL /NJH /NJS /NP | Out-Null
$b = "$sd\out-default"
Push-Location $sd
cmake --preset default -B $b "-DGCPP_ROOT=$pfx" *> "$b.configure.log"; $c = $LASTEXITCODE
cmake --build $b *> "$b.build.log"; $bl = $LASTEXITCODE
Pop-Location
$r, $out = Run-App $b
"starter-native/default configure=$c build=$bl run=$r output=[$(Short $out 160)]"
if ($bl -ne 0) { Get-Content "$b.build.log" | Select-String 'error' | Select-Object -First 4 | ForEach-Object Line }
if ($c -eq 0 -and $bl -eq 0 -and $r -eq '0') { Verdict starter-native ok } else { Verdict starter-native FAIL }
Lap 'starter-native default' $sw

"== native crash cases (starter-native default preset; hidden desktop, 60 s each): a null write, abort(), assert() in native code: the compiler exits 1 with the error 'call of native function '...' ended with an unhandled exception' (spec 20 text, t235) (in-process native calls, FIX-NATIVE-INPROC-SEH, t229; before it the compiler crashed: 'clang frontend command failed'); clangd --check ends without hanging"
$sw = [Diagnostics.Stopwatch]::StartNew()
$cfgp = "$sd\src\cfg.cppm"; $ccj = "$b\compile_commands.json"
$anchor = '  std::ifstream in(path);'
if ($verdicts['starter-native'] -ne 'ok') { Verdict crash-cases FAIL 'the starter build failed' }
elseif (-not (Select-String -Quiet -SimpleMatch $anchor $cfgp)) { Verdict crash-cases FAIL "src\cfg.cppm has no line '$anchor' to put the crash before" }
else {
  $clean = Get-Content -Raw $cfgp
  $cmd = (Get-Content $ccj | ConvertFrom-Json | Where-Object { $_.file -like '*main.cpp' }).command -replace ' -o \S+', ' -fsyntax-only' -replace ' -c ', ' '
  $lines = @{ crash = '  if (path.size() > 1) *(volatile int *)nullptr = 1;'; abort = '  if (path.size() > 1) std::abort();'; assert = '  assert(path.size() < 1);' }
  $bad = 0
  foreach ($k in @('crash', 'abort', 'assert')) {
    $src = $clean -replace '#include <vector>', "#include <vector>`n#include <cassert>`n#include <cstdlib>"
    $src = $src.Replace($anchor, $lines[$k] + "`n" + $anchor)
    Set-Content -Path $cfgp -Value $src -NoNewline; (Get-Item $cfgp).LastWriteTime = Get-Date
    cmake --build $b --target gcpp-native *> "$d\crash-$k.native.log"
    $r = & "$PSScriptRoot\hidden.ps1" -CommandLine $cmd -Dir $b -Secs 60 -Log "$d\crash-$k.cc.log" -KillUnder $d
    $msg = (Test-Path "$d\crash-$k.cc.log") -and (Select-String -Quiet -Path "$d\crash-$k.cc.log" -Pattern 'ended with an unhandled exception')
    $ok = ("$r" -match '^exit=1 ') -and $msg
    $rd = & "$PSScriptRoot\hidden.ps1" -CommandLine "`"$pfx\bin\clangd.exe`" --check=src\main.cpp --compile-commands-dir=$(Split-Path -Leaf $b) --check-locations=false" -Dir $sd -Secs 60 -Log "$d\crash-$k.cd.log" -KillUnder $d
    $okd = -not ("$rd" -match 'HANG')
    "crash-case $k compiler: $r, message=$msg; clangd: $rd"
    if (-not ($ok -and $okd)) { $bad++; Get-Content "$d\crash-$k.cc.log" -ErrorAction SilentlyContinue | Select-String -NotMatch '^0x|^\d+\.\s' | Select-Object -First 4 | ForEach-Object Line }
  }
  Set-Content -Path $cfgp -Value $clean -NoNewline; (Get-Item $cfgp).LastWriteTime = Get-Date
  cmake --build $b --target gcpp-native *> "$d\crash-restore.log"
  if ($bad -eq 0) { Verdict crash-cases ok } else { Verdict crash-cases FAIL "$bad of 3" }
}
Lap 'native crash cases' $sw

"== starter-native with the static MSVC runtime (CMAKE_MSVC_RUNTIME_LIBRARY MultiThreaded /MT and MultiThreadedDebug /MTd): configure, build, run"
$sw = [Diagnostics.Stopwatch]::StartNew()
if ($Quick) { Verdict starter-native-MT skipped '-Quick (CI runs it)' }
foreach ($rt in @(if ($Quick) { } else { 'MultiThreaded', 'MultiThreadedDebug' })) {
  $bm = "$sd\out-$rt"
  Push-Location $sd
  cmake --preset default -B $bm "-DGCPP_ROOT=$pfx" "-DCMAKE_MSVC_RUNTIME_LIBRARY=$rt" *> "$bm.configure.log"; $c = $LASTEXITCODE
  cmake --build $bm *> "$bm.build.log"; $bl = $LASTEXITCODE
  Pop-Location
  $r, $out = Run-App $bm
  "starter-native/$rt configure=$c build=$bl run=$r output=[$(Short $out 160)]"
  if ($bl -ne 0) { Get-Content "$bm.build.log" | Select-String 'error' | Select-Object -First 4 | ForEach-Object Line }
  if ($c -eq 0 -and $bl -eq 0 -and $r -eq '0') { Verdict "starter-native-$rt" ok } else { Verdict "starter-native-$rt" FAIL }
}
Lap 'starter-native /MT /MTd' $sw

"== libclang embedding (GAP-NATIVE-HOST-EMBEDDED): host.exe, no clang executable, loads the package's libclang.dll and parses a file whose native call asks the compiler; passes on 'diagnostics: 0'"
$sw = [Diagnostics.Stopwatch]::StartNew()
if (-not (Test-Path "$pfx\bin\libclang.dll")) { Verdict libclang-embed FAIL 'no bin\libclang.dll in the package' } else {
  $lo = & pwsh -NoProfile -File "$PSScriptRoot\libclang-embed\run.ps1" $pfx "$d\libclang-embed" 2>&1; $lr = $LASTEXITCODE
  $lo | Select-Object -Last 6
  if ($lr -eq 0 -and ($lo -match '^diagnostics: 0$')) { Verdict libclang-embed ok } else { Verdict libclang-embed FAIL "rc=$lr" }
}
Lap libclang-embed $sw

"== package upgrade: starter-native built with the older package, this package copied over it at the same path, then cmake --build the unchanged build must rebuild and run"
$sw = [Diagnostics.Stopwatch]::StartNew()
if (-not $Old) { Verdict upgrade skipped 'no -Old package' }
elseif (-not (Get-ChildItem $Old -Recurse -Filter gcppCompiler.cmake -ErrorAction SilentlyContinue | Select-Object -First 1)) {
  Verdict upgrade skipped 'the older package predates TOOL-PACKAGE-UPGRADE (t224)'
} else {
  $u = "$d\upg"; $up = "$u\gcpp-clang-win64-ucrt"
  robocopy (Resolve-Path $Old).Path $up /MIR /NFL /NDL /NJH /NJS /NP | Out-Null
  robocopy $Starter "$u\starter-native" /MIR /XD build build-release build-mingw out-* /NFL /NDL /NJH /NJS /NP | Out-Null
  $us = "$u\starter-native"; $ub = "$us\out-default"
  Push-Location $us
  cmake --preset default -B $ub "-DGCPP_ROOT=$up" *> "$ub.configure.log"; $c = $LASTEXITCODE
  cmake --build $ub *> "$ub.build1.log"; $b1 = $LASTEXITCODE
  robocopy $pfx $up /MIR /NFL /NDL /NJH /NJS /NP | Out-Null; $rc = $LASTEXITCODE
  cmake --build $ub *> "$ub.build2.log"; $b2 = $LASTEXITCODE
  Pop-Location
  $rebuilt = -not (Select-String -Quiet 'no work to do' "$ub.build2.log")
  $r, $out = Run-App $ub
  "upgrade old-build configure=$c build=$b1 install-over=$rc rebuild=$b2 rebuilt=$rebuilt run=$r output=[$(Short $out 120)]"
  if ($b2 -ne 0) { Get-Content "$ub.build2.log" | Select-String 'error' | Select-Object -First 4 | ForEach-Object Line }
  if ($c -eq 0 -and $b1 -eq 0 -and $rc -lt 8 -and $b2 -eq 0 -and $rebuilt -and $r -eq '0') { Verdict upgrade ok } else { Verdict upgrade FAIL }
}
Lap 'package upgrade' $sw
Lap 'TOTAL' $T

$fails = @($verdicts.Keys | Where-Object { $verdicts[$_] -eq 'FAIL' })
$oks = @($verdicts.Keys | Where-Object { $verdicts[$_] -eq 'ok' }).Count
$skips = @($verdicts.Keys | Where-Object { $verdicts[$_] -eq 'skipped' })
"SMOKE-PKG $oks ok, $($fails.Count) FAIL$(if ($fails) { ' (' + ($fails -join ', ') + ')' }), $($skips.Count) skipped$(if ($skips) { ' (' + ($skips -join ', ') + ')' })"
exit [int]($fails.Count -gt 0)
