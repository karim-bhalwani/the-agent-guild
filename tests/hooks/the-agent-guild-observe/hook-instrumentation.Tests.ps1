BeforeAll {
    . (Join-Path $PSScriptRoot '..\HookTestHelpers.ps1')
    $script:RepoHooks = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..\..\hooks')).Path
    $script:ObserveProfiles = [System.Collections.Generic.List[string]]::new()

    function New-ObserveTestProfile {
        $profileRoot = Join-Path ([System.IO.Path]::GetFullPath($TestDrive)) ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $profileRoot -Force | Out-Null
        Copy-Item -LiteralPath $script:RepoHooks -Destination $profileRoot -Recurse
        $script:ObserveProfiles.Add($profileRoot)
        return $profileRoot
    }

    function Get-ObserveTestLines {
        param([Parameter(Mandatory)][string]$ProfileRoot)

        $observeRoot = Join-Path $ProfileRoot 'tag\observe'
        $eventFiles = @(Get-ChildItem -LiteralPath $observeRoot -Filter 'events-*.jsonl' -File -ErrorAction Ignore)
        foreach ($eventFile in $eventFiles) {
            [System.IO.File]::ReadAllLines($eventFile.FullName)
        }
    }

    function Invoke-ObserveTestHook {
        param(
            [Parameter(Mandatory)][ValidateSet('enabled', 'off', 'missing', 'throwing')][string]$Variant,
            [Parameter(Mandatory)][string]$HookPath,
            [Parameter(Mandatory)][string]$Payload,
            [Parameter(Mandatory)][string]$WorkingDirectory
        )

        $profileRoot = New-ObserveTestProfile
        $copiedHook = Join-Path $profileRoot "hooks\$HookPath"
        $observeScript = Join-Path $profileRoot 'hooks\the-agent-guild-observe\observe.ps1'
        if ($Variant -eq 'missing') {
            Remove-Item -LiteralPath $observeScript
        }
        elseif ($Variant -eq 'throwing') {
            [System.IO.File]::WriteAllText(
                $observeScript,
                "throw 'boom'`n",
                [System.Text.UTF8Encoding]::new($false)
            )
        }

        $tagObserve = if ($Variant -eq 'off') { 'off' } else { $null }
        $result = Invoke-TestHook -Mode '-File' -Target $copiedHook -Payload $Payload `
            -WorkingDirectory $WorkingDirectory -Environment @{
                COPILOT_HOME = $profileRoot
                TAG_OBSERVE = $tagObserve
            }
        return @{
            ProfileRoot = $profileRoot
            Result      = $result
            EventLines  = @(Get-ObserveTestLines -ProfileRoot $profileRoot)
        }
    }

    function Assert-ObserveEquivalentVariants {
        param(
            [Parameter(Mandatory)][string]$HookPath,
            [Parameter(Mandatory)][string]$Payload,
            [Parameter(Mandatory)][string]$WorkingDirectory,
            [Parameter(Mandatory)][string]$ExpectedHook,
            [Parameter(Mandatory)][string]$ExpectedEvent,
            [Parameter(Mandatory)][string]$ExpectedOutcome
        )

        $runs = @(
            foreach ($variant in @('enabled', 'off', 'missing', 'throwing')) {
                Invoke-ObserveTestHook -Variant $variant -HookPath $HookPath -Payload $Payload `
                    -WorkingDirectory $WorkingDirectory
            }
        )
        foreach ($run in $runs | Select-Object -Skip 1) {
            $run.Result.Stdout | Should -BeExactly $runs[0].Result.Stdout
            $run.Result.ExitCode | Should -Be $runs[0].Result.ExitCode
            $run.EventLines.Count | Should -Be 0
        }

        $runs[0].EventLines.Count | Should -Be 1
        $event = $runs[0].EventLines[0] | ConvertFrom-Json -AsHashtable
        $event.hook | Should -BeExactly $ExpectedHook
        $event.event | Should -BeExactly $ExpectedEvent
        $event.outcome | Should -BeExactly $ExpectedOutcome
    }

    function Get-SessionStartPayload {
        param(
            [Parameter(Mandatory)][string]$Cwd,
            [switch]$Invalid
        )

        $source = if ($Invalid) { 'unknown-source' } else { 'startup' }
        @{
            sessionId = 'observe-session-private-marker'
            timestamp = 1700000000000
            cwd       = $Cwd
            source    = $source
        } | ConvertTo-Json -Compress
    }

    function Get-AdvisorPayload {
        param(
            [Parameter(Mandatory)][string]$Cwd,
            [Parameter(Mandatory)][string]$Path
        )

        @{
            sessionId  = 'observe-advisor-private-marker'
            timestamp  = 1
            cwd        = $Cwd
            toolName   = 'edit'
            toolArgs   = @{ path = $Path }
            toolResult = @{ resultType = 'success' }
        } | ConvertTo-Json -Depth 6 -Compress
    }

    function Get-GuardPayload {
        param(
            [Parameter(Mandatory)][string]$Cwd,
            [Parameter(Mandatory)][string]$Query,
            [Parameter(Mandatory)][string]$QueryType
        )

        @{
            sessionId = 'observe-guard-private-marker'
            timestamp = 1
            cwd       = $Cwd
            toolName  = 'mssql_run_query'
            toolArgs  = @{ query = $Query; queryTypes = @($QueryType) }
        } | ConvertTo-Json -Depth 6 -Compress
    }
}

Describe 'TAG Observe hook instrumentation' {
    It 'AC-OBS-7 keeps session-start stdout and exit code identical across Observe variants' {
        Assert-ObserveEquivalentVariants -HookPath 'the-agent-guild-core\session-start.ps1' `
            -Payload (Get-SessionStartPayload -Cwd $TestDrive) -WorkingDirectory $TestDrive `
            -ExpectedHook 'session-start' -ExpectedEvent 'hook.completed' -ExpectedOutcome 'ok'
    }

    It 'AC-OBS-7 keeps invalid session-start stdout and exit code identical across Observe variants' {
        Assert-ObserveEquivalentVariants -HookPath 'the-agent-guild-core\session-start.ps1' `
            -Payload (Get-SessionStartPayload -Cwd $TestDrive -Invalid) -WorkingDirectory $TestDrive `
            -ExpectedHook 'session-start' -ExpectedEvent 'hook.error' -ExpectedOutcome 'invalid-input'
    }

    It 'AC-OBS-7 keeps file-advisors stdout and exit code identical across Observe variants' {
        $path = Join-Path $TestDrive 'observe-advisor-private-marker.txt'
        [System.IO.File]::WriteAllText($path, 'synthetic fixture', [System.Text.UTF8Encoding]::new($false))
        Assert-ObserveEquivalentVariants -HookPath 'the-agent-guild-core\file-advisors.ps1' `
            -Payload (Get-AdvisorPayload -Cwd $TestDrive -Path $path) -WorkingDirectory $TestDrive `
            -ExpectedHook 'file-advisors' -ExpectedEvent 'hook.completed' -ExpectedOutcome 'ok'
    }

    It 'AC-OBS-7 keeps guard FINDING stdout and exit code identical across Observe variants' {
        Assert-ObserveEquivalentVariants -HookPath 'the-agent-guild-data\db-call-guard.ps1' `
            -Payload (Get-GuardPayload -Cwd $TestDrive -Query 'DELETE FROM dbo.Example' -QueryType 'DELETE') `
            -WorkingDirectory $TestDrive -ExpectedHook 'db-call-guard' `
            -ExpectedEvent 'safeguard.decision' -ExpectedOutcome 'FINDING'
    }

    It 'AC-OBS-7 keeps guard CLEAN stdout and exit code identical across Observe variants' {
        Assert-ObserveEquivalentVariants -HookPath 'the-agent-guild-data\db-call-guard.ps1' `
            -Payload (Get-GuardPayload -Cwd $TestDrive -Query 'SELECT 1' -QueryType 'SELECT') `
            -WorkingDirectory $TestDrive -ExpectedHook 'db-call-guard' `
            -ExpectedEvent 'safeguard.decision' -ExpectedOutcome 'CLEAN'
    }

    It 'AC-OBS-8 records guard denials with a category key and no SQL text' {
        $payload = Get-GuardPayload -Cwd $TestDrive -Query 'DELETE FROM dbo.Example' -QueryType 'DELETE'
        $run = Invoke-ObserveTestHook -Variant enabled `
            -HookPath 'the-agent-guild-data\db-call-guard.ps1' -Payload $payload -WorkingDirectory $TestDrive

        $run.EventLines.Count | Should -Be 1
        $run.EventLines[0] | Should -Match '"event":"safeguard.decision"'
        $run.EventLines[0] | Should -Match '"decision":"deny"'
        $run.EventLines[0] | Should -Match '"category":"Modify"'
        $run.EventLines[0] | Should -Not -Match 'DELETE|Example'
    }

    It 'AC-OBS-9 excludes payload session IDs, cwd, file paths, and SQL from event lines' {
        $advisorPath = Join-Path $TestDrive 'observe-private-path-marker.txt'
        [System.IO.File]::WriteAllText($advisorPath, 'synthetic fixture', [System.Text.UTF8Encoding]::new($false))
        $null = Invoke-ObserveTestHook -Variant enabled `
            -HookPath 'the-agent-guild-core\session-start.ps1' `
            -Payload (Get-SessionStartPayload -Cwd $TestDrive) -WorkingDirectory $TestDrive
        $null = Invoke-ObserveTestHook -Variant enabled `
            -HookPath 'the-agent-guild-core\file-advisors.ps1' `
            -Payload (Get-AdvisorPayload -Cwd $TestDrive -Path $advisorPath) -WorkingDirectory $TestDrive
        $null = Invoke-ObserveTestHook -Variant enabled `
            -HookPath 'the-agent-guild-data\db-call-guard.ps1' `
            -Payload (Get-GuardPayload -Cwd $TestDrive -Query 'DELETE FROM dbo.Example' -QueryType 'DELETE') `
            -WorkingDirectory $TestDrive

        $eventLines = @(
            foreach ($profileRoot in $script:ObserveProfiles) {
                Get-ObserveTestLines -ProfileRoot $profileRoot
            }
        )
        $eventLines.Count | Should -BeGreaterThan 0
        foreach ($line in $eventLines) {
            $line | Should -Not -Match 'observe-session-private-marker|observe-advisor-private-marker|observe-guard-private-marker'
            $line | Should -Not -Match ([regex]::Escape($TestDrive))
            $line | Should -Not -Match ([regex]::Escape($advisorPath))
            $line | Should -Not -Match 'DELETE FROM dbo\.Example'
        }
    }

    It 'AC-OBS-10 leaves no Observe directory when the copied guard runs in LibraryOnly mode' {
        $profileRoot = New-ObserveTestProfile
        $guardPath = Join-Path $profileRoot 'hooks\the-agent-guild-data\db-call-guard.ps1'
        $command = @"
. '$guardPath' -LibraryOnly
`$event = '{"toolName":"mssql_run_query","toolArgs":{"query":"DELETE FROM dbo.Example","queryTypes":["DELETE"]}}'
`$null = Get-DbCallGuardDecision -EventText `$event
"@
        $result = Invoke-TestHook -Mode '-Command' -Target $command -WorkingDirectory $TestDrive `
            -Environment @{ COPILOT_HOME = $profileRoot; TAG_OBSERVE = $null }

        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        Test-Path -LiteralPath (Join-Path $profileRoot 'tag\observe') | Should -BeFalse
    }

    It 'AC-OBS-18 keeps median Observe overhead within the 50 ms tolerance' -Tag 'Benchmark' {
        $finding = Get-GuardPayload -Cwd $TestDrive -Query 'DELETE FROM dbo.Example' -QueryType 'DELETE'
        $hookPath = 'the-agent-guild-data\db-call-guard.ps1'
        $medians = @{}

        foreach ($variant in @('enabled', 'off')) {
            $profileRoot = New-ObserveTestProfile
            $copiedHook = Join-Path $profileRoot "hooks\$hookPath"
            $tagObserve = if ($variant -eq 'off') { 'off' } else { $null }
            $elapsed = @(
                for ($index = 0; $index -lt 25; $index++) {
                    $clock = [System.Diagnostics.Stopwatch]::StartNew()
                    $result = Invoke-TestHook -Mode '-File' -Target $copiedHook -Payload $finding `
                        -WorkingDirectory $TestDrive -Environment @{
                            COPILOT_HOME = $profileRoot
                            TAG_OBSERVE = $tagObserve
                        }
                    $clock.Stop()
                    $clock.Elapsed.TotalMilliseconds
                }
            ) | Sort-Object
            $middle = [int][Math]::Floor($elapsed.Count / 2)
            $medians[$variant] = ($elapsed[$middle - 1] + $elapsed[$middle]) / 2
        }

        Write-Host "AC-OBS-18 median with Observe: $($medians.enabled) ms; off: $($medians.off) ms."
        [Math]::Abs($medians.enabled - $medians.off) | Should -BeLessOrEqual 50
    }
}
