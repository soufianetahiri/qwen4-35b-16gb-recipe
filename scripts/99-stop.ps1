# Stop the engine this recipe started (serve.server + strata.exe).
$ErrorActionPreference = "SilentlyContinue"
$root = Split-Path -Parent $PSScriptRoot
$exe = Join-Path $root "engine\strata.exe"

$strata = Get-Process strata -ErrorAction SilentlyContinue |
    Where-Object { $_.Path -eq $exe }
$serve = Get-CimInstance Win32_Process -Filter "Name='python.exe'" |
    Where-Object { $_.CommandLine -like "*serve.server*engine*.local.json*" }

foreach ($p in $serve) { "stop serve $($p.ProcessId)"; Stop-Process -Id $p.ProcessId -Force }
foreach ($p in $strata) { "stop engine $($p.Id)"; Stop-Process -Id $p.Id -Force }

if (-not $serve -and -not $strata) { "nothing to stop" } else { "stopped" }
