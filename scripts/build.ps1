<#
.SYNOPSIS
  Bouwt de FNAF Security Breach trainer-release: Setup.exe (met UE4SS + ModMenu) en een losse mod-zip.

.EXAMPLE
  .\scripts\build.ps1
  .\scripts\build.ps1 -Version 1.2.0
#>
[CmdletBinding()]
param(
    [string]$Version,
    [string]$Iscc
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$root  = Split-Path -Parent $PSScriptRoot
$build = Join-Path $root 'build'
$cache = Join-Path $build 'cache'
$stage = Join-Path $build 'stage'
$dist  = Join-Path $root 'dist'

if (-not $Version) {
    # VERSION bevat MAJOR.MINOR; de CI telt het laatste cijfer op. Lokaal bouwen we .0.
    $Version = (Get-Content (Join-Path $root 'VERSION') -Raw).Trim()
    if ($Version -match '^\d+\.\d+$') { $Version += '.0' }
}
if ($Version -notmatch '^\d+\.\d+\.\d+$') { throw "Ongeldige versie '$Version' (verwacht MAJOR.MINOR.PATCH)." }

if (-not $Iscc) {
    $candidates = @(
        (Join-Path ${env:ProgramFiles(x86)} 'Inno Setup 6\ISCC.exe'),
        (Join-Path $env:ProgramFiles 'Inno Setup 6\ISCC.exe'),
        (Join-Path $env:LOCALAPPDATA 'Programs\Inno Setup 6\ISCC.exe')
    )
    $Iscc = $candidates | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
    if (-not $Iscc) { throw 'ISCC.exe (Inno Setup 6) niet gevonden. Installeer met: winget install JRSoftware.InnoSetup' }
}

foreach ($dir in @($stage, $dist)) {
    if (Test-Path $dir) { Remove-Item $dir -Recurse -Force }
}
New-Item -ItemType Directory -Force -Path $cache, $stage, $dist | Out-Null

# --- Afhankelijkheden downloaden en controleren -------------------------------
$deps = Get-Content (Join-Path $root 'deps.json') -Raw | ConvertFrom-Json
foreach ($name in @('ue4ss', 'modmenu')) {
    $dep  = $deps.$name
    $file = Join-Path $cache ("{0}-{1}.zip" -f $name, $dep.version)
    if (-not (Test-Path $file)) {
        Write-Host "Download $name $($dep.version)"
        Invoke-WebRequest -Uri $dep.url -OutFile $file -UseBasicParsing
    }
    $hash = (Get-FileHash $file -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($hash -ne $dep.sha256) {
        Remove-Item $file -Force
        throw "SHA256 van $name klopt niet: $hash (verwacht $($dep.sha256))."
    }
    Expand-Archive -Path $file -DestinationPath (Join-Path $stage $name) -Force
}

foreach ($required in @('ue4ss\dwmapi.dll', 'ue4ss\ue4ss\UE4SS.dll', 'modmenu\shared\ModMenu\ModMenu.lua')) {
    if (-not (Test-Path (Join-Path $stage $required))) { throw "Onverwachte inhoud van afhankelijkheid: $required ontbreekt." }
}

# --- Trainer klaarzetten -------------------------------------------------------
$trainer = Join-Path $stage 'trainer\FnafSBTrainer'
Copy-Item (Join-Path $root 'FnafSBTrainer') $trainer -Recurse
$docs = Join-Path $trainer 'docs'
New-Item -ItemType Directory -Force -Path $docs | Out-Null
Copy-Item (Join-Path $root 'README.md'), (Join-Path $root 'LICENSE') $docs
Copy-Item (Join-Path $root 'third_party\licenses\*') $docs

# --- Modelpakket (pak-mod voor Content\Paks\~mods) ------------------------------
$pak = Join-Path $root 'paks\FnafSBTrainer_P.pak'
if (-not (Test-Path $pak)) { throw 'Ontbreekt: paks\FnafSBTrainer_P.pak (modelpakket).' }
$paks = Join-Path $stage 'paks'
New-Item -ItemType Directory -Force -Path $paks | Out-Null
Copy-Item $pak $paks

# --- Losse mod-zip (voor wie UE4SS al heeft) ----------------------------------
$modZip = Join-Path $dist ("FnafSBTrainer-{0}-mod.zip" -f $Version)
Compress-Archive -Path $trainer -DestinationPath $modZip
# Het modelpakket ook los, voor wie de mod-zip gebruikt (in fnaf9\Content\Paks\~mods zetten).
Copy-Item $pak $dist

# --- Setup.exe -----------------------------------------------------------------
& $Iscc /Q "/DAppVersion=$Version" "/DStage=$stage" "/O$dist" (Join-Path $root 'installer\FnafSBTrainer.iss')
if ($LASTEXITCODE -ne 0) { throw "ISCC faalde met code $LASTEXITCODE." }

# --- Checksums -----------------------------------------------------------------
$sums = Get-ChildItem $dist -File | Where-Object Name -ne 'SHA256SUMS.txt' | Sort-Object Name | ForEach-Object {
    '{0}  {1}' -f (Get-FileHash $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant(), $_.Name
}
[IO.File]::WriteAllLines((Join-Path $dist 'SHA256SUMS.txt'), [string[]]$sums)

Get-ChildItem $dist | Format-Table Name, Length -AutoSize
