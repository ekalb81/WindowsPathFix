[CmdletBinding()]
param([switch]$Uninstall)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$scriptPath = Join-Path $PSScriptRoot 'Windows-Path-Repair-Full.ps1'
$baseKeys = @(
    'HKCU:\Software\Classes\Directory\shell',
    'HKCU:\Software\Classes\Directory\Background\shell'
)
$entries = @{
    'WindowsPathFix.AddUser' = @{ Label = 'Add directory to User PATH'; Scope = 'User' }
    'WindowsPathFix.AddSystem' = @{ Label = 'Add directory to System PATH'; Scope = 'System' }
}

foreach ($baseKey in $baseKeys) {
    foreach ($name in $entries.Keys) {
        $keyPath = Join-Path $baseKey $name
        if ($Uninstall) {
            Remove-Item -LiteralPath $keyPath -Recurse -Force -ErrorAction SilentlyContinue
            continue
        }

        $definition = $entries[$name]
        New-Item -Path $keyPath -Force | Out-Null
        Set-ItemProperty -LiteralPath $keyPath -Name '(default)' -Value $definition.Label
        if ($definition.Scope -eq 'System') {
            Set-ItemProperty -LiteralPath $keyPath -Name 'HasLUAShield' -Value ''
        }
        $commandKey = Join-Path $keyPath 'command'
        New-Item -Path $commandKey -Force | Out-Null
        $command = 'powershell.exe -NoProfile -ExecutionPolicy Bypass -File "{0}" -AddDirectory "%V" -PathScope {1} -Apply' -f $scriptPath, $definition.Scope
        Set-ItemProperty -LiteralPath $commandKey -Name '(default)' -Value $command
    }
}

if ($Uninstall) {
    Write-Host 'Windows PATH context-menu entries removed for the current user.'
}
else {
    Write-Host 'Windows PATH context-menu entries installed for the current user.'
}
