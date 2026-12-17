<#
.SYNOPSIS
Toggle GemLatch offload mode for Antigravity (on / off / status).
Default is OFF so Antigravity works normally until you turn offload ON when quota is low.
#>
param(
    [ValidateSet('on', 'off', 'status')]
    [string]$Action = 'status'
)

$ErrorActionPreference = 'Stop'
$configDir = Join-Path $env:USERPROFILE '.config\gemlatch'
$flagFile = Join-Path $configDir 'offload-enabled'

if (-not (Test-Path -LiteralPath $configDir)) {
    New-Item -ItemType Directory -Path $configDir -Force | Out-Null
}

switch ($Action) {
    'on' {
        [IO.File]::WriteAllText($flagFile, "enabled_at=$((Get-Date).ToString('o'))`n", (New-Object System.Text.UTF8Encoding($false)))
        Write-Host 'GemLatch offload mode: ON (Antigravity will offload heavy tasks to Gemini Web)'
    }
    'off' {
        if (Test-Path -LiteralPath $flagFile) {
            Remove-Item -LiteralPath $flagFile -Force
        }
        Write-Host 'GemLatch offload mode: OFF (Antigravity runs all tasks locally by default)'
    }
    'status' {
        if (Test-Path -LiteralPath $flagFile) {
            Write-Host 'GemLatch offload mode: ON'
        } else {
            Write-Host 'GemLatch offload mode: OFF'
        }
    }
}
