[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$IVentoyRoot,
    [string]$ToolDir,
    [switch]$RestartIventoy
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$RepoRoot = Split-Path -Parent $PSScriptRoot
$IVentoyRoot = (Resolve-Path -LiteralPath $IVentoyRoot).Path
if ([string]::IsNullOrWhiteSpace($ToolDir)) {
    $ToolDir = Join-Path $IVentoyRoot 'user\deploy\tool'
}
$ToolDir = (Resolve-Path -LiteralPath $ToolDir).Path

$DeployDir = Join-Path $IVentoyRoot 'user\deploy'
$ScriptsDir = Join-Path $IVentoyRoot 'user\scripts'
$UnattendSource = Join-Path $RepoRoot 'unattend.xml'
$CmdSource = Join-Path $RepoRoot 'user\deploy\install-drivers.cmd'
$PsSource = Join-Path $RepoRoot 'user\deploy\install-drivers.ps1'
$AdminDisableSource = Join-Path $RepoRoot 'scripts\disable-builtin-administrator.ps1'
$ToolScriptsDir = Join-Path $ToolDir 'scripts'
$AdminDisableTarget = Join-Path $ToolScriptsDir 'disable-builtin-administrator.ps1'
$ZipPath = Join-Path $DeployDir 'tool.zip'
$ZipTemp = Join-Path $DeployDir 'tool.zip.tmp'
$HashPath = Join-Path $DeployDir 'tool.zip.sha256'
$Ascii = [System.Text.Encoding]::ASCII

function Assert-AsciiFile {
    param([string]$Path)
    $bytes = [System.IO.File]::ReadAllBytes($Path)
    if ($bytes.Length -eq 0) {
        throw ('Required file is empty: {0}' -f $Path)
    }
    foreach ($byte in $bytes) {
        if ($byte -gt 127) {
            throw ('File contains non-ASCII bytes: {0}' -f $Path)
        }
    }
}

function Get-Sha256 {
    param([string]$Path)
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

if (-not (Test-Path -LiteralPath $IVentoyRoot -PathType Container)) {
    throw ('IVentoyRoot is not a directory: {0}' -f $IVentoyRoot)
}
foreach ($source in @($UnattendSource, $CmdSource, $PsSource, $AdminDisableSource)) {
    if (-not (Test-Path -LiteralPath $source -PathType Leaf)) {
        throw ('Required repository file is missing: {0}' -f $source)
    }
}
Assert-AsciiFile $CmdSource
Assert-AsciiFile $PsSource
Assert-AsciiFile $AdminDisableSource

$xmlBytes = [System.IO.File]::ReadAllBytes($UnattendSource)
if ($xmlBytes.Length -lt 3 -or $xmlBytes[0] -ne 0xEF -or $xmlBytes[1] -ne 0xBB -or $xmlBytes[2] -ne 0xBF) {
    throw 'unattend.xml must be UTF-8 with BOM'
}
try {
    [void]([xml]([System.IO.File]::ReadAllText($UnattendSource, [System.Text.Encoding]::UTF8)))
}
catch {
    throw ('unattend.xml is not valid XML: {0}' -f $_.Exception.Message)
}

[void][System.IO.Directory]::CreateDirectory($ToolScriptsDir)
$adminSourceFull = [System.IO.Path]::GetFullPath($AdminDisableSource)
$adminTargetFull = [System.IO.Path]::GetFullPath($AdminDisableTarget)
if (-not [string]::Equals($adminSourceFull, $adminTargetFull, [System.StringComparison]::OrdinalIgnoreCase)) {
    [System.IO.File]::Copy($AdminDisableSource, $AdminDisableTarget, $true)
}
$adminSourceHash = Get-Sha256 $AdminDisableSource
$adminTargetHash = Get-Sha256 $AdminDisableTarget
if ($adminSourceHash -ne $adminTargetHash) {
    throw ('Copy verification failed: {0}' -f $AdminDisableTarget)
}
Write-Host ('Synced disable-builtin-administrator.ps1 to {0}' -f $AdminDisableTarget)

$toolFiles = @(Get-ChildItem -LiteralPath $ToolDir -Recurse -Force -File)
if ($toolFiles.Count -eq 0) {
    throw ('ToolDir is empty: {0}' -f $ToolDir)
}

$invalidNames = @()
foreach ($file in $toolFiles) {
    $relative = $file.FullName.Substring($ToolDir.Length + 1).Replace('\', '/')
    if ($relative -notmatch '^[A-Za-z0-9._/-]+$') {
        $invalidNames += $relative
    }
}
if ($invalidNames.Count -gt 0) {
    throw ('Tool filenames must be ASCII without spaces. Invalid entries:' + [Environment]::NewLine + ($invalidNames -join [Environment]::NewLine))
}

[void][System.IO.Directory]::CreateDirectory($DeployDir)
[void][System.IO.Directory]::CreateDirectory($ScriptsDir)
if (Test-Path -LiteralPath $ZipTemp) {
    Remove-Item -LiteralPath $ZipTemp -Force
}

Write-Host ('Packing {0} files from {1}' -f $toolFiles.Count, $ToolDir)
Add-Type -AssemblyName System.IO.Compression.FileSystem
try {
    [System.IO.Compression.ZipFile]::CreateFromDirectory(
        $ToolDir,
        $ZipTemp,
        [System.IO.Compression.CompressionLevel]::Optimal,
        $false
    )
    if (Test-Path -LiteralPath $ZipPath) {
        Remove-Item -LiteralPath $ZipPath -Force
    }
    Move-Item -LiteralPath $ZipTemp -Destination $ZipPath -ErrorAction Stop
}
finally {
    if (Test-Path -LiteralPath $ZipTemp) {
        Remove-Item -LiteralPath $ZipTemp -Force -ErrorAction SilentlyContinue
    }
}

$zipHash = Get-Sha256 $ZipPath
[System.IO.File]::WriteAllText($HashPath, ($zipHash + '  tool.zip' + [Environment]::NewLine), $Ascii)

$copies = @(
    @{ Source = $UnattendSource; Dest = (Join-Path $ScriptsDir 'unattend.xml') },
    @{ Source = $CmdSource; Dest = (Join-Path $DeployDir 'install-drivers.cmd') },
    @{ Source = $PsSource; Dest = (Join-Path $DeployDir 'install-drivers.ps1') }
)
foreach ($copy in $copies) {
    [System.IO.File]::Copy($copy.Source, $copy.Dest, $true)
    $sourceHash = Get-Sha256 $copy.Source
    $destHash = Get-Sha256 $copy.Dest
    if ($sourceHash -ne $destHash) {
        throw ('Copy verification failed: {0}' -f $copy.Dest)
    }
}

$oldManifest = Join-Path $DeployDir 'tool_files.txt'
if (Test-Path -LiteralPath $oldManifest) {
    Remove-Item -LiteralPath $oldManifest -Force
    Write-Host 'Removed obsolete tool_files.txt'
}

Write-Host ('Created {0} ({1:N0} bytes)' -f $ZipPath, (Get-Item -LiteralPath $ZipPath).Length)
Write-Host ('Wrote SHA-256: {0}' -f $zipHash)
Write-Host ('Published unattend.xml: {0} bytes' -f (Get-Item -LiteralPath (Join-Path $ScriptsDir 'unattend.xml')).Length)

if ($RestartIventoy) {
    $exePath = $null
    foreach ($name in @('iVentoy_64.exe', 'iVentoy.exe')) {
        $candidate = Join-Path $IVentoyRoot $name
        if (Test-Path -LiteralPath $candidate -PathType Leaf) {
            $exePath = $candidate
            break
        }
    }
    if ($null -eq $exePath) {
        throw ('Cannot find iVentoy_64.exe or iVentoy.exe under {0}' -f $IVentoyRoot)
    }

    $running = @(Get-Process -Name 'iVentoy*' -ErrorAction SilentlyContinue | Where-Object {
        try {
            $processPath = $_.Path
            $processPath -and $processPath.StartsWith($IVentoyRoot, [System.StringComparison]::OrdinalIgnoreCase)
        }
        catch {
            $false
        }
    })
    foreach ($process in $running) {
        Write-Host ('Stopping {0} (pid={1})' -f $process.ProcessName, $process.Id)
        Stop-Process -Id $process.Id -Force -ErrorAction Stop
    }
    if ($running.Count -gt 0) {
        Start-Sleep -Seconds 2
    }

    Start-Process -FilePath $exePath -WorkingDirectory $IVentoyRoot
    Write-Host ('Started {0}' -f $exePath)
}
else {
    Write-Host 'iVentoy was not restarted. Restart it manually so the answer file cache is reloaded.'
}
