# Windows smoke step: the compiler embedded through libclang.dll runs a native
# query (GAP-NATIVE-HOST-EMBEDDED, ti/main e8b0c28c5e72). Needs a package that
# ships bin\libclang.dll. Usage: run.ps1 <package dir> <work dir>
param([string]$Pkg, [string]$Work)
$ErrorActionPreference = 'Stop'
New-Item -ItemType Directory -Force $Work | Out-Null
Copy-Item "$PSScriptRoot\gen.cppm","$PSScriptRoot\main.cpp","$PSScriptRoot\host.c" $Work
Set-Location $Work
$clang = "$Pkg\bin\clang.exe"
$F = @('-std=c++26','-freflection','-ftoken-injection','-fdecorators')
& $clang @F --precompile gen.cppm -o gen.pcm; if ($LASTEXITCODE) { exit 1 }
& $clang @F -c gen.pcm -o gen.o; if ($LASTEXITCODE) { exit 1 }
& "$Pkg\bin\clang++.exe" -shared gen.o -o libgen.dll; if ($LASTEXITCODE) { exit 1 }
& $clang host.c -o host.exe; if ($LASTEXITCODE) { exit 1 }
$res = (& $clang -print-resource-dir)
# host.exe has no clang.exe next to it: the compiler builds native code with
# the clang.exe next to libclang.dll.
# (Quoted: PowerShell splits an unquoted -opt=name.ext at the '.'.)
& .\host.exe "$Pkg\bin\libclang.dll" main.cpp -resource-dir $res @F `
  '-fnative-calls=in-process' '-fnative-module-file=gen.pcm' `
  '-fnative-macro-lib=./libgen.dll' "-fnative-cache-path=$Work\cache"
exit $LASTEXITCODE
