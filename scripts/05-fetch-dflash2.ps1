# Fetch and pack the RadixArk Qwen4 DFlash2 drafter (opt-in, faster than MTP).
#
#   scripts\05-fetch-dflash2.ps1 -Strata <path to a Strata checkout>
#
# Writes models\dflash2-qwen4\qwen4-dflash2.q4_0.pack (about 223 MB). The 790 MB
# safetensors checkpoint and its config.json are kept next to it after packing.
# The packer is terminal\tools\dflash2_pack.py from the Strata checkout and needs
# numpy only (no torch, no safetensors package).
param(
    [string]$Strata = $env:STRATA_HOME,
    [string]$Python,
    [string]$Revision = "main"
)
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$dir = Join-Path $root "models\dflash2-qwen4"
$st = Join-Path $dir "model.safetensors"
$cfg = Join-Path $dir "config.json"
$pack = Join-Path $dir "qwen4-dflash2.q4_0.pack"

if (-not $Python) {
    $venvPython = Join-Path $root ".venv\Scripts\python.exe"
    if (Test-Path $venvPython) { $Python = $venvPython } else { $Python = "python" }
}
if (-not $Strata) { throw "pass -Strata <path to the Strata checkout> (or set STRATA_HOME)" }
$packer = Join-Path $Strata "terminal\tools\dflash2_pack.py"
if (-not (Test-Path $packer)) { throw "missing $packer - use a Strata checkout with the DFlash2 packer (0.2.27 or newer)" }

New-Item -ItemType Directory -Force $dir | Out-Null
$base = "https://huggingface.co/RadixArk/Qwen4-35B-A3B-Dflash2/resolve/$Revision"

foreach ($f in @(@{ url = "$base/model.safetensors"; path = $st }, @{ url = "$base/config.json"; path = $cfg })) {
    if (Test-Path $f.path) { Write-Host "have $([IO.Path]::GetFileName($f.path))"; continue }
    Write-Host "downloading $([IO.Path]::GetFileName($f.path)) ..."
    curl.exe -L --fail $f.url -o "$($f.path).part"
    if ($LASTEXITCODE -ne 0) { throw "download failed: $($f.url)" }
    Move-Item -Force "$($f.path).part" $f.path
}

# The safetensors file is 790 MB and the packer reads it with numpy.
& $Python -c "import numpy" 2>$null
if ($LASTEXITCODE -ne 0) { throw "$Python has no numpy. In $root run: python -m venv .venv ; .venv\Scripts\python -m pip install numpy" }

Write-Host "packing (a few minutes, ~800 MB read) ..."
& $Python $packer $st $cfg $pack --q4_0 --q4_0-selector
if ($LASTEXITCODE -ne 0 -or -not (Test-Path $pack)) { throw "packing failed" }
Get-Item $pack | Select-Object FullName, Length
Write-Host "next: scripts\15-build-engine-dflash2.ps1 -Strata <checkout>   (the released engine refuses this pack)"
Write-Host "then: scripts\20-serve.ps1 -Strata <checkout> -Drafter dflash2"
