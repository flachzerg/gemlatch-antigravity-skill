<#
.SYNOPSIS
Antigravity / T3 Code wrapper around GemLatch's dispatch-delegate.ps1.
- Auto-ensures local GemLatch gateway (3006) and ngrok tunnel (4040) are running.
- Always defaults to a fresh Gemini Web chat (-Mode new) so task contexts stay clean.
- Tags each task with [Project: <dir>] for easy identification in Gemini Web sidebar.
- Logs delegation telemetry to ~/.config/gemlatch/usage-log.jsonl and per-project chat index to ~/.config/gemlatch/project-chats.json.
#>
[CmdletBinding()]
param(
    [string]$TaskFile = '',
    [string]$TaskText = '',
    [string]$TargetDir = (Get-Location).ProviderPath,
    [ValidateSet('new', 'continue')]
    [string]$Mode = 'new',
    [ValidateSet('', 'recon', 'build', 'test', 'review')]
    [string]$Template = '',
    [string[]]$Acceptance = @(),
    [string[]]$AcceptanceNote = @(),
    [string[]]$Attach = @(),
    [switch]$AttachAny,
    [string]$AcceptanceCwd = '',
    [int]$AcceptanceTimeoutSec = 180,
    [int]$MaxAcceptanceRetries = 3,
    [int]$MaxStdoutBytes = 3072,
    [string]$ReportPath = '',
    [switch]$CrossReview,
    [string]$ReviewModel = '',
    [int]$ReviewTimeoutSec = 300,
    [switch]$FailOnReviewBlocker,
    [string]$Mention = 'gemlatch',
    [int]$Port = 3006,
    [int]$CdpPort = 9229,
    [string]$UiMode = '',
    [string]$WebModel = '',
    [int]$TimeoutSec = 600,
    [switch]$SkipPreflight
)

$ErrorActionPreference = 'Stop'

function Resolve-FsPath([string]$PathValue) {
    if ([string]::IsNullOrWhiteSpace($PathValue)) { return '' }
    return (Resolve-Path -LiteralPath $PathValue).ProviderPath
}

function Read-Utf8TextSafe([string]$PathValue) {
    $resolved = Resolve-FsPath $PathValue
    try {
        return [IO.File]::ReadAllText($resolved, [Text.Encoding]::UTF8)
    } catch {
        $raw = Get-Content -LiteralPath $resolved -Raw -Encoding UTF8
        if ($null -eq $raw) { return '' }
        return [string]$raw
    }
}

$binDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$configDir = Join-Path $env:USERPROFILE '.config\gemlatch'
$dispatchScript = Join-Path $binDir 'examples\dispatch-delegate.ps1'
$gatewayBin = Join-Path $binDir 'gemlatch.exe'
$ngrokBin = Join-Path $binDir 'ngrok.exe'
$domainFile = Join-Path $configDir 'ngrok-domain.txt'
$usageLogFile = Join-Path $configDir 'usage-log.jsonl'
$projectChatsFile = Join-Path $configDir 'project-chats.json'
$defaultRoot = if ($env:GEMLATCH_DEFAULT_ROOT) { $env:GEMLATCH_DEFAULT_ROOT } else { Join-Path $env:USERPROFILE 'gemlatch-sandbox' }

if (-not (Test-Path -LiteralPath $dispatchScript)) {
    throw "dispatch-delegate.ps1 not found at $dispatchScript"
}
if (-not (Test-Path -LiteralPath $configDir)) {
    New-Item -ItemType Directory -Path $configDir -Force | Out-Null
}

# 1. Auto-ensure gateway (3006) and ngrok (4040) are running in detached processes
$listeners = [Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners().Port

if ($Port -notin $listeners) {
    $gwRoot = if ($TargetDir -and (Test-Path -LiteralPath $TargetDir)) { Resolve-FsPath $TargetDir } else { $defaultRoot }
    if (-not (Test-Path -LiteralPath $gwRoot)) {
        New-Item -ItemType Directory -Path $gwRoot -Force | Out-Null
    }
    $gwCmd = "`"$gatewayBin`" --root `"$gwRoot`" --allowlist `"$configDir\allowlist.toml`" --key-file `"$configDir\secret.key`" --host 127.0.0.1 --port $Port --enable-delegate --enable-shell-exec --unrestricted-fs --enable-read-image"
    $null = Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{ CommandLine = $gwCmd }
    for ($i = 0; $i -lt 15; $i++) {
        Start-Sleep -Milliseconds 500
        try {
            $null = Invoke-RestMethod -Uri "http://127.0.0.1:$Port/health" -TimeoutSec 2
            break
        } catch {}
    }
}

if (4040 -notin $listeners -and (Test-Path -LiteralPath $ngrokBin) -and (Test-Path -LiteralPath $domainFile)) {
    $domain = [IO.File]::ReadAllText($domainFile).Trim()
    if ($domain -match '^[a-z0-9.-]+$') {
        $ngrokCmd = "`"$ngrokBin`" http --inspect=false --url=https://$domain 127.0.0.1:$Port"
        $null = Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{ CommandLine = $ngrokCmd }
        for ($i = 0; $i -lt 20; $i++) {
            Start-Sleep -Milliseconds 500
            try {
                $t = Invoke-RestMethod -Uri 'http://127.0.0.1:4040/api/tunnels' -TimeoutSec 2
                if ($t.tunnels.Count -gt 0) { break }
            } catch {}
        }
    }
}

# 2. Tag task prompt with [Project: <folder-name>] while keeping fresh chat per task
$resolvedTarget = if ($TargetDir -and (Test-Path -LiteralPath $TargetDir)) { (Resolve-FsPath $TargetDir).TrimEnd('\', '/') } else { (Get-Location).ProviderPath.TrimEnd('\', '/') }
$projectName = Split-Path -Leaf $resolvedTarget
if (-not $projectName) { $projectName = 'workspace' }

$rawPrompt = ''
if (-not [string]::IsNullOrWhiteSpace($TaskFile)) {
    if (-not (Test-Path -LiteralPath $TaskFile)) {
        $errObj = [ordered]@{ ok = $false; exit_code = 1; reason = 'task_file_missing'; detail = "TaskFile not found: $TaskFile" }
        Write-Output ($errObj | ConvertTo-Json -Compress)
        exit 1
    }
    $rawPrompt = Read-Utf8TextSafe $TaskFile
} elseif ($TaskText) {
    $rawPrompt = $TaskText
}

if ([string]::IsNullOrWhiteSpace($rawPrompt)) {
    $errObj = [ordered]@{ ok = $false; exit_code = 1; reason = 'empty_prompt'; detail = 'Task prompt is empty after reading TaskFile/TaskText.' }
    Write-Output ($errObj | ConvertTo-Json -Compress)
    exit 1
}

# 2.5 Fast preflight via `gemlatch doctor --format json` (fail fast in ~1s instead of hanging 60s+)
if (-not $SkipPreflight -and (Test-Path -LiteralPath $gatewayBin)) {
    $docJsonRaw = $null
    try {
        $docLines = & $gatewayBin doctor --port $Port --cdp-port $CdpPort --format json 2>$null
        $docJsonRaw = ($docLines | Out-String).Trim()
    } catch {
        $docJsonRaw = $null
    }
    if ($docJsonRaw) {
        try {
            $doc = $docJsonRaw | ConvertFrom-Json
            $failedChecks = @($doc.checks | Where-Object { $_.status -eq 'fail' })
            if ($failedChecks.Count -gt 0) {
                $failedNames = @($failedChecks | ForEach-Object { [string]$_.name })
                $reason = 'preflight:' + ($failedNames -join ',')
                $details = @($failedChecks | ForEach-Object { "$($_.name): $($_.detail)" }) -join ' | '
                $hints = @($failedChecks | Where-Object { $_.PSObject.Properties['hint'] -and $_.hint } | ForEach-Object { [string]$_.hint })
                if ($failedNames -contains 'gemini_login' -or $failedNames -contains 'gemini_input') {
                    $hints += 'Ensure the dedicated GemLatch Chrome window (port 9229) is NOT minimized, signed in at https://gemini.google.com/app?hl=en, and Developer Mode Custom MCP schema is refreshed.'
                }
                $preExit = if (($failedNames -contains 'gateway') -or ($failedNames -contains 'delegate_mode')) { 10 } else { 12 }
                $failPayload = [ordered]@{
                    ok            = $false
                    exit_code     = $preExit
                    reason        = $reason
                    failed_checks = $failedNames
                    detail        = $details
                    hints         = $hints
                }
                try {
                    $nowUtc = (Get-Date).ToUniversalTime().ToString('o')
                    $dayLocal = (Get-Date).ToString('yyyy-MM-dd')
                    $entry = [ordered]@{
                        timestamp      = $nowUtc
                        day            = $dayLocal
                        project        = $projectName
                        target_dir     = $resolvedTarget
                        mode           = $Mode
                        template       = $Template
                        task_id        = $null
                        status         = 'error'
                        exit_code      = $preExit
                        exit_reason    = $reason
                        duration_ms    = 0
                        mcp_tool_calls = 0
                        chat_url       = $null
                        report_path    = $null
                        rate_limited   = $false
                    }
                    [IO.File]::AppendAllText($usageLogFile, (($entry | ConvertTo-Json -Compress) + "`n"), (New-Object System.Text.UTF8Encoding($false)))
                } catch {}
                Write-Output ($failPayload | ConvertTo-Json -Compress -Depth 5)
                exit $preExit
            }
        } catch {}
    }
}

$tempTaggedFile = [IO.Path]::GetTempFileName()
try {
    if ($rawPrompt -and ($rawPrompt -notmatch '^\s*\[Project:')) {
        $taggedPrompt = "[Project: $projectName]`n$rawPrompt"
    } else {
        $taggedPrompt = $rawPrompt
    }
    [IO.File]::WriteAllText($tempTaggedFile, $taggedPrompt, (New-Object System.Text.UTF8Encoding($false)))

    # 3. Build parameters for dispatch-delegate.ps1
    $invokeParams = @{
        TaskFile             = $tempTaggedFile
        TargetDir            = $resolvedTarget
        Mode                 = $Mode
        Mention              = $Mention
        Port                 = $Port
        CdpPort              = $CdpPort
        TimeoutSec           = $TimeoutSec
        AcceptanceTimeoutSec = $AcceptanceTimeoutSec
        MaxAcceptanceRetries = $MaxAcceptanceRetries
        MaxStdoutBytes       = $MaxStdoutBytes
    }
    if ($Template) { $invokeParams.Template = $Template }
    if ($Acceptance.Count -gt 0) { $invokeParams.Acceptance = $Acceptance }
    if ($AcceptanceNote.Count -gt 0) { $invokeParams.AcceptanceNote = $AcceptanceNote }
    if ($Attach.Count -gt 0) { $invokeParams.Attach = $Attach }
    if ($AttachAny) { $invokeParams.AttachAny = $true }
    if ($AcceptanceCwd) { $invokeParams.AcceptanceCwd = $AcceptanceCwd }
    if ($ReportPath) { $invokeParams.ReportPath = $ReportPath }
    if ($CrossReview) { $invokeParams.CrossReview = $true }
    if ($ReviewModel) { $invokeParams.ReviewModel = $ReviewModel }
    if ($ReviewTimeoutSec -ne 300) { $invokeParams.ReviewTimeoutSec = $ReviewTimeoutSec }
    if ($FailOnReviewBlocker) { $invokeParams.FailOnReviewBlocker = $true }
    if ($UiMode) { $invokeParams.UiMode = $UiMode }
    if ($WebModel) { $invokeParams.WebModel = $WebModel }

    $outputLines = & $dispatchScript @invokeParams
    $dispatchExit = $LASTEXITCODE
    $outputText = ($outputLines | Out-String).Trim()

    # 4. Record telemetry and per-project chat index (never fail main exit on logging error)
    try {
        $parsed = $null
        if ($outputText) {
            $jsonLine = ($outputLines | Where-Object { $_ -match '^\s*\{' } | Select-Object -Last 1)
            if ($jsonLine) {
                $parsed = $jsonLine | ConvertFrom-Json
            } else {
                $parsed = $outputText | ConvertFrom-Json
            }
        }

        $nowUtc = (Get-Date).ToUniversalTime().ToString('o')
        $dayLocal = (Get-Date).ToString('yyyy-MM-dd')
        $entry = [ordered]@{
            timestamp      = $nowUtc
            day            = $dayLocal
            project        = $projectName
            target_dir     = $resolvedTarget
            mode           = $Mode
            template       = $Template
            task_id        = if ($parsed -and $parsed.PSObject.Properties['task_id']) { $parsed.task_id } else { $null }
            status         = if ($parsed -and $parsed.PSObject.Properties['status']) { $parsed.status } elseif ($dispatchExit -eq 0) { 'completed' } else { 'error' }
            exit_code      = $dispatchExit
            exit_reason    = if ($parsed -and $parsed.PSObject.Properties['exit_reason']) { $parsed.exit_reason } elseif ($parsed -and $parsed.PSObject.Properties['reason']) { $parsed.reason } else { $null }
            duration_ms    = if ($parsed -and $parsed.PSObject.Properties['duration_ms']) { [int]$parsed.duration_ms } else { 0 }
            mcp_tool_calls = if ($parsed -and $parsed.PSObject.Properties['mcp_tool_calls']) { [int]$parsed.mcp_tool_calls } else { 0 }
            chat_url       = if ($parsed -and $parsed.PSObject.Properties['chat_url']) { $parsed.chat_url } else { $null }
            report_path    = if ($parsed -and $parsed.PSObject.Properties['report_path']) { $parsed.report_path } else { $null }
            rate_limited   = ($dispatchExit -eq 15)
        }
        $jsonEntry = ($entry | ConvertTo-Json -Compress) + "`n"
        [IO.File]::AppendAllText($usageLogFile, $jsonEntry, (New-Object System.Text.UTF8Encoding($false)))

        if ($entry.chat_url) {
            $index = @{}
            if (Test-Path -LiteralPath $projectChatsFile) {
                $existing = [IO.File]::ReadAllText($projectChatsFile, [Text.Encoding]::UTF8) | ConvertFrom-Json
                foreach ($p in $existing.PSObject.Properties) {
                    $index[$p.Name] = @($p.Value)
                }
            }
            if (-not $index.ContainsKey($projectName)) {
                $index[$projectName] = @()
            }
            $chatRecord = [ordered]@{
                timestamp      = $nowUtc
                task_id        = $entry.task_id
                template       = $Template
                status         = $entry.status
                mcp_tool_calls = $entry.mcp_tool_calls
                chat_url       = $entry.chat_url
            }
            $list = @($chatRecord) + @($index[$projectName] | Select-Object -First 49)
            $index[$projectName] = $list
            [IO.File]::WriteAllText($projectChatsFile, ($index | ConvertTo-Json -Depth 5), (New-Object System.Text.UTF8Encoding($false)))
        }
    } catch {}

    if ($outputText) {
        Write-Output $outputText
    }
    exit $dispatchExit
} finally {
    if (Test-Path -LiteralPath $tempTaggedFile) {
        Remove-Item -LiteralPath $tempTaggedFile -Force -ErrorAction SilentlyContinue
    }
}
