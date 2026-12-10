[CmdletBinding()]
param(
    [string]$Repo = "omniq-dev/ca-installer",
    [string[]]$OpenPorts = @(),
    [string[]]$CaProperty = @(),
    [switch]$SkipConfig,
    [switch]$SkipFeatures
)

$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'
$stage = "$env:ProgramData\CAInstall\staging"
$zip   = "$env:ProgramData\CAInstall\ca-installer-win.zip"

$id = [Security.Principal.WindowsIdentity]::GetCurrent()
if (-not ([Security.Principal.WindowsPrincipal]$id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host "ERROR: Open PowerShell as Administrator." -ForegroundColor Red; exit 1
}

if (-not (Test-Path "$stage\install.ps1")) {
    $sec   = Read-Host "Enter deployment token" -AsSecureString
    $token = [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec))
    $token = $token.Trim()
    $hdr   = @{ Authorization = "Bearer $token"; "User-Agent" = "CA-Installer" }

    Write-Host "==> Looking up latest release..." -ForegroundColor Cyan
    $rel   = Invoke-RestMethod "https://api.github.com/repos/$Repo/releases/latest" -Headers $hdr
    $asset = $rel.assets | Where-Object { $_.name -eq 'ca-installer-win.zip' } | Select-Object -First 1
    if (-not $asset) { throw "ca-installer-win.zip not found in latest release." }

    Write-Host "==> Downloading ca-installer-win.zip..." -ForegroundColor Cyan
    New-Item -ItemType Directory -Force -Path $stage | Out-Null
    Invoke-WebRequest -Uri $asset.url -Headers ($hdr + @{ Accept = 'application/octet-stream' }) -OutFile $zip -UseBasicParsing

    Write-Host "==> Extracting..." -ForegroundColor Cyan
    Expand-Archive -Path $zip -DestinationPath $stage -Force
    Remove-Item $zip -Force
} else {
    Write-Host "==> Found staged files from previous run, skipping download." -ForegroundColor Yellow
}

$argsMap = @{}
if ($OpenPorts)    { $argsMap['OpenPorts']    = $OpenPorts }
if ($CaProperty)   { $argsMap['CaProperty']   = $CaProperty }
if ($SkipConfig)   { $argsMap['SkipConfig']   = $true }
if ($SkipFeatures) { $argsMap['SkipFeatures'] = $true }

& "$stage\install.ps1" @argsMap
if ($LASTEXITCODE -eq 0 -or $null -eq $LASTEXITCODE) { Remove-Item $stage -Recurse -Force }
