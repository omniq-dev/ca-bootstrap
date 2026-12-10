[CmdletBinding()]
param(
    [string]$Repo = "omniq-dev/ca-installer",
    [string]$AssetName = "ca-installer.zip",
    [string[]]$OpenPorts = @(),
    [string[]]$CaProperty = @(),
    [switch]$SkipConfig,
    [switch]$SkipFeatures
)

$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'
$stage = "$env:ProgramData\CAInstall\staging"
$zip   = "$env:ProgramData\CAInstall\$AssetName"

$id = [Security.Principal.WindowsIdentity]::GetCurrent()
if (-not ([Security.Principal.WindowsPrincipal]$id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host "ERROR: Open PowerShell as Administrator." -ForegroundColor Red; exit 1
}

$script = Get-ChildItem -Path $stage -Filter 'install.ps1' -Recurse -Depth 2 -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty FullName

if (-not $script) {
    $sec   = Read-Host "Enter deployment token" -AsSecureString
    $token = ([Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec))).Trim()
    $hdr   = @{ Authorization = "Bearer $token"; "User-Agent" = "CA-Installer" }

    Write-Host "==> Looking up latest release..." -ForegroundColor Cyan
    $rel   = Invoke-RestMethod "https://api.github.com/repos/$Repo/releases/latest" -Headers $hdr
    $asset = $rel.assets | Where-Object { $_.name -eq $AssetName } | Select-Object -First 1
    if (-not $asset) { throw "$AssetName not found in latest release." }

    Write-Host "==> Downloading $AssetName..." -ForegroundColor Cyan
    New-Item -ItemType Directory -Force -Path $stage | Out-Null
    Invoke-WebRequest -Uri $asset.url -Headers ($hdr + @{ Accept = 'application/octet-stream' }) -OutFile $zip -UseBasicParsing

    Write-Host "==> Extracting..." -ForegroundColor Cyan
    Expand-Archive -Path $zip -DestinationPath $stage -Force
    Remove-Item $zip -Force

    $script = Get-ChildItem -Path $stage -Filter 'install.ps1' -Recurse -Depth 2 -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty FullName
    if (-not $script) { throw "install.ps1 not found inside $stage after extraction." }
} else {
    Write-Host "==> Found staged files from previous run, skipping download." -ForegroundColor Yellow
}

$argsMap = @{}
if ($OpenPorts)    { $argsMap['OpenPorts']    = $OpenPorts }
if ($CaProperty)   { $argsMap['CaProperty']   = $CaProperty }
if ($SkipConfig)   { $argsMap['SkipConfig']   = $true }
if ($SkipFeatures) { $argsMap['SkipFeatures'] = $true }

Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
& $script @argsMap
if ($LASTEXITCODE -eq 0 -or $null -eq $LASTEXITCODE) { Remove-Item $stage -Recurse -Force }
