# Build a DFlash2-capable Strata engine (q4_lite geometry) from a source checkout.
#
#   scripts\15-build-engine-dflash2.ps1 -Strata <path to a Strata checkout>
#
# The 0.1.74 release validates every DFlash2 pack against the Flash-Next draft
# geometry and refuses the Qwen4 pack ("the pack's shape is not the Flash-Next
# drafter this engine was written for"). The current source reads the geometry from
# the pack instead, so a source build is what runs the Qwen4 drafter.
#
# The result replaces engine\strata.exe; the previous binary is kept as
# engine\strata-before-dflash2.exe. Needs Visual Studio 2022 C++ tools, the CUDA
# toolkit (13.x) and CMake on PATH (a Developer PowerShell is fine too).
param(
    [string]$Strata = $env:STRATA_HOME,
    [string]$Arch = "120",
    [int]$Jobs = 12
)
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$engine = Join-Path $root "engine"

if (-not $Strata) { throw "pass -Strata <path to the Strata checkout> (or set STRATA_HOME)" }
if (-not (Test-Path (Join-Path $Strata "engine\CMakeLists.txt"))) { throw "$Strata does not look like a Strata source checkout (engine\CMakeLists.txt missing)" }

$build = Join-Path $Strata "build-q4lite"
Write-Host "configuring $build (q4_lite, CUDA sm_$Arch) ..."
cmake -S (Join-Path $Strata "engine") -B $build -G "Visual Studio 17 2022" -A x64 `
    -DCMAKE_BUILD_TYPE=Release -DSTRATA_ENABLE_CUDA=ON -DSTRATA_NATIVE_EXPERTS=ON `
    -DSTRATA_NO_KV_FP8=ON -DSTRATA_GEOMETRY=q4_lite -DSTRATA_BUILD_TESTS=OFF `
    -DCMAKE_CUDA_ARCHITECTURES=$Arch
if ($LASTEXITCODE -ne 0) { throw "cmake configure failed" }

Write-Host "building (about 5 minutes) ..."
cmake --build $build --target strata --config Release -j $Jobs
if ($LASTEXITCODE -ne 0) { throw "engine build failed" }

$built = Join-Path $build "Release\strata.exe"
if (-not (Test-Path $built)) { throw "build finished without $built" }

New-Item -ItemType Directory -Force $engine | Out-Null
$target = Join-Path $engine "strata.exe"
if (Test-Path $target) {
    $backup = Join-Path $engine "strata-before-dflash2.exe"
    if (-not (Test-Path $backup)) { Copy-Item $target $backup }
}
Copy-Item -Force $built $target
& $target --help 2>&1 | Select-String -Pattern "draft-tap" | Select-Object -First 1
"engine: $target ($([math]::Round((Get-Item $target).Length / 1MB, 1)) MB)"
"next: scripts\05-fetch-dflash2.ps1 -Strata $Strata ; scripts\20-serve.ps1 -Strata $Strata -Drafter dflash2"
