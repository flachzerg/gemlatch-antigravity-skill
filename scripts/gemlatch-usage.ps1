<#
.SYNOPSIS
Show Antigravity usage (from T3 Code local cache) alongside GemLatch offload stats and live Gemini Web status.
#>
[CmdletBinding()]
param(
    [int]$Port = 3006,
    [int]$CdpPort = 9229,
    [switch]$Json
)

$ErrorActionPreference = 'Stop'

$binDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$gatewayBin = Join-Path $binDir 'gemlatch.exe'
$configDir = Join-Path $env:USERPROFILE '.config\gemlatch'
$usageLogFile = Join-Path $configDir 'usage-log.jsonl'
$flagFile = Join-Path $configDir 'offload-enabled'
$t3SummaryFile = Join-Path $env:USERPROFILE '.t3\userdata\usage-summary-cache-v1.json'

function Format-Tokens([long]$n) {
    if ($n -ge 1000000) { return ('{0:N2}M' -f ($n / 1000000.0)) }
    if ($n -ge 1000) { return ('{0:N1}K' -f ($n / 1000.0)) }
    return "$n"
}

$offloadEnabled = Test-Path -LiteralPath $flagFile

# 1. Antigravity usage from T3 Code cache
$agInfo = [ordered]@{
    available        = $false
    read_at          = $null
    range            = $null
    total_tokens     = 0L
    uncached_input   = 0L
    cached_input     = 0L
    output_tokens    = 0L
    reasoning_tokens = 0L
    records          = 0
    sessions         = 0
    by_model         = @()
    recent_days      = @()
}

if (Test-Path -LiteralPath $t3SummaryFile) {
    try {
        $cache = [IO.File]::ReadAllText($t3SummaryFile, [Text.Encoding]::UTF8) | ConvertFrom-Json
        $bestEntry = $cache.entries | Sort-Object { $_.summary.buckets.Count } -Descending | Select-Object -First 1
        if ($bestEntry -and $bestEntry.summary) {
            $s = $bestEntry.summary
            $agBuckets = @($s.buckets | Where-Object { $_.provider -eq 'antigravity' })
            $agInfo.available = $true
            $agInfo.read_at = $s.readAt
            $agInfo.range = "$($s.sinceDay) ~ $($s.untilDay)"

            $modelMap = @{}
            $dayMap = @{}
            foreach ($b in $agBuckets) {
                $t = $b.totals
                $uncached = [long]$t.uncachedInputTokens
                $cached = [long]$t.cachedInputTokens
                $outTok = [long]$t.outputTokens
                $reas = [long]$t.reasoningTokens
                $sum = $uncached + $cached + $outTok

                $agInfo.uncached_input += $uncached
                $agInfo.cached_input += $cached
                $agInfo.output_tokens += $outTok
                $agInfo.reasoning_tokens += $reas
                $agInfo.total_tokens += $sum
                $agInfo.records += [int]$b.records
                $agInfo.sessions += [int]$b.sessions

                $m = if ($b.model) { $b.model } else { 'unknown' }
                if (-not $modelMap.ContainsKey($m)) {
                    $modelMap[$m] = [ordered]@{ model = $m; tokens = 0L; output = 0L; records = 0; sessions = 0 }
                }
                $modelMap[$m].tokens += $sum
                $modelMap[$m].output += $outTok
                $modelMap[$m].records += [int]$b.records
                $modelMap[$m].sessions += [int]$b.sessions

                $d = $b.day
                if (-not $dayMap.ContainsKey($d)) {
                    $dayMap[$d] = [ordered]@{ day = $d; tokens = 0L; output = 0L; records = 0 }
                }
                $dayMap[$d].tokens += $sum
                $dayMap[$d].output += $outTok
                $dayMap[$d].records += [int]$b.records
            }

            $agInfo.by_model = @($modelMap.Values | Sort-Object { $_.tokens } -Descending)
            $agInfo.recent_days = @($dayMap.Values | Sort-Object { $_.day } -Descending | Select-Object -First 7)
        }
    } catch {}
}

# 2. GemLatch delegation telemetry
$glInfo = [ordered]@{
    total_tasks      = 0
    completed_tasks  = 0
    today_tasks      = 0
    total_mcp_calls  = 0
    total_duration_s = 0.0
    rate_limit_hits  = 0
    by_project       = @()
    recent_tasks     = @()
}

$todayStr = (Get-Date).ToString('yyyy-MM-dd')
if (Test-Path -LiteralPath $usageLogFile) {
    $lines = [IO.File]::ReadAllLines($usageLogFile, [Text.Encoding]::UTF8) | Where-Object { $_.Trim().Length -gt 0 }
    $projMap = @{}
    $allEntries = @()
    foreach ($line in $lines) {
        try {
            $e = $line | ConvertFrom-Json
            $allEntries += $e
            $glInfo.total_tasks++
            if ($e.exit_code -eq 0) { $glInfo.completed_tasks++ }
            if ($e.day -eq $todayStr) { $glInfo.today_tasks++ }
            $glInfo.total_mcp_calls += [int]$e.mcp_tool_calls
            $glInfo.total_duration_s += ([double]$e.duration_ms / 1000.0)
            if ($e.rate_limited -or $e.exit_code -eq 15) { $glInfo.rate_limit_hits++ }

            $p = if ($e.project) { $e.project } else { 'unknown' }
            if (-not $projMap.ContainsKey($p)) {
                $projMap[$p] = [ordered]@{ project = $p; tasks = 0; mcp_calls = 0 }
            }
            $projMap[$p].tasks++
            $projMap[$p].mcp_calls += [int]$e.mcp_tool_calls
        } catch {}
    }
    $glInfo.by_project = @($projMap.Values | Sort-Object { $_.tasks } -Descending)
    $glInfo.recent_tasks = @($allEntries | Select-Object -Last 5)
}

# 3. Live gateway + Gemini Web probe
$live = [ordered]@{
    gateway_ok     = $false
    workspace_root = $null
    cdp_ok         = $false
    logged_in      = $false
    ui_mode        = $null
    web_model      = $null
    rate_limited   = $null
    retry_after_s  = $null
}

try {
    $health = Invoke-RestMethod -Uri "http://127.0.0.1:$Port/health" -TimeoutSec 2
    $live.gateway_ok = $true
    if ($health.PSObject.Properties['root']) { $live.workspace_root = $health.root }
} catch {}

try {
    $probeRaw = & $gatewayBin task probe-cdp --cdp-port $CdpPort 2>$null
    if ($LASTEXITCODE -eq 0 -and $probeRaw) {
        $probeObj = ($probeRaw | Out-String) | ConvertFrom-Json
        $live.cdp_ok = [bool]$probeObj.ok
        if ($probeObj.probe) {
            $live.logged_in = [bool]$probeObj.probe.logged_in
            $live.ui_mode = $probeObj.probe.ui_mode
            $live.web_model = $probeObj.probe.web_model
            $live.rate_limited = $probeObj.probe.rate_limited
            $live.retry_after_s = $probeObj.probe.retry_after_sec
        }
    }
} catch {}

$result = [ordered]@{
    offload_mode = if ($offloadEnabled) { 'ON' } else { 'OFF' }
    antigravity  = $agInfo
    gemlatch     = $glInfo
    live_status  = $live
}

if ($Json) {
    $result | ConvertTo-Json -Depth 6
    exit 0
}

Write-Host '============================================================'
Write-Host '  Antigravity & GemLatch Usage / Quota Overview'
Write-Host '============================================================'
Write-Host ("Offload Mode : {0}  (toggle with: gemlatch-mode.ps1 on | off)" -f $result.offload_mode)
Write-Host ''

Write-Host '[1] Antigravity Usage (from T3 Code local cache)'
if ($agInfo.available) {
    Write-Host ("    Range    : {0}  (cache updated: {1})" -f $agInfo.range, $agInfo.read_at)
    Write-Host ("    Total    : {0} tokens  (uncached: {1}, cached: {2}, output: {3})" -f (Format-Tokens $agInfo.total_tokens), (Format-Tokens $agInfo.uncached_input), (Format-Tokens $agInfo.cached_input), (Format-Tokens $agInfo.output_tokens))
    Write-Host ("    Activity : {0} requests across {1} sessions" -f $agInfo.records, $agInfo.sessions)
    if ($agInfo.by_model.Count -gt 0) {
        Write-Host '    By Model :'
        foreach ($m in $agInfo.by_model) {
            Write-Host ("      - {0,-32} {1,9} tokens  ({2} reqs)" -f $m.model, (Format-Tokens $m.tokens), $m.records)
        }
    }
    if ($agInfo.recent_days.Count -gt 0) {
        Write-Host '    Recent Days (newest first):'
        foreach ($d in $agInfo.recent_days) {
            Write-Host ("      - {0}  {1,9} tokens  ({2} reqs)" -f $d.day, (Format-Tokens $d.tokens), $d.records)
        }
    }
} else {
    Write-Host '    (No T3 Code Antigravity usage cache found yet. Open Usage tab in T3 Code to refresh.)'
}

Write-Host ''
Write-Host '[2] GemLatch Offload Stats (Gemini Web)'
Write-Host ("    Tasks    : {0} total ({1} completed, {2} today) | MCP calls: {3} | Rate-limit hits: {4}" -f $glInfo.total_tasks, $glInfo.completed_tasks, $glInfo.today_tasks, $glInfo.total_mcp_calls, $glInfo.rate_limit_hits)
if ($glInfo.by_project.Count -gt 0) {
    Write-Host '    By Project:'
    foreach ($p in $glInfo.by_project) {
        Write-Host ("      - {0,-32} {1} task(s), {2} MCP calls" -f $p.project, $p.tasks, $p.mcp_calls)
    }
}

Write-Host ''
Write-Host '[3] Live Gemini Web Status (note: Google does not expose numeric remaining quota)'
Write-Host ("    Gateway  : {0}  (port {1})" -f $(if ($live.gateway_ok) { 'ONLINE' } else { 'OFFLINE' }), $Port)
Write-Host ("    CDP/Web  : {0}  (logged_in={1}, ui_mode={2}, web_model={3})" -f $(if ($live.cdp_ok) { 'CONNECTED' } else { 'DISCONNECTED' }), $live.logged_in, $live.ui_mode, $live.web_model)
Write-Host ("    RateLimit: rate_limited={0}, retry_after_sec={1}" -f $live.rate_limited, $(if ($null -ne $live.retry_after_s) { $live.retry_after_s } else { 'none' }))
Write-Host '============================================================'
