<#
.SYNOPSIS
    Start an elevated, preview-only run of Windows-Path-Repair-Full.ps1.

.DESCRIPTION
    Receives the canonical script location as a bound -ScriptPath parameter and
    forwards it to the elevated PowerShell.exe process as a discrete argv token.
    The path is never concatenated into PowerShell command text, so a repository
    directory containing spaces, apostrophes, ampersands, parentheses, or
    non-ASCII characters is passed through unchanged.

    Elevation uses -Verb RunAs so the standard UAC prompt stays visible, and the
    elevated session opens the canonical script in preview mode. -Apply is never
    added automatically.
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string]$ScriptPath,

    [scriptblock]$StartProcessAction = {
        param($FilePath, $ArgumentList)
        Start-Process -FilePath $FilePath -ArgumentList $ArgumentList -Verb RunAs | Out-Null
    },

    [switch]$NoExecute
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function ConvertTo-ArgumentToken {
    <#
        Quotes one value using the Windows CommandLineToArgvW rules so the child
        process recovers the original string exactly.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][AllowEmptyString()][string]$Value)

    if ($Value.Contains('"')) {
        throw "A Windows file path cannot contain a double quote character: $Value"
    }

    # Backslashes are literal unless they immediately precede the closing quote,
    # where each one must be doubled.
    $trailingBackslashes = 0
    for ($i = $Value.Length - 1; $i -ge 0 -and $Value[$i] -eq '\'; $i--) {
        $trailingBackslashes++
    }

    return '"' + $Value + ('\' * $trailingBackslashes) + '"'
}

function Get-ElevatedLaunchArgumentLine {
    <#
        Builds the argv line for the elevated PowerShell.exe process. The result
        contains only fixed switches plus the quoted script path; it is never
        evaluated as PowerShell command text.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][ValidateNotNullOrEmpty()][string]$ScriptPath)

    $tokens = @('-NoProfile', '-NoExit', '-File', (ConvertTo-ArgumentToken -Value $ScriptPath))
    return ($tokens -join ' ')
}

function Get-ElevatedPowerShellPath {
    [CmdletBinding()]
    param()

    $candidate = Join-Path -Path $PSHOME -ChildPath 'PowerShell.exe'
    if (Test-Path -LiteralPath $candidate -PathType Leaf) {
        return $candidate
    }

    return 'PowerShell.exe'
}

function Start-ElevatedPathRepair {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][ValidateNotNullOrEmpty()][string]$ScriptPath,
        [Parameter(Mandatory = $true)][scriptblock]$StartProcessAction
    )

    if (-not (Test-Path -LiteralPath $ScriptPath -PathType Leaf)) {
        throw "Canonical repair script was not found: $ScriptPath"
    }

    $resolvedPath = (Get-Item -LiteralPath $ScriptPath).FullName
    $filePath = Get-ElevatedPowerShellPath
    $argumentLine = Get-ElevatedLaunchArgumentLine -ScriptPath $resolvedPath

    try {
        & $StartProcessAction $filePath $argumentLine
    }
    catch {
        throw "Could not start the elevated PowerShell session: $($_.Exception.Message)"
    }

    return [pscustomobject]@{
        FilePath     = $filePath
        ArgumentList = $argumentLine
        ScriptPath   = $resolvedPath
    }
}

if ($NoExecute) {
    return
}

try {
    $launch = Start-ElevatedPathRepair -ScriptPath $ScriptPath -StartProcessAction $StartProcessAction
    Write-Host "Elevated preview requested for: $($launch.ScriptPath)" -ForegroundColor Cyan
    exit 0
}
catch {
    Write-Host "ERROR: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
