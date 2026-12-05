# Fetch the engine release, the two model shards and the MTP sidecar.
# Everything lands under this repository, so the layout matches the README.
param(
    [string]$EngineTag = "v0.2.26",
    [string]$EngineFile = "strata-q4-lite-0.1.74-windows-x86_64-cuda-cuda13.tar.gz",
    [string]$Quant = "UD-Q4_K_M"
)
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$models = Join-Path $root "models\qwen4-35b-a3b-$Quant"
$engine = Join-Path $root "engine"
New-Item -ItemType Directory -Force $models, (Join-Path $models "mtp"), $engine | Out-Null

function Get-File($url, $out) {
    if (Test-Path $out) { "have  $(Split-Path -Leaf $out)"; return }
    "fetch $(Split-Path -Leaf $out)"
    curl.exe -L --retry 3 --retry-delay 3 -o $out $url
    if ($LASTEXITCODE -ne 0) { throw "download failed: $url" }
}

# 1. engine (extract into engine/)
$tar = Join-Path $root $EngineFile
Get-File "https://github.com/Niko1221/Strata/releases/download/$EngineTag/$EngineFile" $tar
if (-not (Test-Path (Join-Path $engine "strata.exe"))) {
    tar.exe -xzf $tar -C $engine
}
Remove-Item $tar -Force -ErrorAction SilentlyContinue

# 2. model shards
$base = "https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF/resolve/main"
Get-File "$base/$Quant/Qwen4-35B-A3B-$Quant-00001-of-00002.gguf" (Join-Path $models "Qwen4-35B-A3B-$Quant-00001-of-00002.gguf")
Get-File "$base/$Quant/Qwen4-35B-A3B-$Quant-00002-of-00002.gguf" (Join-Path $models "Qwen4-35B-A3B-$Quant-00002-of-00002.gguf")

# 3. MTP sidecar (Q8_0, ~1.9 GB): the measurements above use this one
Get-File "$base/MTP/mtp-Qwen4-35B-A3B-Q8_0.gguf" (Join-Path $models "mtp\mtp-Qwen4-35B-A3B-Q8_0.gguf")

"done. next: scripts\10-prepare.ps1 -StrataTools <path to Strata terminal/tools>"
