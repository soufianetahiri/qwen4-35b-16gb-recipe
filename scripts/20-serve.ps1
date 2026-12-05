# Serve the recipe on 127.0.0.1:8092.
# Foreground by default (Ctrl-C stops it); -Detached starts hidden and waits for /health.
param(
    [switch]$Detached,
    [int]$Port = 8092
)
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$template = Join-Path $root "configs\engine.json"
$config = Join-Path $root "configs\engine.local.json"
New-Item -ItemType Directory -Force (Join-Path $root "logs") | Out-Null

# Fill the absolute paths. Forward slashes and single backslashes are both safe in JSON.
$json = (Get-Content $template -Raw).Replace("<ROOT>", ($root -replace '\\', '\\\\'))
Set-Content -Path $config -Value $json -Encoding UTF8
$cfg = $json | ConvertFrom-Json

if (-not (Test-Path $cfg.exe)) { throw "missing engine: $($cfg.exe) - run scripts\00-fetch.ps1" }
foreach ($a in @("--pack", "--native", "--expert-profile", "--mtp")) {
    $i = [array]::IndexOf($cfg.args, $a)
    if ($i -ge 0 -and -not (Test-Path $cfg.args[$i + 1])) { throw "missing $a target: $($cfg.args[$i + 1]) - run scripts\10-prepare.ps1" }
}

$serveArgs = @("-m", "serve.server", "--engine", "strata", "--config", $config, "--host", $cfg.host, "--port", "$Port")

if ($Detached) {
    $out = Join-Path $root "logs\serve.out.log"
    Start-Process -FilePath "python" -ArgumentList $serveArgs -WorkingDirectory $cfg.cwd `
        -RedirectStandardOutput $out -RedirectStandardError "$out.err" -WindowStyle Hidden
    for ($i = 0; $i -lt 90; $i++) {
        Start-Sleep -Seconds 2
        try {
            $h = Invoke-RestMethod -Uri "http://$($cfg.host):$Port/health" -TimeoutSec 3
            if ($h.loaded) { "ready: $($h.model) on $($cfg.host):$Port (context $($h.max_context))"; exit 0 }
        } catch { }
    }
    throw "engine did not answer /health within 180 s; see $out"
}

Push-Location $cfg.cwd
try { python @serveArgs } finally { Pop-Location }
