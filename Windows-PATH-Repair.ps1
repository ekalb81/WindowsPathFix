<#
.SYNOPSIS
    Compatibility entry point for Windows-Path-Repair-Full.ps1.

.DESCRIPTION
    This file remains for existing bookmarks. It forwards all arguments to the
    single conservative implementation and is preview-only unless -Apply is set.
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
    [string]$RestoreBackup
)

$canonicalScript = Join-Path -Path $PSScriptRoot -ChildPath 'Windows-Path-Repair-Full.ps1'
& $canonicalScript @PSBoundParameters
