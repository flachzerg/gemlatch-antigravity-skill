<#
.SYNOPSIS
Install GemLatch Antigravity helper scripts, on-demand rule, and optional Desktop Chrome shortcut on Windows.
#>
[CmdletBinding()]
param(
    [int]$CdpPort = 9229,
    [switch]$CreateDesktopShortcut
)

$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
$binDir = Join-Path $env:USERPROFILE '.local\bin'
$rulesDir = Join-Path $env:USERPROFILE '.gemini\config\rules'
$configDir = Join-Path $env:USERPROFILE '.config\gemlatch'

foreach ($d in @($binDir, $rulesDir, $configDir)) {
    if (-not (Test-Path -LiteralPath $d)) {
        New-Item -ItemType Directory -Path $d -Force | Out-Null
    }
}

foreach ($scriptName in @('gemlatch-t3.ps1', 'gemlatch-mode.ps1', 'gemlatch-usage.ps1')) {
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot $scriptName) -Destination (Join-Path $binDir $scriptName) -Force
    Write-Host "Installed script: $binDir\$scriptName"
}

Copy-Item -LiteralPath (Join-Path $repoRoot 'rules\gemlatch-delegation.md') -Destination (Join-Path $rulesDir 'gemlatch-delegation.md') -Force
Write-Host "Installed rule  : $rulesDir\gemlatch-delegation.md"

if ($CreateDesktopShortcut) {
    $chromeCandidates = @(
        "$env:ProgramFiles\Google\Chrome\Application\chrome.exe",
        "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe",
        "$env:LOCALAPPDATA\Google\Chrome\Application\chrome.exe"
    )
    $chromePath = $chromeCandidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if (-not $chromePath) {
        Write-Warning 'Google Chrome not found in standard paths; skipped desktop shortcut creation.'
    } else {
        $desktop = [Environment]::GetFolderPath('Desktop')
        $shortcutPath = Join-Path $desktop 'GemLatch Chrome.lnk'
        $profileDir = Join-Path $env:USERPROFILE '.gemlatch-chrome-profile'

        $wsh = New-Object -ComObject WScript.Shell
        $sc = $wsh.CreateShortcut($shortcutPath)
        $sc.TargetPath = $chromePath
        $sc.Arguments = "--remote-debugging-port=$CdpPort --user-data-dir=`"$profileDir`" --no-first-run --no-default-browser-check https://gemini.google.com"
        $sc.WorkingDirectory = Split-Path -Parent $chromePath
        $sc.IconLocation = "$chromePath,0"
        $sc.Description = "Launch dedicated Chrome for GemLatch (CDP port $CdpPort)"
        $sc.Save()
        Write-Host "Created shortcut: $shortcutPath"
    }
}

Write-Host ''
Write-Host 'Done! Next steps:'
Write-Host '  1. Ensure gemlatch.exe and examples\dispatch-delegate.ps1 are in ~/.local/bin/'
Write-Host '  2. Configure ~/.config/gemlatch/allowlist.toml and ngrok-domain.txt'
Write-Host '  3. Run: gemlatch-usage.ps1'
