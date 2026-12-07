# Serve the recipe on 127.0.0.1:8092.
# Foreground by default (Ctrl-C stops it); -Detached starts hidden and waits for /health.
#
# -Strata points at the Strata checkout: the server (terminal\serve) ships with the
# repository, not with the engine release archive.
param(
    [string]$Strata = $env:STRATA_HOME,
    [switch]$Detached,
    [int]$Port = 0,
    [int]$WaitSeconds = 600,
    [string]$Python
)
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
if (-not $Python) {
    # the recipe's own environment when there is one (see the README), else the python on PATH
    $venvPython = Join-Path $root ".venv\Scripts\python.exe"
    if (Test-Path $venvPython) { $Python = $venvPython } else { $Python = "python" }
}
$template = Join-Path $root "configs\engine.json"
$config = Join-Path $root "configs\engine.local.json"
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
foreach ($a in @("--pack", "--native", "--native-dense-gguf", "--ple-gguf", "--expert-profile", "--mtp")) {
    $i = [array]::IndexOf($cfg.args, $a)
    if ($i -ge 0 -and -not (Test-Path $cfg.args[$i + 1])) { throw "missing $a target: $($cfg.args[$i + 1]) - run scripts\00-fetch.ps1, then scripts\10-prepare.ps1" }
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
            if ($h.loaded) { "ready: $($h.model) on $($cfg.host):$Port (context $($h.max_context))"; return }
        } catch { }
    }
    throw "engine did not answer /health within $WaitSeconds s (still running, pid $($proc.Id)); see $out"
}

Push-Location $terminal
try {
    & $Python @serveArgs
    if ($LASTEXITCODE -ne 0) { throw "the server exited with code $LASTEXITCODE" }
} finally { Pop-Location }
