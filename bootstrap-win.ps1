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
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$root  = Join-Path $env:ProgramData "CAInstall"
$stage = Join-Path $root "staging"
$zip   = Join-Path $root $AssetName

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator
)
if (-not $isAdmin) {
    Write-Error "Open PowerShell as Administrator."
    exit 1
}

$findScript = {
    Get-ChildItem -Path $stage -Filter 'install.ps1' -Recurse -Depth 2 -ErrorAction SilentlyContinue |
        Select-Object -First 1 -ExpandProperty FullName
}

$script = & $findScript

if (-not $script) {
    $sec   = Read-Host "Enter deployment token" -AsSecureString
    $token = [Net.NetworkCredential]::new('', $sec).Password.Trim()
    if (-not $token) { throw "Deployment token cannot be empty." }

    $hdr = @{ Authorization = "Bearer $token"; "User-Agent" = "CA-Installer" }

    Write-Host "==> Looking up latest release..." -ForegroundColor Cyan
    $rel   = Invoke-RestMethod "https://api.github.com/repos/$Repo/releases/latest" -Headers $hdr
    $asset = $rel.assets | Where-Object name -eq $AssetName | Select-Object -First 1
    if (-not $asset) { throw "$AssetName not found in latest release." }

    New-Item -ItemType Directory -Force -Path $stage | Out-Null

    try {
        Write-Host "==> Downloading $AssetName..." -ForegroundColor Cyan
        Invoke-WebRequest -Uri $asset.url -Headers ($hdr + @{ Accept = 'application/octet-stream' }) -OutFile $zip -UseBasicParsing

        Write-Host "==> Extracting..." -ForegroundColor Cyan
        Expand-Archive -Path $zip -DestinationPath $stage -Force
    }
    finally {
        Remove-Item $zip -Force -ErrorAction SilentlyContinue
    }

    $script = & $findScript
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
$global:LASTEXITCODE = 0
& $script @argsMap

if ($LASTEXITCODE -eq 0) {
    Remove-Item $stage -Recurse -Force
}
