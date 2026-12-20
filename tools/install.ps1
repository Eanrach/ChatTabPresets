[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [string]$AddOnsPath = 'C:\Program Files (x86)\World of Warcraft\_retail_\Interface\AddOns'
)

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$source = Join-Path $projectRoot 'addon\ChatTabPresets'
$destination = Join-Path $AddOnsPath 'ChatTabPresets'

if (-not (Test-Path -LiteralPath (Join-Path $source 'ChatTabPresets.toc'))) {
    throw "Addon source not found: $source"
}
if (-not (Test-Path -LiteralPath $AddOnsPath -PathType Container)) {
    throw "WoW AddOns directory not found: $AddOnsPath`nUse -AddOnsPath to point at your _retail_\Interface\AddOns folder."
}

$running = Get-Process -Name 'Wow', 'WowClassic', 'WowT' -ErrorAction SilentlyContinue
if ($running) {
    Write-Warning 'World of Warcraft appears to be running. Close the game before installing so files are not locked or loaded mid-session.'
}

if ($PSCmdlet.ShouldProcess($destination, 'Install ChatTabPresets')) {
    if (Test-Path -LiteralPath $destination) {
        Remove-Item -LiteralPath $destination -Recurse -Force
    }
    Copy-Item -LiteralPath $source -Destination $destination -Recurse
    $toc = Join-Path $destination 'ChatTabPresets.toc'
    if (-not (Test-Path -LiteralPath $toc)) {
        throw "Install verification failed: $toc is missing."
    }
    $interfaceLine = Get-Content -LiteralPath $toc -TotalCount 8 | Where-Object { $_ -match '^##\s*Interface:' } | Select-Object -First 1
    Write-Host "Installed: $destination"
    if ($interfaceLine) { Write-Host $interfaceLine }
    Write-Host 'Next: start WoW retail, enable "ChatTabPresets" in the AddOns list, then enter the game.'
    Write-Host 'The first-load prompt appears after chat settings are ready. You can also type /ctp at any time.'
}
