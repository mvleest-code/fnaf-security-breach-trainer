<#
.SYNOPSIS
  Controleert alle Lua-scripts van de trainer:
  1. syntax (luac -p)
  2. geen onbedoelde globale variabelen (schrijven naar _ENV)
  3. alleen bekende globale namen lezen (vangt tikfouten zoals 'tostirng' op)
#>
[CmdletBinding()]
param([string]$Luac = 'luac')

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot

$allowed = Get-Content (Join-Path $PSScriptRoot 'lua-globals.txt') |
    ForEach-Object { $_.Trim() } | Where-Object { $_ -and -not $_.StartsWith('#') }

$failed = $false
$files = Get-ChildItem (Join-Path $root 'FnafSBTrainer') -Recurse -Filter *.lua
if (-not $files) { throw 'Geen Lua-bestanden gevonden.' }

foreach ($file in $files) {
    $rel = $file.FullName.Substring($root.Length + 1)
    $listing = & $Luac -p -l -l $file.FullName 2>&1
    if ($LASTEXITCODE -ne 0) {
        Write-Host "FOUT  $rel  syntax:`n$listing"
        $failed = $true
        continue
    }

    $writes = @(); $reads = @()
    foreach ($line in $listing) {
        if ($line -match '\b(GETTABUP|SETTABUP)\b.*\b_ENV\s+"([^"]+)"') {
            if ($Matches[1] -eq 'SETTABUP') { $writes += $Matches[2] } else { $reads += $Matches[2] }
        }
    }

    foreach ($name in ($writes | Sort-Object -Unique)) {
        Write-Host "FOUT  $rel  schrijft globale variabele '$name' (gebruik 'local')"
        $failed = $true
    }
    foreach ($name in ($reads | Sort-Object -Unique | Where-Object { $allowed -notcontains $_ })) {
        Write-Host "FOUT  $rel  onbekende globale naam '$name' (tikfout? anders toevoegen aan scripts/lua-globals.txt)"
        $failed = $true
    }
    if (-not $failed) { Write-Host "OK    $rel" }
}

if ($failed) { exit 1 }
