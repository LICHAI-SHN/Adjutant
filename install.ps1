# Installs (or removes) the Project collaboration records rules in your user-level CLAUDE.md.
# Usage:  .\install.ps1              install or update
#         .\install.ps1 -Uninstall   remove
#         .\install.ps1 -Target <path-to-CLAUDE.md>   use another file (e.g. a project CLAUDE.md)
param([switch]$Uninstall, [string]$Target)
$ErrorActionPreference = 'Stop'

$start = '<!-- adjutant:start -->'
$end   = '<!-- adjutant:end -->'
$enc   = New-Object System.Text.UTF8Encoding($false)

if (-not $Target) {
    $dir = $env:CLAUDE_CONFIG_DIR
    if (-not $dir) { $dir = Join-Path $HOME '.claude' }
    $Target = Join-Path $dir 'CLAUDE.md'
}

$existing = ''
if (Test-Path -LiteralPath $Target) {
    $existing = [System.IO.File]::ReadAllText($Target, $enc)
    [System.IO.File]::WriteAllText("$Target.bak", $existing, $enc)
}

# Drop any previously installed block, keep everything else.
$pattern = '(?s)' + [regex]::Escape($start) + '.*?' + [regex]::Escape($end)
$rest = [regex]::Replace($existing, $pattern, '').Replace("`r`n", "`n").Trim()

if ($Uninstall) {
    $out = $rest
    if ($out) { $out += "`n" }
    [System.IO.File]::WriteAllText($Target, $out, $enc)
    Write-Host "Project collaboration records removed from $Target"
    exit 0
}

$source = Join-Path $PSScriptRoot 'ADJUTANT.md'
if (-not (Test-Path -LiteralPath $source)) { throw "ADJUTANT.md not found next to this script." }
$rules = [System.IO.File]::ReadAllText($source, $enc).Replace("`r`n", "`n").Trim()

$block = "$start`n$rules`n$end`n"
$out = $block
if ($rest) { $out = "$rest`n`n$block" }

$parent = Split-Path -Parent $Target
if ($parent -and -not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Force -Path $parent | Out-Null }
[System.IO.File]::WriteAllText($Target, $out, $enc)
Write-Host "Project collaboration records installed to $Target"
if ($existing) { Write-Host "Previous file saved as $Target.bak" }
