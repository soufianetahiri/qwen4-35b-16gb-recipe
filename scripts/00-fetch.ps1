# Fetch the engine release, the two model shards and the MTP sidecar.
# Everything lands under this repository, so the layout matches the README.
# Downloads go to <name>.part and are renamed when complete, so a rerun resumes.
param(
    [string]$EngineTag = "v0.2.37",
    [string]$EngineFile = "strata-q4-lite-0.1.89-windows-x86_64-cuda-cuda13.tar.gz",
    # replace an engine of another version; the old one is kept as engine-<its version>
    [switch]$UpdateEngine,
    [string]$Quant = "UD-Q4_K_M",
    # which weights: see scripts\models.ps1 (unsloth = the base model, huihui-abliterated)
    [string]$Model = "unsloth"
)
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot "models.ps1")
$m = Get-RecipeModel $Model $Quant
$models = Join-Path $root "models\$($m.Dir)"
$mtpDir = Join-Path $root "models\$($m.MtpDir)"
$engine = Join-Path $root "engine"
New-Item -ItemType Directory -Force $models, $mtpDir, $engine | Out-Null

# Prefer the Windows builds: Git's GNU tar reads "C:\..." as a remote host, and a curl
# with its own CA bundle fails behind a TLS-inspecting proxy.
function Find-Tool($name) {
    $sys = Join-Path $env:SystemRoot "System32\$name"
    if (Test-Path $sys) { return $sys }
    return (Get-Command $name -ErrorAction Stop).Source
}
$curl = Find-Tool "curl.exe"
$tar = Find-Tool "tar.exe"

# Resumable download through .NET, which validates against the Windows certificate store.
function Get-FileNet($url, $part) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $have = 0L
    if (Test-Path $part) { $have = (Get-Item $part).Length }
    $req = [Net.HttpWebRequest]::Create($url)
    $req.UserAgent = "curl/8"
    $req.ReadWriteTimeout = 120000
    if ($have -gt 0) { $req.AddRange($have) }
    try { $resp = $req.GetResponse() }
    catch [Net.WebException] {
        # 416 on a resume: the .part already holds the whole file
        if ($have -gt 0 -and $_.Exception.Response -and [int]$_.Exception.Response.StatusCode -eq 416) { return }
        throw
    }
    try {
        $append = ($have -gt 0 -and [int]$resp.StatusCode -eq 206)
        if (-not $append) { $have = 0L }
        $total = $have + $resp.ContentLength
        $mode = [IO.FileMode]::Create
        if ($append) { $mode = [IO.FileMode]::Append }
        $in = $resp.GetResponseStream()
        $fs = New-Object IO.FileStream($part, $mode, [IO.FileAccess]::Write)
        try {
            $buf = New-Object byte[] (4MB)
            $done = $have
            $next = [DateTime]::UtcNow
            while (($n = $in.Read($buf, 0, $buf.Length)) -gt 0) {
                $fs.Write($buf, 0, $n)
                $done += $n
                if ([DateTime]::UtcNow -ge $next) {
                    Write-Host ("`r  {0:N0} / {1:N0} MiB" -f ($done / 1MB), ($total / 1MB)) -NoNewline
                    $next = [DateTime]::UtcNow.AddSeconds(2)
                }
            }
            Write-Host ""
        } finally { $fs.Dispose(); $in.Dispose() }
        if ($resp.ContentLength -gt 0 -and $done -ne $total) { throw "short download: $done of $total bytes" }
    } finally { $resp.Dispose() }
}

function Get-File($url, $out) {
    $name = Split-Path -Leaf $out
    if (Test-Path $out) { "have  $name"; return }
    "fetch $name"
    $part = "$out.part"
    # --fail: an HTTP error must not be saved as the file. -C -: resume a partial download.
    & $curl --fail -L -C - --retry 3 --retry-delay 3 -o $part $url
    $rc = $LASTEXITCODE
    if ($rc -in 35, 60, 77) {
        "  curl could not verify the TLS chain (exit $rc); retrying through .NET"
        # a long transfer can drop mid-stream: resume from the .part, give up only when
        # several attempts in a row add nothing
        $stalled = 0
        while ($true) {
            $before = 0L
            if (Test-Path $part) { $before = (Get-Item $part).Length }
            try { Get-FileNet $url $part; break }
            catch {
                $after = 0L
                if (Test-Path $part) { $after = (Get-Item $part).Length }
                if ($after -gt $before) { $stalled = 0 } else { $stalled++ }
                if ($stalled -ge 5) { throw }
                Write-Host ""
                "  connection lost at $([int]($after / 1MB)) MiB ($($_.Exception.Message)); resuming"
                Start-Sleep -Seconds 5
            }
        }
    } elseif ($rc -ne 0) {
        throw "download failed (curl exit $rc): $url"
    }
    # a scanner may hold a freshly written file for a moment
    for ($i = 0; ; $i++) {
        try { Move-Item -Force $part $out; break }
        catch { if ($i -ge 30) { throw }; Start-Sleep -Seconds 10 }
    }
}

# 1. engine (extract into engine/)
$exe = Join-Path $engine "strata.exe"
$want = if ($EngineFile -match '-(\d+\.\d+\.\d+)-') { $Matches[1] } else { "" }
$have = ""
$buildJson = Join-Path $engine "BUILD.json"
if (Test-Path $buildJson) { $have = [string](Get-Content $buildJson -Raw | ConvertFrom-Json).version }
if ((Test-Path $exe) -and $want -and $have -ne $want) {
    $haveName = if ($have) { $have } else { "unknown" }
    if ($UpdateEngine) {
        if (Get-Process strata -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $exe }) { throw "the engine is running: scripts\99-stop.ps1 first" }
        $old = Join-Path $root "engine-$haveName"
        if (Test-Path $old) { throw "$old already exists: move it away, then retry" }
        Move-Item $engine $old
        New-Item -ItemType Directory -Force $engine | Out-Null
        "kept  engine $haveName as $old"
    } else {
        "note  engine\ is $haveName, this recipe now fetches $want: rerun with -UpdateEngine to replace it"
    }
}
if (-not (Test-Path $exe)) {
    $archive = Join-Path $root $EngineFile
    Get-File "https://github.com/Niko1221/Strata/releases/download/$EngineTag/$EngineFile" $archive
    & $tar -xzf $archive -C $engine
    if ($LASTEXITCODE -ne 0) { throw "could not extract $archive (tar exit $LASTEXITCODE)" }
    if (-not (Test-Path $exe)) {
        # the archive may wrap everything in one top-level folder: lift it into engine/
        $found = Get-ChildItem $engine -Recurse -Filter "strata.exe" | Select-Object -First 1
        if (-not $found) { throw "strata.exe is not in $EngineFile" }
        Get-ChildItem $found.DirectoryName -Force | Move-Item -Destination $engine -Force
    }
    Remove-Item $archive -Force
} else {
    "have  strata.exe $have"
}

# 2. model shards
$base = $m.Base
Get-File "$base/$Quant/Qwen4-35B-A3B-$Quant-00001-of-00002.gguf" (Join-Path $models "Qwen4-35B-A3B-$Quant-00001-of-00002.gguf")
Get-File "$base/$Quant/Qwen4-35B-A3B-$Quant-00002-of-00002.gguf" (Join-Path $models "Qwen4-35B-A3B-$Quant-00002-of-00002.gguf")

# 3. MTP sidecar (Q8_0, ~1.9 GB): the README's measurements use this one. It is published
#    with the base model only, so every model shares the copy in the base model's folder.
Get-File "$($m.MtpBase)/MTP/mtp-Qwen4-35B-A3B-Q8_0.gguf" (Join-Path $mtpDir "mtp-Qwen4-35B-A3B-Q8_0.gguf")

$next = "scripts\10-prepare.ps1 -Strata <path to the Strata checkout>"
if ($Model -ne "unsloth") { $next += " -Model $Model" }
"done. next: $next"
