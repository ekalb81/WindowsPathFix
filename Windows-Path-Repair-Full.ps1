<#
.SYNOPSIS
    Conservatively preview and repair Windows PATH environment variables.

.DESCRIPTION
    The script preserves PATH precedence, removes duplicate entries, and can add
    a small, verified set of well-known Windows directories. It does not change
    either PATH scope unless -Apply is supplied. Missing entries are retained by
    default because a disconnected drive or network share can be valid later.
#>

[CmdletBinding()]
param(
    [switch]$Apply,
    [switch]$DryRun,
    [switch]$SystemPathOnly,
    [switch]$UserPathOnly,
    [switch]$SkipBackup,
    [switch]$AllowNoBackup,
    [switch]$RemoveMissingEntries,
    [switch]$AllowEmptyPath,
    [switch]$AllowLongPath,
    [switch]$AddKnownToolPaths,
    [switch]$ShowFoundTools,
    [string]$RestoreBackup,
    [string]$AddDirectory,
    [ValidateSet('User', 'System')][string]$PathScope,
    [switch]$NoExecute
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-NormalizedPathKey {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$PathEntry)

    $expanded = [Environment]::ExpandEnvironmentVariables($PathEntry.Trim()).Replace('/', '\')
    if ($expanded -notmatch '^[A-Za-z]:\\$') {
        $expanded = $expanded.TrimEnd('\\')
    }

    return $expanded
}

function Split-PathEntries {
    [CmdletBinding()]
    param([AllowEmptyString()][string]$PathValue)

    if ([string]::IsNullOrWhiteSpace($PathValue)) {
        return @()
    }

    return @($PathValue -split ';' | Where-Object {
        -not [string]::IsNullOrWhiteSpace($_)
    } | ForEach-Object {
        $_.Trim()
    })
}

function Test-PathEntryExists {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$PathEntry)

    try {
        $expanded = [Environment]::ExpandEnvironmentVariables($PathEntry.Trim())
        return Test-Path -LiteralPath $expanded -PathType Container -ErrorAction Stop
    }
    catch {
        return $false
    }
}

function Merge-PathEntries {
    [CmdletBinding()]
    param(
        [string[]]$CurrentEntries = @(),
        [string[]]$ApprovedAdditions = @(),
        [switch]$RemoveMissingEntries
    )

    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $entries = New-Object 'System.Collections.Generic.List[string]'
    $added = New-Object 'System.Collections.Generic.List[string]'
    $duplicatesRemoved = New-Object 'System.Collections.Generic.List[string]'
    $missingEntriesRetained = New-Object 'System.Collections.Generic.List[string]'
    $missingEntriesRemoved = New-Object 'System.Collections.Generic.List[string]'
    $rejectedAdditions = New-Object 'System.Collections.Generic.List[string]'

    foreach ($entry in $CurrentEntries) {
        if ([string]::IsNullOrWhiteSpace($entry)) {
            continue
        }

        $trimmed = $entry.Trim()
        $key = Get-NormalizedPathKey -PathEntry $trimmed
        if (-not $seen.Add($key)) {
            [void]$duplicatesRemoved.Add($trimmed)
            continue
        }

        if (Test-PathEntryExists -PathEntry $trimmed) {
            [void]$entries.Add($trimmed)
        }
        elseif ($RemoveMissingEntries) {
            [void]$missingEntriesRemoved.Add($trimmed)
        }
        else {
            [void]$entries.Add($trimmed)
            [void]$missingEntriesRetained.Add($trimmed)
        }
    }

    foreach ($entry in $ApprovedAdditions) {
        if ([string]::IsNullOrWhiteSpace($entry)) {
            continue
        }

        $trimmed = $entry.Trim()
        if (-not (Test-PathEntryExists -PathEntry $trimmed)) {
            [void]$rejectedAdditions.Add($trimmed)
            continue
        }

        $key = Get-NormalizedPathKey -PathEntry $trimmed
        if ($seen.Add($key)) {
            [void]$entries.Add($trimmed)
            [void]$added.Add($trimmed)
        }
        else {
            [void]$duplicatesRemoved.Add($trimmed)
        }
    }

    return [pscustomobject]@{
        Entries                = @($entries)
        Added                  = @($added)
        DuplicatesRemoved      = @($duplicatesRemoved)
        MissingEntriesRetained = @($missingEntriesRetained)
        MissingEntriesRemoved  = @($missingEntriesRemoved)
        RejectedAdditions      = @($rejectedAdditions)
    }
}

function Get-PathChange {
    [CmdletBinding()]
    param(
        [string[]]$CurrentEntries = @(),
        [string[]]$ProposedEntries = @()
    )

    $currentKeys = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $proposedKeys = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($entry in $CurrentEntries) {
        if (-not [string]::IsNullOrWhiteSpace($entry)) {
            [void]$currentKeys.Add((Get-NormalizedPathKey -PathEntry $entry))
        }
    }
    foreach ($entry in $ProposedEntries) {
        if (-not [string]::IsNullOrWhiteSpace($entry)) {
            [void]$proposedKeys.Add((Get-NormalizedPathKey -PathEntry $entry))
        }
    }

    return [pscustomobject]@{
        Added = @($ProposedEntries | Where-Object {
            -not $currentKeys.Contains((Get-NormalizedPathKey -PathEntry $_))
        })
        Removed = @($CurrentEntries | Where-Object {
            -not $proposedKeys.Contains((Get-NormalizedPathKey -PathEntry $_))
        })
    }
}

function Get-VerifiedDirectoryCandidates {
    [CmdletBinding()]
    param([switch]$IncludeKnownToolPaths)

    $machine = @(
        "$env:SystemRoot\System32",
        "$env:SystemRoot",
        "$env:SystemRoot\System32\Wbem",
        "$env:SystemRoot\System32\WindowsPowerShell\v1.0",
        "$env:SystemRoot\System32\OpenSSH"
    )
    $user = @(
        "$env:LOCALAPPDATA\Microsoft\WindowsApps"
    )

    if ($IncludeKnownToolPaths) {
        $machine += @(
            "$env:ProgramData\chocolatey\bin",
            "$env:ProgramFiles\PowerShell\7",
            "$env:ProgramFiles\dotnet",
            "$env:ProgramFiles\Git\cmd",
            "$env:ProgramFiles\nodejs"
        )
        $user += @(
            "$env:USERPROFILE\.dotnet\tools",
            "$env:APPDATA\npm",
            "$env:USERPROFILE\scoop\shims"
        )
    }

    return [pscustomobject]@{
        Machine = @($machine | Where-Object { Test-PathEntryExists -PathEntry $_ })
        User    = @($user | Where-Object { Test-PathEntryExists -PathEntry $_ })
    }
}

function Test-IsAdministrator {
    [CmdletBinding()]
    param()

    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Save-PathBackup {
    [CmdletBinding()]
    param(
        [AllowEmptyString()][string]$MachinePath,
        [AllowEmptyString()][string]$UserPath
    )

    $backupDir = Join-Path -Path $env:USERPROFILE -ChildPath 'PathBackups'
    New-Item -ItemType Directory -Path $backupDir -Force | Out-Null
    $backupPath = Join-Path -Path $backupDir -ChildPath ("PATH-backup-{0}.json" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
    [pscustomobject]@{
        SchemaVersion = 1
        CreatedAt     = (Get-Date).ToString('o')
        MachinePath   = $MachinePath
        UserPath      = $UserPath
    } | ConvertTo-Json | Set-Content -LiteralPath $backupPath -Encoding UTF8
    return $backupPath
}

function Read-PathBackup {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "Backup file not found: $Path"
    }

    try {
        $backup = Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json
    }
    catch {
        throw "Backup file is not valid JSON: $Path"
    }

    if ($backup.SchemaVersion -ne 1 -or -not ($backup.PSObject.Properties.Name -contains 'MachinePath') -or -not ($backup.PSObject.Properties.Name -contains 'UserPath')) {
        throw "Backup file does not use the supported PATH backup schema: $Path"
    }

    return $backup
}

function New-RestorePathPlan {
    [CmdletBinding()]
    param([AllowEmptyString()][string]$PathValue)

    return [pscustomobject]@{
        Entries                = Split-PathEntries -PathValue $PathValue
        Added                  = @()
        DuplicatesRemoved      = @()
        MissingEntriesRetained = @()
        MissingEntriesRemoved  = @()
        RejectedAdditions      = @()
    }
}

function Test-PathValueSafety {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][ValidateSet('Machine', 'User')][string]$Scope,
        [AllowEmptyString()][string]$PathValue,
        [switch]$AllowEmpty,
        [switch]$AllowLong
    )

    if ([string]::IsNullOrEmpty($PathValue) -and -not $AllowEmpty) {
        throw "The proposed $Scope PATH is empty. Refusing to delete it without -AllowEmptyPath."
    }
    if ($PathValue.Length -gt 32767) {
        throw "The proposed $Scope PATH is $($PathValue.Length) characters, which exceeds the 32,767-character Windows environment-variable limit."
    }
    if ($PathValue.Length -gt 2048 -and -not $AllowLong) {
        throw "The proposed $Scope PATH is $($PathValue.Length) characters. Review it and supply -AllowLongPath only if the longer value is required."
    }
    if ($PathValue.Length -gt 2048) {
        Write-Warning "The proposed $Scope PATH is $($PathValue.Length) characters; some Windows tooling handles persistent PATH values poorly at this size."
    }
}

function Set-TargetPath {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][ValidateSet('Machine', 'User')][string]$Scope,
        [AllowEmptyString()][string]$PathValue
    )

    [Environment]::SetEnvironmentVariable('Path', $PathValue, $Scope)
}

function Assert-TargetPath {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][ValidateSet('Machine', 'User')][string]$Scope,
        [AllowEmptyString()][string]$ExpectedValue
    )

    $actualValue = [Environment]::GetEnvironmentVariable('Path', $Scope)
    if (-not [string]::Equals($actualValue, $ExpectedValue, [StringComparison]::Ordinal)) {
        throw "Read-back verification failed for the $Scope PATH."
    }
}

function Invoke-PathUpdate {
    [CmdletBinding()]
    param(
        [switch]$UpdateMachine,
        [switch]$UpdateUser,
        [AllowEmptyString()][string]$OriginalMachinePath,
        [AllowEmptyString()][string]$OriginalUserPath,
        [AllowEmptyString()][string]$NewMachinePath,
        [AllowEmptyString()][string]$NewUserPath,
        [scriptblock]$SetPathAction = {
            param($Scope, $PathValue)
            Set-TargetPath -Scope $Scope -PathValue $PathValue
        },
        [scriptblock]$AssertPathAction = {
            param($Scope, $ExpectedValue)
            Assert-TargetPath -Scope $Scope -ExpectedValue $ExpectedValue
        }
    )

    $machineWritten = $false
    $userWritten = $false
    try {
        if ($UpdateMachine) {
            & $SetPathAction 'Machine' $NewMachinePath
            $machineWritten = $true
            & $AssertPathAction 'Machine' $NewMachinePath
        }
        if ($UpdateUser) {
            & $SetPathAction 'User' $NewUserPath
            $userWritten = $true
            & $AssertPathAction 'User' $NewUserPath
        }
    }
    catch {
        $writeError = $_
        Write-Error "PATH update failed: $($writeError.Exception.Message). Attempting rollback." -ErrorAction Continue
        $rollbackFailures = @()
        if ($machineWritten) {
            try {
                & $SetPathAction 'Machine' $OriginalMachinePath
                & $AssertPathAction 'Machine' $OriginalMachinePath
            }
            catch { $rollbackFailures += "Machine: $($_.Exception.Message)" }
        }
        if ($userWritten) {
            try {
                & $SetPathAction 'User' $OriginalUserPath
                & $AssertPathAction 'User' $OriginalUserPath
            }
            catch { $rollbackFailures += "User: $($_.Exception.Message)" }
        }
        if ($rollbackFailures.Count -gt 0) {
            throw "PATH update and rollback failed. Restore the backup manually. Rollback errors: $($rollbackFailures -join '; ')"
        }
        throw 'PATH update failed and all changes made by this run were rolled back.'
    }
}

function Write-PathPlan {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Scope,
        [Parameter(Mandatory = $true)]$Plan,
        [Parameter(Mandatory = $true)][string[]]$CurrentEntries
    )

    $change = Get-PathChange -CurrentEntries $CurrentEntries -ProposedEntries $Plan.Entries
    Write-Host "`n$Scope PATH preview" -ForegroundColor Cyan
    Write-Host "  Add: $($change.Added.Count)" -ForegroundColor Green
    $change.Added | ForEach-Object { Write-Host "    + $_" -ForegroundColor Green }
    Write-Host "  Remove duplicates: $($Plan.DuplicatesRemoved.Count)" -ForegroundColor Yellow
    $Plan.DuplicatesRemoved | ForEach-Object { Write-Host "    - $_ (duplicate)" -ForegroundColor Yellow }
    Write-Host "  Retain currently unreachable: $($Plan.MissingEntriesRetained.Count)" -ForegroundColor DarkYellow
    $Plan.MissingEntriesRetained | ForEach-Object { Write-Host "    ? $_" -ForegroundColor DarkYellow }
    Write-Host "  Remove missing: $($Plan.MissingEntriesRemoved.Count)" -ForegroundColor Yellow
    $Plan.MissingEntriesRemoved | ForEach-Object { Write-Host "    - $_ (missing)" -ForegroundColor Yellow }
    if ($Plan.RejectedAdditions.Count -gt 0) {
        Write-Host "  Skipped unavailable additions: $($Plan.RejectedAdditions.Count)" -ForegroundColor DarkYellow
    }
    Write-Host "  Result entries: $($Plan.Entries.Count)" -ForegroundColor White
}

function New-PathAdditionPlan {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Directory,
        [Parameter(Mandatory = $true)][ValidateSet('User', 'System')][string]$Scope,
        [AllowEmptyString()][string]$CurrentPath
    )

    if (-not (Test-Path -LiteralPath $Directory -PathType Container)) {
        throw "Directory not found: $Directory"
    }

    $resolvedDirectory = (Resolve-Path -LiteralPath $Directory -ErrorAction Stop).Path.TrimEnd('\')
    if ($resolvedDirectory -match '^[A-Za-z]:$') {
        $resolvedDirectory += '\'
    }

    return [pscustomobject]@{
        Scope = $Scope
        Directory = $resolvedDirectory
        CurrentEntries = @(Split-PathEntries -PathValue $CurrentPath)
        Plan = Merge-PathEntries -CurrentEntries (Split-PathEntries -PathValue $CurrentPath) -ApprovedAdditions @($resolvedDirectory)
    }
}

function Invoke-AddDirectoryToPath {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Directory,
        [Parameter(Mandatory = $true)][ValidateSet('User', 'System')][string]$Scope,
        [switch]$Apply
    )

    $environmentScope = if ($Scope -eq 'System') { 'Machine' } else { 'User' }
    if ($Apply -and $Scope -eq 'System' -and -not (Test-IsAdministrator)) {
        $scriptPath = $MyInvocation.ScriptName
        if ([string]::IsNullOrWhiteSpace($scriptPath)) {
            $scriptPath = $PSCommandPath
        }
        $argumentList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $scriptPath, '-AddDirectory', $Directory, '-PathScope', $Scope, '-Apply')
        Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $argumentList | Out-Null
        Write-Host 'Administrator approval requested for the System PATH update.' -ForegroundColor Cyan
        return
    }

    $originalPath = [Environment]::GetEnvironmentVariable('Path', $environmentScope)
    $addition = New-PathAdditionPlan -Directory $Directory -Scope $Scope -CurrentPath $originalPath
    $newPath = $addition.Plan.Entries -join ';'
    $change = Get-PathChange -CurrentEntries $addition.CurrentEntries -ProposedEntries $addition.Plan.Entries

    Write-Host "`n$Scope PATH directory addition" -ForegroundColor Green
    Write-Host "  Directory: $($addition.Directory)"
    Write-Host "  Add: $($change.Added.Count)"
    $change.Added | ForEach-Object { Write-Host "    + $_" -ForegroundColor Green }
    if ($change.Added.Count -eq 0) {
        Write-Host '  No change required; the directory is already present.' -ForegroundColor DarkYellow
        return
    }

    if (-not $Apply) {
        Write-Host "`nPreview only: no PATH value or backup file was changed. Re-run with -Apply to commit this addition." -ForegroundColor DarkYellow
        return
    }

    Test-PathValueSafety -Scope $environmentScope -PathValue $newPath -AllowLong:$false
    $machinePath = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    $backupPath = Save-PathBackup -MachinePath $machinePath -UserPath $userPath
    Write-Host "Backup saved to: $backupPath" -ForegroundColor Cyan
    Invoke-PathUpdate -UpdateMachine:($environmentScope -eq 'Machine') -UpdateUser:($environmentScope -eq 'User') `
        -OriginalMachinePath $machinePath -OriginalUserPath $userPath `
        -NewMachinePath $(if ($environmentScope -eq 'Machine') { $newPath } else { $machinePath }) `
        -NewUserPath $(if ($environmentScope -eq 'User') { $newPath } else { $userPath })
    Write-Host "`n$Scope PATH updated successfully. Open a new terminal to use the new value." -ForegroundColor Green
}

if ($NoExecute) {
    return
}

if ($AddDirectory) {
    if (-not $PathScope) {
        throw '-PathScope User or -PathScope System is required with -AddDirectory.'
    }
    if ($RestoreBackup -or $SystemPathOnly -or $UserPathOnly -or $RemoveMissingEntries -or $AddKnownToolPaths) {
        throw '-AddDirectory cannot be combined with repair, restore, or scope-selection switches.'
    }
    Invoke-AddDirectoryToPath -Directory $AddDirectory -Scope $PathScope -Apply:$Apply
    return
}

if ($SystemPathOnly -and $UserPathOnly) {
    throw 'Specify at most one of -SystemPathOnly and -UserPathOnly.'
}
if ($Apply -and $DryRun) {
    throw 'Use either -Apply or -DryRun; -DryRun is the default when -Apply is omitted.'
}
if ($Apply -and $SkipBackup -and -not $AllowNoBackup) {
    throw 'Backups are required for -Apply. Supply both -SkipBackup and -AllowNoBackup only when an external recovery mechanism is available.'
}
if ($RestoreBackup -and ($RemoveMissingEntries -or $AddKnownToolPaths)) {
    throw '-RestoreBackup cannot be combined with -RemoveMissingEntries or -AddKnownToolPaths.'
}

$updateMachine = -not $UserPathOnly
$updateUser = -not $SystemPathOnly
if ($Apply -and $updateMachine -and -not (Test-IsAdministrator)) {
    throw 'Updating the Machine PATH requires an elevated PowerShell session. No changes were made.'
}

$originalMachinePath = [Environment]::GetEnvironmentVariable('Path', 'Machine')
$originalUserPath = [Environment]::GetEnvironmentVariable('Path', 'User')
$currentMachineEntries = Split-PathEntries -PathValue $originalMachinePath
$currentUserEntries = Split-PathEntries -PathValue $originalUserPath

if ($RestoreBackup) {
    $backup = Read-PathBackup -Path $RestoreBackup
    $newMachinePath = [string]$backup.MachinePath
    $newUserPath = [string]$backup.UserPath
    $machinePlan = New-RestorePathPlan -PathValue $newMachinePath
    $userPlan = New-RestorePathPlan -PathValue $newUserPath
    $operation = 'restore'
}
else {
    $candidates = Get-VerifiedDirectoryCandidates -IncludeKnownToolPaths:$AddKnownToolPaths
    $machinePlan = Merge-PathEntries -CurrentEntries $currentMachineEntries -ApprovedAdditions $candidates.Machine -RemoveMissingEntries:$RemoveMissingEntries
    $userPlan = Merge-PathEntries -CurrentEntries $currentUserEntries -ApprovedAdditions $candidates.User -RemoveMissingEntries:$RemoveMissingEntries
    $newMachinePath = $machinePlan.Entries -join ';'
    $newUserPath = $userPlan.Entries -join ';'
    $operation = 'repair'
}

Write-Host "Windows PATH $operation - conservative preview" -ForegroundColor Green
if ($ShowFoundTools -and $AddKnownToolPaths -and -not $RestoreBackup) {
    Write-Host 'Verified well-known tool directories considered:' -ForegroundColor Cyan
    @($candidates.Machine + $candidates.User) | ForEach-Object { Write-Host "  $_" }
}
if ($updateMachine) { Write-PathPlan -Scope 'Machine' -Plan $machinePlan -CurrentEntries $currentMachineEntries }
if ($updateUser) { Write-PathPlan -Scope 'User' -Plan $userPlan -CurrentEntries $currentUserEntries }

if (-not $Apply) {
    Write-Host "`nPreview only: no environment variables or backup files were changed. Re-run with -Apply after reviewing this plan." -ForegroundColor DarkYellow
    return
}

if ($updateMachine) { Test-PathValueSafety -Scope Machine -PathValue $newMachinePath -AllowEmpty:$AllowEmptyPath -AllowLong:$AllowLongPath }
if ($updateUser) { Test-PathValueSafety -Scope User -PathValue $newUserPath -AllowEmpty:$AllowEmptyPath -AllowLong:$AllowLongPath }

if (-not $SkipBackup) {
    $backupPath = Save-PathBackup -MachinePath $originalMachinePath -UserPath $originalUserPath
    Write-Host "Pre-$operation backup saved to: $backupPath" -ForegroundColor Cyan
}

Invoke-PathUpdate -UpdateMachine:$updateMachine -UpdateUser:$updateUser `
    -OriginalMachinePath $originalMachinePath -OriginalUserPath $originalUserPath `
    -NewMachinePath $newMachinePath -NewUserPath $newUserPath

Write-Host "`nPATH $operation completed and read-back verification passed. Open a new terminal before using the new values." -ForegroundColor Green
