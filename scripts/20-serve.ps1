# Serve the recipe on 127.0.0.1:8092.
# Foreground by default (Ctrl-C stops it); -Detached starts hidden and waits for /health.
#
# -Strata points at the Strata checkout: the server (terminal\serve) ships with the
# repository, not with the engine release archive.
# -Config picks the template in configs\ (engine-256k.json = 256K); default: by -Drafter.
param(
    [string]$Strata = $env:STRATA_HOME,
    [string]$Config,
    [switch]$Detached,
    [int]$Port = 0,
    [int]$WaitSeconds = 600,
    [string]$Python,
    # mtp (default, release engine) or dflash2 (faster, needs the source engine + the pack)
    [ValidateSet("mtp", "dflash2")]
    [string]$Drafter = "mtp"
)
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
if (-not $Python) {
    # the recipe's own environment when there is one (see the README), else the python on PATH
    $venvPython = Join-Path $root ".venv\Scripts\python.exe"
    if (Test-Path $venvPython) { $Python = $venvPython } else { $Python = "python" }
}
# -Config picks the template under configs\ (engine-256k.json for the 256K MTP arm);
# without it the drafter decides.
if (-not $Config) { $Config = if ($Drafter -eq "dflash2") { "engine-dflash2.json" } else { "engine.json" } }
$template = Join-Path $root "configs\$Config"
if (-not (Test-Path $template)) { throw "no such config: $template" }
$config = if ($Drafter -eq "dflash2") { Join-Path $root "configs\engine-dflash2.local.json" } else { Join-Path $root "configs\engine.local.json" }
New-Item -ItemType Directory -Force (Join-Path $root "logs") | Out-Null

if (-not $Strata) { throw "pass -Strata <path to the Strata checkout> (or set STRATA_HOME)" }
$terminal = Join-Path $Strata "terminal"
if (-not (Test-Path (Join-Path $terminal "serve\server.py"))) { throw "no serve\server.py under $terminal - is -Strata a Strata v0.2.26 checkout?" }

# Fill the absolute paths. The template's own separators are already JSON-escaped (\\),
# so the root's must be too: one backslash becomes two. Written without a BOM.
$json = (Get-Content $template -Raw).Replace("<ROOT>", $root.Replace('\', '\\'))
[IO.File]::WriteAllText($config, $json, (New-Object Text.UTF8Encoding($false)))
$cfg = $json | ConvertFrom-Json
if ($Port -le 0) { $Port = [int]$cfg.port }

if (-not (Test-Path $cfg.exe)) { throw "missing engine: $($cfg.exe) - run scripts\00-fetch.ps1" }
$required = @("--pack", "--native", "--native-dense-gguf", "--ple-gguf", "--expert-profile")
if ($Drafter -eq "mtp") { $required += "--mtp" }
foreach ($a in $required) {
    $i = [array]::IndexOf($cfg.args, $a)
    if ($i -ge 0 -and -not (Test-Path $cfg.args[$i + 1])) { throw "missing $a target: $($cfg.args[$i + 1]) - run scripts\00-fetch.ps1, then scripts\10-prepare.ps1" }
}
if ($Drafter -eq "dflash2") {
    $pack = $cfg.dflash2.pack
    if (-not $pack -or -not (Test-Path $pack)) { throw "missing DFlash2 pack: $pack - run scripts\05-fetch-dflash2.ps1 -Strata $Strata" }
    # The released engine validates the pack against the Flash-Next draft geometry and
    # refuses this one; a source build advertises --draft-tap.
    $help = & $cfg.exe --help 2>&1 | Out-String
    if ($help -notmatch "--draft-tap") { throw "this engine has no Qwen4 DFlash2 support (no --draft-tap in --help): run scripts\15-build-engine-dflash2.ps1 -Strata $Strata, then retry" }
}
$packDir = $cfg.args[[array]::IndexOf($cfg.args, "--pack") + 1]
if (-not (Test-Path (Join-Path $packDir "native_experts.txt"))) { throw "the pack in $packDir is not finished (no native_experts.txt) - run scripts\10-prepare.ps1" }
if (-not (Test-Path (Join-Path $cfg.tokenizer "vocab.json"))) { throw "missing tokenizer: $($cfg.tokenizer) - run scripts\10-prepare.ps1" }

$serveArgs = @("-m", "serve.server", "--engine", "strata", "--config", $config, "--host", $cfg.host, "--port", "$Port")

if ($Detached) {
    $out = Join-Path $root "logs\serve.out.log"
    # Start-Process joins the list with spaces: quote what contains one
    $quoted = $serveArgs | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } }
    $proc = Start-Process -FilePath $Python -ArgumentList $quoted -WorkingDirectory $terminal `
        -RedirectStandardOutput $out -RedirectStandardError "$out.err" -WindowStyle Hidden -PassThru
    $deadline = (Get-Date).AddSeconds($WaitSeconds)
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Seconds 2
        if ($proc.HasExited) { throw "the server exited (code $($proc.ExitCode)); see $out.err" }
        try {
            $h = Invoke-RestMethod -Uri "http://$($cfg.host):$Port/health" -TimeoutSec 3
            if ($h.loaded) { "ready: $($h.model) on $($cfg.host):$Port (context $($h.max_context), drafter $Drafter)"; return }
        } catch { }
    }
    throw "engine did not answer /health within $WaitSeconds s (still running, pid $($proc.Id)); see $out"
}

Push-Location $terminal
try {
    & $Python @serveArgs
    if ($LASTEXITCODE -ne 0) { throw "the server exited with code $LASTEXITCODE" }
} finally { Pop-Location }
