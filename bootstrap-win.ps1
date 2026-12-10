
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
$ProgressPreference = 'SilentlyContinue'

# Paths
$root   = Join-Path $env:ProgramData "CAInstall"
$stage  = Join-Path $root "staging"
$zip    = Join-Path $root $AssetName
$script = Join-Path $stage "install.ps1"
$marker = Join-Path $stage ".extraction-complete"

# --------------------------------------------------
# Helper functions
# --------------------------------------------------

function Write-Status {
    param([string]$Message)

    Write-Host "==> $Message" -ForegroundColor Cyan
}

function Test-ArchivePaths {
    param(
        [string]$Archive,
        [string]$Destination
    )

    Add-Type -AssemblyName System.IO.Compression.FileSystem

    $destinationRoot = [IO.Path]::GetFullPath($Destination).TrimEnd('\') + '\'
    $archiveFile = [IO.Compression.ZipFile]::OpenRead($Archive)

    try {
        foreach ($entry in $archiveFile.Entries) {

            # Reject absolute paths
            if ([IO.Path]::IsPathRooted($entry.FullName)) {
                throw "Unsafe absolute path in archive: $($entry.FullName)"
            }

            # Resolve destination path
            $entryPath = $entry.FullName -replace '/', '\'
            $fullPath = [IO.Path]::GetFullPath(
                (Join-Path $Destination $entryPath)
            )

            # Ensure extraction remains inside staging
            if (-not $fullPath.StartsWith(
                $destinationRoot,
                [StringComparison]::OrdinalIgnoreCase
            )) {
                throw "Unsafe archive path detected: $($entry.FullName)"
            }
        }
    }
    finally {
        $archiveFile.Dispose()
    }
}

# --------------------------------------------------
# Main
# --------------------------------------------------

try {

    # Check administrator privileges
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = [Security.Principal.WindowsPrincipal]$id

    if (-not $principal.IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator
    )) {
        throw "Open PowerShell as Administrator."
    }

    Write-Status "Administrator privileges confirmed."

    # --------------------------------------------------
    # Check existing staged installation
    # --------------------------------------------------

    if ((Test-Path $marker) -and (Test-Path $script)) {

        Write-Host "==> Found previously staged installation. Skipping download." -ForegroundColor Yellow

    }
    else {

        # Remove incomplete previous staging
        if (Test-Path $stage) {
            Write-Status "Removing incomplete staging directory..."
            Remove-Item $stage -Recurse -Force
        }

        if (Test-Path $zip) {
            Remove-Item $zip -Force
        }

        New-Item -ItemType Directory -Force -Path $stage | Out-Null
        New-Item -ItemType Directory -Force -Path $root | Out-Null

        # --------------------------------------------------
        # Authentication
        # --------------------------------------------------

        $sec = Read-Host "Enter deployment token" -AsSecureString

        $bstr = [IntPtr]::Zero
        $token = $null
        $headers = $null

        try {
            $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)

            $token = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr).Trim()

            if ([string]::IsNullOrWhiteSpace($token)) {
                throw "Deployment token cannot be empty."
            }

            $headers = @{
                Authorization = "Bearer $token"
                "User-Agent"  = "CA-Installer"
            }

            # --------------------------------------------------
            # Find latest GitHub release
            # --------------------------------------------------

            Write-Status "Looking up latest release..."

            $rel = Invoke-RestMethod `
                -Uri "https://api.github.com/repos/$Repo/releases/latest" `
                -Headers $headers `
                -UseBasicParsing

            $asset = $rel.assets |
                Where-Object { $_.name -eq $AssetName -and $_.state -eq 'uploaded' } |
                Select-Object -First 1

            if (-not $asset) {
                throw "$AssetName not found in latest release."
            }

            if (-not $asset.url) {
                throw "GitHub did not provide an asset download URL."
            }

            # --------------------------------------------------
            # Download
            # --------------------------------------------------

            Write-Status "Downloading $AssetName..."

            $downloadHeaders = $headers.Clone()
            $downloadHeaders['Accept'] = 'application/octet-stream'

            Invoke-WebRequest `
                -Uri $asset.url `
                -Headers $downloadHeaders `
                -OutFile $zip `
                -UseBasicParsing

            # --------------------------------------------------
            # Verify SHA-256
            # --------------------------------------------------

            Write-Status "Verifying downloaded archive..."

            if ($asset.digest -and $asset.digest -match '^sha256:([a-fA-F0-9]{64})$') {

                $expectedHash = $Matches[1].ToLowerInvariant()
                $actualHash = (Get-FileHash -Path $zip -Algorithm SHA256).Hash.ToLowerInvariant()

                if ($actualHash -ne $expectedHash) {
                    throw "SHA-256 verification failed. Archive may be corrupted or modified."
                }

                Write-Host "==> SHA-256 verification successful." -ForegroundColor Green

            }
            elseif ($asset.digest) {
                throw "GitHub returned an unsupported or invalid asset digest."
            }
            else {
                Write-Warning "GitHub did not provide an asset digest. Skipping checksum verification."
            }

        }
        finally {

            # Release unmanaged SecureString memory
            if ($bstr -ne [IntPtr]::Zero) {
                [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
            }

            # Clear sensitive variables
            $token = $null
            $headers = $null
            $downloadHeaders = $null
            $sec = $null
        }

        # --------------------------------------------------
        # Validate and extract
        # --------------------------------------------------

        Write-Status "Checking archive contents..."

        Test-ArchivePaths -Archive $zip -Destination $stage

        Write-Status "Extracting installation files..."

        Expand-Archive -Path $zip -DestinationPath $stage -Force

        # Verify expected installer location
        if (-not (Test-Path $script -PathType Leaf)) {
            throw "install.ps1 not found at the root of the extracted archive."
        }

        # Mark successful extraction
        Set-Content -Path $marker -Value $rel.tag -NoNewline

        Write-Status "Extraction completed successfully."

        # Remove downloaded archive
        Remove-Item $zip -Force
    }

    # --------------------------------------------------
    # Prepare installer arguments
    # --------------------------------------------------

    $argsMap = @{}

    if ($OpenPorts.Count -gt 0) {
        $argsMap['OpenPorts'] = $OpenPorts
    }

    if ($CaProperty.Count -gt 0) {
        $argsMap['CaProperty'] = $CaProperty
    }

    if ($SkipConfig) {
        $argsMap['SkipConfig'] = $true
    }

    if ($SkipFeatures) {
        $argsMap['SkipFeatures'] = $true
    }

    # --------------------------------------------------
    # Execute installer
    # --------------------------------------------------

    Write-Status "Starting installation..."

    Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force

    & $script @argsMap

    if (-not $?) {
        throw "Installation script reported failure."
    }

    # --------------------------------------------------
    # Successful installation
    # --------------------------------------------------

    Write-Host ""
    Write-Host "SUCCESS: Installation completed successfully." -ForegroundColor Green

    Write-Status "Cleaning up staging files..."

    if (Test-Path $stage) {
        Remove-Item $stage -Recurse -Force
    }

    Write-Host "==> Cleanup completed." -ForegroundColor Green

}
catch {

    Write-Host ""
    Write-Host "ERROR: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host ""

    if (Test-Path $stage) {
        Write-Host "Staging files preserved at: $stage" -ForegroundColor Yellow
    }

    exit 1
}
