[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$BaseUrl,
    [string]$Dest = 'C:\tool',
    [string]$LogPath = 'C:\Windows\Temp\install-drivers.log',
    [string]$TempRoot,
    [int]$RetryCount = 3
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$BaseUrl = $BaseUrl.TrimEnd('/')
if ([string]::IsNullOrWhiteSpace($TempRoot)) {
    $TempRoot = Join-Path $env:SystemRoot 'Temp'
}
$FailureFile = Join-Path $TempRoot 'install-drivers-failed.txt'
$StageRoot = Join-Path $TempRoot 'iventoy-tool-stage'
$ZipPath = Join-Path $StageRoot 'tool.zip'
$HashPath = Join-Path $StageRoot 'tool.zip.sha256'
$ExtractRoot = Join-Path $StageRoot 'extract'
$BackupRoot = Join-Path $TempRoot ('iventoy-tool-backup-' + $PID)
$CeoFolderName = 'Drvceo_Win10_Win11_x64_Lite'
$CurlExe = Join-Path $env:SystemRoot 'System32\curl.exe'
$Utf8NoBom = New-Object -TypeName System.Text.UTF8Encoding -ArgumentList $false
$Ascii = [System.Text.Encoding]::ASCII

$LogDirectory = [System.IO.Path]::GetDirectoryName($LogPath)
if (-not [string]::IsNullOrEmpty($LogDirectory)) {
    [void][System.IO.Directory]::CreateDirectory($LogDirectory)
}

function Write-Log {
    param([string]$Message)
    $line = '[{0}] {1}{2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message, [Environment]::NewLine
    [System.IO.File]::AppendAllText($LogPath, $line, $Utf8NoBom)
    Write-Host $line -NoNewline
}

function Remove-PathQuietly {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) {
        return
    }
    try {
        Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction Stop
    }
    catch {
        Write-Log ('cleanup warning for {0}: {1}' -f $Path, $_.Exception.Message)
    }
}

function Assert-NonEmptyFile {
    param(
        [string]$Path,
        [string]$Label
    )
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw ('{0} is missing: {1}' -f $Label, $Path)
    }
    $length = (Get-Item -LiteralPath $Path).Length
    if ($length -le 0) {
        throw ('{0} is empty: {1}' -f $Label, $Path)
    }
    Write-Log ('verified {0}: bytes={1}' -f $Label, $length)
}

function Invoke-Download {
    param(
        [string]$Url,
        [string]$OutFile,
        [int]$MaxSeconds = 1800
    )

    for ($attempt = 1; $attempt -le $RetryCount; $attempt++) {
        Remove-PathQuietly $OutFile
        Write-Log ('download {0}/{1}: {2}' -f $attempt, $RetryCount, $Url)

        $curlArgs = @(
            '--fail',
            '--silent',
            '--show-error',
            '--location',
            '--connect-timeout', '10',
            '--max-time', [string]$MaxSeconds,
            '--retry', '2',
            '--retry-delay', '3',
            '--write-out', 'http=%{http_code} bytes=%{size_download} time=%{time_total}s',
            '--output', $OutFile,
            $Url
        )

        $previousErrorAction = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            $curlOutput = & $CurlExe @curlArgs 2>&1
            $exitCode = $LASTEXITCODE
        }
        finally {
            $ErrorActionPreference = $previousErrorAction
        }

        foreach ($item in @($curlOutput)) {
            if ($null -ne $item -and [string]$item -ne '') {
                Write-Log ('curl: {0}' -f [string]$item)
            }
        }

        if ($exitCode -eq 0 -and (Test-Path -LiteralPath $OutFile -PathType Leaf)) {
            $size = (Get-Item -LiteralPath $OutFile).Length
            if ($size -gt 0) {
                Write-Log ('download complete: bytes={0}' -f $size)
                return
            }
            Write-Log 'download returned an empty file'
        }
        else {
            Write-Log ('download failed: curl exit={0}' -f $exitCode)
        }

        Remove-PathQuietly $OutFile
        if ($attempt -lt $RetryCount) {
            Start-Sleep -Seconds (5 * $attempt)
        }
    }

    throw ('download failed after {0} attempts: {1}' -f $RetryCount, $Url)
}

$oldToolMoved = $false
$installed = $false

try {
    if ($BaseUrl -notmatch '^https?://') {
        throw ('BaseUrl must start with http:// or https://: {0}' -f $BaseUrl)
    }
    if ($RetryCount -lt 1) {
        throw 'RetryCount must be at least 1'
    }
    if (-not (Test-Path -LiteralPath $CurlExe -PathType Leaf)) {
        throw ('curl.exe not found: {0}' -f $CurlExe)
    }

    Remove-PathQuietly $FailureFile
    Remove-PathQuietly $StageRoot
    Remove-PathQuietly $BackupRoot
    [void][System.IO.Directory]::CreateDirectory($StageRoot)

    Write-Log '=== install-drivers begin ==='
    Write-Log ('base = {0}' -f $BaseUrl)
    Write-Log ('dest = {0}' -f $Dest)

    Invoke-Download ($BaseUrl + '/tool.zip') $ZipPath 1800
    Invoke-Download ($BaseUrl + '/tool.zip.sha256') $HashPath 120

    $hashText = [System.IO.File]::ReadAllText($HashPath, $Ascii).Trim()
    if ([string]::IsNullOrEmpty($hashText)) {
        throw 'tool.zip.sha256 is empty'
    }
    $expectedHash = ($hashText -split '\s+')[0].ToLowerInvariant()
    if ($expectedHash -notmatch '^[0-9a-f]{64}$') {
        throw ('invalid SHA-256 value in tool.zip.sha256: {0}' -f $expectedHash)
    }

    $actualHash = (Get-FileHash -LiteralPath $ZipPath -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actualHash -ne $expectedHash) {
        throw ('SHA-256 mismatch: expected={0} actual={1}' -f $expectedHash, $actualHash)
    }
    Write-Log ('SHA-256 OK: {0}' -f $actualHash)

    Write-Log 'extracting tool.zip to staging directory'
    [void][System.IO.Directory]::CreateDirectory($ExtractRoot)
    Expand-Archive -LiteralPath $ZipPath -DestinationPath $ExtractRoot -Force

    $stagedCeoDir = Join-Path $ExtractRoot $CeoFolderName
    $stagedStartBat = Join-Path $stagedCeoDir 'start.bat'
    $stagedDrvCeo = Join-Path $stagedCeoDir 'DrvCeo.exe'
    Assert-NonEmptyFile $stagedStartBat 'start.bat'
    Assert-NonEmptyFile $stagedDrvCeo 'DrvCeo.exe'

    if (Test-Path -LiteralPath $Dest) {
        Write-Log ('moving existing destination to {0}' -f $BackupRoot)
        Move-Item -LiteralPath $Dest -Destination $BackupRoot -ErrorAction Stop
        $oldToolMoved = $true
    }

    Move-Item -LiteralPath $ExtractRoot -Destination $Dest -ErrorAction Stop
    $installed = $true
    Write-Log ('installed verified tool folder to {0}' -f $Dest)

    if ($oldToolMoved) {
        Remove-PathQuietly $BackupRoot
        $oldToolMoved = $false
    }

    $finalCeoDir = Join-Path $Dest $CeoFolderName
    $cmdExe = Join-Path $env:SystemRoot 'System32\cmd.exe'
    $process = Start-Process -FilePath $cmdExe -ArgumentList '/c', 'start.bat' -WorkingDirectory $finalCeoDir -PassThru
    Write-Log ('launched start.bat, pid={0}' -f $process.Id)
    Write-Log '=== install-drivers end ==='
    exit 0
}
catch {
    $message = $_.Exception.Message
    Write-Log ('!! install-drivers failed: {0}' -f $message)

    if ($oldToolMoved -and -not (Test-Path -LiteralPath $Dest) -and (Test-Path -LiteralPath $BackupRoot)) {
        try {
            Move-Item -LiteralPath $BackupRoot -Destination $Dest -ErrorAction Stop
            Write-Log 'restored previous tool folder'
            $oldToolMoved = $false
        }
        catch {
            Write-Log ('restore failed; previous tool remains at {0}' -f $BackupRoot)
        }
    }

    [System.IO.File]::WriteAllText($FailureFile, ($message + [Environment]::NewLine), $Utf8NoBom)
    exit 1
}
finally {
    Remove-PathQuietly $StageRoot
    if ($installed -or -not $oldToolMoved) {
        Remove-PathQuietly $BackupRoot
    }
}
