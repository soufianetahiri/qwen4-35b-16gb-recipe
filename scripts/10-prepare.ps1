# Turn the published GGUF into what the engine reads:
#   trunk40.gguf  (40 trunk layers, merged tensors split)
#   packs/...     (iq_pack.py --compat-bf16; also writes packs/.../tokenizer)
#   expert-profile-40x256.bin
#   mtp/rt/       (mtp_qwen4_rt.py: dense.bin + experts.bin)
#
# -Strata points at the Strata checkout (the tools and the server ship with the engine's
# repository, not with the release archive). Clone:
#   git clone --depth 1 --branch v0.2.37 https://github.com/Niko1221/Strata C:\src\Strata
# -StrataTools (the checkout's terminal\tools) is still accepted.
# -Python defaults to the recipe's .venv\Scripts\python.exe when it exists.
param(
    [string]$Strata = $env:STRATA_HOME,
    [string]$StrataTools,
    [string]$Quant = "UD-Q4_K_M",
    [string]$Python,
    # which weights: see scripts\models.ps1 (unsloth = the base model, huihui-abliterated)
    [string]$Model = "unsloth"
)
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
if (-not $Python) {
    # the recipe's own environment when there is one (see the README), else the python on PATH
    $venvPython = Join-Path $root ".venv\Scripts\python.exe"
    if (Test-Path $venvPython) { $Python = $venvPython } else { $Python = "python" }
}
. (Join-Path $PSScriptRoot "models.ps1")
$m = Get-RecipeModel $Model $Quant
$models = Join-Path $root "models\$($m.Dir)"
$pack = Join-Path $root "packs\$($m.Pack)"
$data = Join-Path $root "data"
$trunk = Join-Path $models "trunk40.gguf"
$shard1 = Join-Path $models "Qwen4-35B-A3B-$Quant-00001-of-00002.gguf"
$shard2 = Join-Path $models "Qwen4-35B-A3B-$Quant-00002-of-00002.gguf"
$mtpDir = Join-Path $root "models\$($m.MtpDir)"
$mtp = Join-Path $mtpDir "mtp-Qwen4-35B-A3B-Q8_0.gguf"

if (-not $StrataTools) {
    if (-not $Strata) { throw "pass -Strata <path to the Strata checkout> (or set STRATA_HOME)" }
    $StrataTools = Join-Path $Strata "terminal\tools"
}
foreach ($t in @("qwen4_split_gguf.py", "iq_pack.py", "mtp_qwen4_rt.py")) {
    if (-not (Test-Path (Join-Path $StrataTools $t))) { throw "missing $t in $StrataTools - is that a Strata v0.2.37 checkout's terminal\tools?" }
}
$fetch = "scripts\00-fetch.ps1"
if ($Model -ne "unsloth") { $fetch += " -Model $Model" }
foreach ($p in @($shard1, $shard2, $mtp)) { if (-not (Test-Path $p)) { throw "missing $p - run $fetch" } }
& $Python -c "import numpy, regex, jinja2"
if ($LASTEXITCODE -ne 0) {
    throw "$Python is missing packages the Strata tools need. In $root run: python -m venv .venv ; .venv\Scripts\python -m pip install -r <Strata>\terminal\requirements.txt"
}
New-Item -ItemType Directory -Force $data, (Split-Path -Parent $pack) | Out-Null

# 1. 40-layer trunk view. Written under a temporary name: an interrupted run must not
#    leave a half-written trunk40.gguf that the next run would take as finished.
if (-not (Test-Path $trunk)) {
    $tmpTrunk = Join-Path $models "trunk40.partial.gguf"
    & $Python (Join-Path $StrataTools "qwen4_split_gguf.py") --gguf $shard1 --out $tmpTrunk
    if ($LASTEXITCODE -ne 0) { throw "qwen4_split_gguf failed" }
    Move-Item -Force $tmpTrunk $trunk
}

# 2. pack (native experts, compat-bf16 for the small projections). native_experts.txt is
#    iq_pack's completion marker (written last, after index.txt and the tokenizer): without
#    it the engine takes the folder for a Q2_0 pack and refuses to start.
if (-not (Test-Path (Join-Path $pack "native_experts.txt"))) {
    & $Python (Join-Path $StrataTools "iq_pack.py") --gguf $trunk --out $pack --compat-bf16
    if ($LASTEXITCODE -ne 0) { throw "iq_pack failed" }
}
# a pack from an older iq_pack may have no tokenizer: export it on its own
if (-not (Test-Path (Join-Path $pack "tokenizer\vocab.json"))) {
    & $Python (Join-Path $StrataTools "strata_tokenizer.py") --gguf $trunk --out $pack
    if ($LASTEXITCODE -ne 0) { throw "strata_tokenizer failed" }
}
if (-not (Test-Path (Join-Path $pack "tokenizer\vocab.json"))) { throw "no tokenizer was written in $pack\tokenizer" }

# 3. neutral 40x256 expert profile (STRP v1)
$profilePath = Join-Path $data "expert-profile-40x256.bin"
if (-not (Test-Path $profilePath)) {
    $writer = Join-Path $StrataTools "qwen4_neutral_profile.py"
    if (-not (Test-Path $writer)) {
        # checkout without the tool: same bytes, written here
        $py = @'
import struct
import sys
L, E = 40, 256
ranked = [(l, e) for e in range(E) for l in range(L)]
table = [[-1] * E for _ in range(L)]
for slot, (l, e) in enumerate(ranked):
    table[l][e] = slot
with open(sys.argv[1], "wb") as f:
    f.write(b"STRP" + struct.pack("<5I", 1, L, E, len(ranked), len(ranked)))
    for l, e in ranked:
        f.write(struct.pack("<HH", l, e))
    for l in range(L):
        f.write(struct.pack("<%di" % E, *table[l]))
'@
        $writer = Join-Path $env:TEMP "write_profile_40x256.py"
        [IO.File]::WriteAllText($writer, $py, (New-Object Text.UTF8Encoding($false)))
    }
    & $Python $writer $profilePath
    if ($LASTEXITCODE -ne 0) { throw "profile write failed" }
}

# 4. MTP runtime (dense.bin + experts.bin) from the Q8_0 sidecar (shared by every model)
$rt = Join-Path $mtpDir "rt"
if (-not (Test-Path (Join-Path $rt "experts.bin"))) {
    & $Python (Join-Path $StrataTools "mtp_qwen4_rt.py") --gguf $mtp --out $rt
    if ($LASTEXITCODE -ne 0) { throw "mtp_qwen4_rt failed" }
}

$next = "scripts\20-serve.ps1 -Strata <path to the Strata checkout>"
if ($Model -ne "unsloth") { $next += " -Model $Model" }
"ready. next: $next"
