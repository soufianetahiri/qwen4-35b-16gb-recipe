# Turn the published GGUF into what the engine reads:
#   trunk40.gguf  (40 trunk layers, merged tensors split)
#   packs/...     (iq_pack.py --compat-bf16)
#   expert-profile-40x256.bin
#   mtp/rt/       (mtp_qwen4_rt.py: dense.bin + experts.bin)
#
# -StrataTools points at the Strata checkout's terminal/tools (the tools ship with the
# engine's repository, not with the release archive). Clone:
#   git clone --depth 1 --branch v0.2.26 https://github.com/Niko1221/Strata C:\src\Strata
param(
    [Parameter(Mandatory = $true)][string]$StrataTools,
    [string]$Quant = "UD-Q4_K_M",
    [string]$Python = "python"
)
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$models = Join-Path $root "models\qwen4-35b-a3b-$Quant"
$pack = Join-Path $root "packs\qwen4-35b-a3b-trunk40"
$data = Join-Path $root "data"
$trunk = Join-Path $models "trunk40.gguf"
$shard1 = Join-Path $models "Qwen4-35B-A3B-$Quant-00001-of-00002.gguf"
$mtp = Join-Path $models "mtp\mtp-Qwen4-35B-A3B-Q8_0.gguf"

foreach ($p in @($shard1, $mtp)) { if (-not (Test-Path $p)) { throw "missing $p - run scripts\00-fetch.ps1" } }
New-Item -ItemType Directory -Force $data, (Split-Path -Parent $pack) | Out-Null

# 1. 40-layer trunk view (idempotent: skip if it already exists)
if (-not (Test-Path $trunk)) {
    & $Python (Join-Path $StrataTools "qwen4_split_gguf.py") --gguf $shard1 --out $trunk
    if ($LASTEXITCODE -ne 0) { throw "qwen4_split_gguf failed" }
}

# 2. pack (native experts, compat-bf16 for the small projections)
if (-not (Test-Path (Join-Path $pack "index.txt"))) {
    & $Python (Join-Path $StrataTools "iq_pack.py") --gguf $trunk --out $pack --compat-bf16
    if ($LASTEXITCODE -ne 0) { throw "iq_pack failed" }
}

# 3. neutral 40x256 expert profile (make_profile.py upstream hard-codes 48x512)
$profile = Join-Path $data "expert-profile-40x256.bin"
if (-not (Test-Path $profile)) {
    & $Python (Join-Path $StrataTools "make_profile.py") --no-base --n-layer 40 --n-expert 256 --out $profile 2>$null
    if ($LASTEXITCODE -ne 0) {
        # older make_profile has no --n-layer: write the STRP v1 ranking directly
        $py = @'
import struct
MAGIC, VERSION = b"STRP", 1
L, E = 40, 256
ranked = [(l, e) for e in range(E) for l in range(L)]
table = [[-1] * E for _ in range(L)]
for slot, (l, e) in enumerate(ranked):
    table[l][e] = slot
import sys
with open(sys.argv[1], "wb") as f:
    f.write(MAGIC + struct.pack("<5I", VERSION, L, E, len(ranked), len(ranked)))
    for l, e in ranked:
        f.write(struct.pack("<HH", l, e))
    for l in range(L):
        f.write(struct.pack("<%di" % E, *table[l]))
'@
        $tmp = Join-Path $env:TEMP "write_profile_40x256.py"
        [IO.File]::WriteAllText($tmp, $py, (New-Object Text.UTF8Encoding($false)))
        & $Python $tmp $profile
        if ($LASTEXITCODE -ne 0) { throw "profile write failed" }
    }
}

# 4. MTP runtime (dense.bin + experts.bin) from the Q8_0 sidecar
$rt = Join-Path $models "mtp\rt"
if (-not (Test-Path (Join-Path $rt "experts.bin"))) {
    & $Python (Join-Path $StrataTools "mtp_qwen4_rt.py") --gguf $mtp --out $rt
    if ($LASTEXITCODE -ne 0) { throw "mtp_qwen4_rt failed" }
}

"ready. next: scripts\20-serve.ps1"
