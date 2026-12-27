[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
param(
    [string]$LogPath = 'C:\Windows\Temp\disable-builtin-administrator.log',
    [switch]$DisableAutoLogon,
    [switch]$AllowNoOtherAdmin
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
$Utf8NoBom = New-Object -TypeName System.Text.UTF8Encoding -ArgumentList $false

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

function Get-RegistryValue {
    param(
        [string]$Path,
        [string]$Name
    )
    $item = Get-ItemProperty -LiteralPath $Path -ErrorAction SilentlyContinue
    if ($null -eq $item) {
        return $null
    }
    $property = $item.PSObject.Properties[$Name]
    if ($null -eq $property) {
        return $null
    }
    return $property.Value
}

function Get-OtherEnabledLocalAdministrators {
    param([string]$BuiltinSid)

    $adminGroups = @(
        Get-LocalGroup | Where-Object { $_.SID.Value -eq 'S-1-5-32-544' }
    )
    if ($adminGroups.Count -ne 1) {
        throw 'Unable to identify the local Administrators group.'
    }

    $localUsersBySid = @{}
    foreach ($user in @(Get-LocalUser)) {
        $localUsersBySid[$user.SID.Value] = $user
    }

    $members = @(
        Get-LocalGroupMember -Group $adminGroups[0].Name -ErrorAction SilentlyContinue
    )
    $otherAdmins = @()
    foreach ($member in $members) {
        if ($null -eq $member.SID) {
            continue
        }
        $memberSid = $member.SID.Value
        if ($memberSid -eq $BuiltinSid -or -not $localUsersBySid.ContainsKey($memberSid)) {
            continue
        }
        $candidate = $localUsersBySid[$memberSid]
        if ($candidate.Enabled) {
            $otherAdmins += $candidate.Name
        }
    }

    return @($otherAdmins | Sort-Object -Unique)
}

try {
    $currentIdentity = [System.Security.Principal.WindowsIdentity]::GetCurrent()
    $currentPrincipal = New-Object -TypeName System.Security.Principal.WindowsPrincipal -ArgumentList $currentIdentity
    if (-not $currentPrincipal.IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw 'This script must be run from an elevated PowerShell session.'
    }

    Import-Module Microsoft.PowerShell.LocalAccounts -ErrorAction Stop

    $builtinAccounts = @(
        Get-LocalUser | Where-Object { $_.SID.Value.EndsWith('-500') }
    )
    if ($builtinAccounts.Count -ne 1) {
        throw ('Expected exactly one built-in local Administrator account, found {0}.' -f $builtinAccounts.Count)
    }

    $builtinAdmin = $builtinAccounts[0]
    $builtinSid = $builtinAdmin.SID.Value
    Write-Log ('target account: {0} ({1})' -f $builtinAdmin.Name, $builtinSid)

    if ($builtinAdmin.Enabled) {
        if ($AllowNoOtherAdmin) {
            Write-Warning 'Skipping the other-local-administrator safety check because -AllowNoOtherAdmin was specified.'
        }
        else {
            $otherAdmins = @(Get-OtherEnabledLocalAdministrators -BuiltinSid $builtinSid)
            if ($otherAdmins.Count -eq 0) {
                throw 'Refusing to disable the last enabled local administrator. Create another local administrator first, or use -AllowNoOtherAdmin after confirming recovery access.'
            }
            Write-Log ('other enabled local administrators: {0}' -f ($otherAdmins -join ', '))
        }

        if ($currentIdentity.User.Value -eq $builtinSid) {
            Write-Warning 'The current session belongs to the built-in Administrator. The session remains active, but the account cannot be used for a future logon.'
        }
    }
    else {
        Write-Log 'The built-in Administrator account is already disabled.'
    }

    $winlogonPath = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
    $autoAdminLogon = Get-RegistryValue -Path $winlogonPath -Name 'AutoAdminLogon'
    $defaultUserName = Get-RegistryValue -Path $winlogonPath -Name 'DefaultUserName'
    $defaultUserLeaf = $null
    if (-not [string]::IsNullOrWhiteSpace([string]$defaultUserName)) {
        $defaultUserLeaf = ([string]$defaultUserName -split '[\\/]')[-1]
    }
    $autoLogonTargetsBuiltin = (
        $autoAdminLogon -eq '1' -and
        $defaultUserLeaf -and
        $defaultUserLeaf -ieq $builtinAdmin.Name
    )

    if ($DisableAutoLogon -and $autoLogonTargetsBuiltin) {
        if ($PSCmdlet.ShouldProcess($winlogonPath, 'Disable Windows AutoLogon for the built-in Administrator account')) {
            Set-ItemProperty -LiteralPath $winlogonPath -Name AutoAdminLogon -Value '0' -Type String -ErrorAction Stop
            if ($null -ne (Get-RegistryValue -Path $winlogonPath -Name 'DefaultPassword')) {
                Remove-ItemProperty -LiteralPath $winlogonPath -Name DefaultPassword -ErrorAction Stop
            }
            Write-Log 'Disabled Windows AutoLogon and removed DefaultPassword.'
        }
    }
    elseif ($autoLogonTargetsBuiltin) {
        Write-Warning ('Windows AutoLogon still targets {0}. Use -DisableAutoLogon before rebooting, or clear AutoAdminLogon manually.' -f $builtinAdmin.Name)
    }

    if ($builtinAdmin.Enabled) {
        if ($PSCmdlet.ShouldProcess($builtinAdmin.Name, 'Disable built-in local Administrator account')) {
            Disable-LocalUser -Name $builtinAdmin.Name -ErrorAction Stop
            Write-Log ('Disabled built-in local Administrator account: {0}' -f $builtinAdmin.Name)
        }
    }

    exit 0
}
catch {
    $message = $_.Exception.Message
    Write-Log ('FAILED: {0}' -f $message)
    [Console]::Error.WriteLine('ERROR: ' + $message)
    exit 1
}
