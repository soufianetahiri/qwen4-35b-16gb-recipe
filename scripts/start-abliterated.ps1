# Launcher for huihui-ai/Huihui-Qwen4-35B-A3B-abliterated-GGUF (unsloth/UD-Q4_K_M).
# Same engine, flags and drafter as the base model; only the weights and the pack differ.
#
#   powershell -File scripts\start-abliterated.ps1 -Strata C:\src\Strata -Detached
#   powershell -File scripts\start-abliterated.ps1 -Strata C:\src\Strata -Config engine-256k.json -Detached
#
# -Prepare fetches the two shards and builds the trunk view and the pack first (35.2 GB
# download, 21.5 GB trunk view); without it they must already be there.
param(
    [string]$Strata = $env:STRATA_HOME,
    [string]$Config,
    [switch]$Detached,
    [int]$Port = 0,
    [int]$WaitSeconds = 600,
    [string]$Python,
    [ValidateSet("mtp", "dflash2")]
    [string]$Drafter = "mtp",
    [switch]$Prepare
)
$ErrorActionPreference = "Stop"
$model = "huihui-abliterated"

if ($Prepare) {
    & (Join-Path $PSScriptRoot "00-fetch.ps1") -Model $model
    $prep = @{ Model = $model; Strata = $Strata }
    if ($Python) { $prep.Python = $Python }
    & (Join-Path $PSScriptRoot "10-prepare.ps1") @prep
}

$serve = @{ Model = $model; Strata = $Strata; Drafter = $Drafter; Port = $Port; WaitSeconds = $WaitSeconds; Detached = $Detached }
if ($Config) { $serve.Config = $Config }
if ($Python) { $serve.Python = $Python }
& (Join-Path $PSScriptRoot "20-serve.ps1") @serve
