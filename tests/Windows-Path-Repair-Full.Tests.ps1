$scriptPath = Join-Path $PSScriptRoot '..\Windows-Path-Repair-Full.ps1'

Describe 'Windows-Path-Repair-Full public helper API' {
    It 'loads helpers without running the repair workflow' {
        { & $scriptPath -NoExecute } | Should Not Throw
        . $scriptPath -NoExecute

        foreach ($name in @('Split-PathEntries', 'Merge-PathEntries', 'Get-PathChange', 'Test-PathEntryExists')) {
            Get-Command $name -ErrorAction Stop | Should Not BeNullOrEmpty
        }
    }

    It 'requires explicit Apply and does not retain the unsafe Force switch' {
        $command = Get-Command $scriptPath

        $parameterNames = @($command.Parameters.Keys)
        ($parameterNames -contains 'Apply') | Should Be $true
        ($parameterNames -contains 'DryRun') | Should Be $true
        ($parameterNames -contains 'Force') | Should Be $false
        ($parameterNames -contains 'RestoreBackup') | Should Be $true
        ($parameterNames -contains 'AddDirectory') | Should Be $true
        ($parameterNames -contains 'PathScope') | Should Be $true
    }

    It 'runs a user-scope preview without Apply' {
        { & $scriptPath -UserPathOnly *> $null } | Should Not Throw
    }
}

Describe 'context-menu directory addition' {
    BeforeEach {
        . $scriptPath -NoExecute
    }

    It 'adds an existing directory once and preserves an existing PATH' {
        $directory = Join-Path $TestDrive 'ContextMenuDirectory'
        New-Item -ItemType Directory -Path $directory | Out-Null

        $first = New-PathAdditionPlan -Directory $directory -Scope User -CurrentPath ''
        @($first.Plan.Added).Count | Should Be 1
        $first.Plan.Added[0] | Should Be $directory

        $second = New-PathAdditionPlan -Directory $directory -Scope User -CurrentPath $directory
        @($second.Plan.Added).Count | Should Be 0
        @($second.Plan.Entries).Count | Should Be 1
    }
}

Describe 'Split-PathEntries' {
    BeforeEach {
        . $scriptPath -NoExecute
    }

    It 'trims and omits empty segments while preserving their original order' {
        $entries = @(Split-PathEntries ' C:\First ; ; c:\first ; C:\Second ; C:\FIRST ')

        $entries.Count | Should Be 4
        $entries[0] | Should Be 'C:\First'
        $entries[1] | Should Be 'c:\first'
        $entries[2] | Should Be 'C:\Second'
        $entries[3] | Should Be 'C:\FIRST'
    }

    It 'returns no entries for an empty PATH value' {
        @(Split-PathEntries '').Count | Should Be 0
    }
}

Describe 'Merge-PathEntries' {
    BeforeEach {
        . $scriptPath -NoExecute
    }

    It 'retains existing PATH precedence and appends only new entries' {
        $firstPath = Join-Path $TestDrive 'First'
        $secondPath = Join-Path $TestDrive 'Second'
        New-Item -ItemType Directory -Path $firstPath, $secondPath | Out-Null
        $firstPathWithDifferentCase = $firstPath.ToUpperInvariant() + '\'
        $result = Merge-PathEntries -CurrentEntries @($firstPath) -ApprovedAdditions @($firstPathWithDifferentCase, $secondPath)
        $merged = @($result.Entries)

        $merged.Count | Should Be 2
        $merged[0] | Should Be $firstPath
        $merged[1] | Should Be $secondPath
        @($result.Added).Count | Should Be 1
        $result.Added[0] | Should Be $secondPath
        @($result.DuplicatesRemoved).Count | Should Be 1
        $result.DuplicatesRemoved[0] | Should Be $firstPathWithDifferentCase
    }

    It 'does not depend on alphabetical ordering' {
        $zuluPath = Join-Path $TestDrive 'Zulu'
        $alphaPath = Join-Path $TestDrive 'Alpha'
        New-Item -ItemType Directory -Path $zuluPath, $alphaPath | Out-Null
        $result = Merge-PathEntries -CurrentEntries @($zuluPath, $alphaPath) -ApprovedAdditions @()
        $merged = @($result.Entries)

        $merged[0] | Should Be $zuluPath
        $merged[1] | Should Be $alphaPath
    }
}

Describe 'Merge-PathEntries missing-entry safety' {
    BeforeEach {
        . $scriptPath -NoExecute
    }

    It 'retains missing current entries unless removal is explicitly requested' {
        $missingPath = Join-Path $TestDrive 'does-not-exist'
        $result = Merge-PathEntries -CurrentEntries @($missingPath) -ApprovedAdditions @()

        @($result.Entries).Count | Should Be 1
        $result.Entries[0] | Should Be $missingPath
        @($result.MissingEntriesRetained).Count | Should Be 1
        @($result.MissingEntriesRemoved).Count | Should Be 0
    }

    It 'removes missing current entries only with the explicit removal option' {
        $missingPath = Join-Path $TestDrive 'does-not-exist'
        $result = Merge-PathEntries -CurrentEntries @($missingPath) -ApprovedAdditions @() -RemoveMissingEntries

        @($result.Entries).Count | Should Be 0
        @($result.MissingEntriesRetained).Count | Should Be 0
        @($result.MissingEntriesRemoved).Count | Should Be 1
        $result.MissingEntriesRemoved[0] | Should Be $missingPath
    }
}

Describe 'Get-PathChange' {
    BeforeEach {
        . $scriptPath -NoExecute
    }

    It 'reports added and removed entries case-insensitively' {
        $change = Get-PathChange -CurrentEntries @('C:\First', 'C:\Removed') -ProposedEntries @('c:\first', 'C:\Added')

        @($change.Added).Count | Should Be 1
        $change.Added[0] | Should Be 'C:\Added'
        @($change.Removed).Count | Should Be 1
        $change.Removed[0] | Should Be 'C:\Removed'
    }
}

Describe 'Test-PathEntryExists' {
    BeforeEach {
        . $scriptPath -NoExecute
    }

    It 'returns true for an existing directory and false for a missing directory' {
        (Test-PathEntryExists -PathEntry $TestDrive) | Should Be $true

        $missingPath = Join-Path $TestDrive 'does-not-exist'
        (Test-PathEntryExists -PathEntry $missingPath) | Should Be $false
    }
}

Describe 'persistent PATH safety guards' {
    BeforeEach {
        . $scriptPath -NoExecute
    }

    It 'rejects an empty persistent PATH without an explicit override' {
        $emptyRejected = $false
        try { Test-PathValueSafety -Scope User -PathValue '' } catch { $emptyRejected = $true }
        $emptyRejected | Should Be $true

        $emptyAllowed = $true
        try { Test-PathValueSafety -Scope User -PathValue '' -AllowEmpty } catch { $emptyAllowed = $false }
        $emptyAllowed | Should Be $true
    }

    It 'requires an explicit override for a PATH longer than 2048 characters' {
        $longPath = 'x' * 2049
        $longRejected = $false
        try { Test-PathValueSafety -Scope User -PathValue $longPath } catch { $longRejected = $true }
        $longRejected | Should Be $true

        $longAllowed = $true
        try { Test-PathValueSafety -Scope User -PathValue $longPath -AllowLong } catch { $longAllowed = $false }
        $longAllowed | Should Be $true
    }
}

Describe 'backup restore and write transaction' {
    BeforeEach {
        . $scriptPath -NoExecute
    }

    It 'reads the supported backup schema without changing PATH' {
        $backupPath = Join-Path $TestDrive 'backup.json'
        @{ SchemaVersion = 1; MachinePath = 'C:\Machine'; UserPath = 'C:\User' } | ConvertTo-Json | Set-Content -LiteralPath $backupPath

        $backup = Read-PathBackup -Path $backupPath

        $backup.MachinePath | Should Be 'C:\Machine'
        $backup.UserPath | Should Be 'C:\User'
    }

    It 'rolls back a completed Machine write when the User write fails' {
        $writes = New-Object 'System.Collections.Generic.List[string]'
        $writer = {
            param($Scope, $PathValue)
            [void]$writes.Add("${Scope}:$PathValue")
            if ($Scope -eq 'User' -and $PathValue -eq 'new-user') { throw 'simulated User write failure' }
        }
        $verifier = { param($Scope, $ExpectedValue) }

        $failed = $false
        try {
            Invoke-PathUpdate -UpdateMachine -UpdateUser `
                -OriginalMachinePath 'old-machine' -OriginalUserPath 'old-user' `
                -NewMachinePath 'new-machine' -NewUserPath 'new-user' `
                -SetPathAction $writer -AssertPathAction $verifier
        }
        catch { $failed = $true }

        $failed | Should Be $true
        @($writes).Count | Should Be 3
        $writes[0] | Should Be 'Machine:new-machine'
        $writes[1] | Should Be 'User:new-user'
        $writes[2] | Should Be 'Machine:old-machine'
    }

    It 'rolls back a write when persistent read-back verification fails' {
        $writes = New-Object 'System.Collections.Generic.List[string]'
        $writer = { param($Scope, $PathValue) [void]$writes.Add("${Scope}:$PathValue") }
        $verifier = {
            param($Scope, $ExpectedValue)
            if ($Scope -eq 'Machine' -and $ExpectedValue -eq 'new-machine') { throw 'simulated read-back mismatch' }
        }

        $failed = $false
        try {
            Invoke-PathUpdate -UpdateMachine `
                -OriginalMachinePath 'old-machine' -OriginalUserPath 'old-user' `
                -NewMachinePath 'new-machine' -NewUserPath 'new-user' `
                -SetPathAction $writer -AssertPathAction $verifier
        }
        catch { $failed = $true }

        $failed | Should Be $true
        @($writes).Count | Should Be 2
        $writes[0] | Should Be 'Machine:new-machine'
        $writes[1] | Should Be 'Machine:old-machine'
    }
}
