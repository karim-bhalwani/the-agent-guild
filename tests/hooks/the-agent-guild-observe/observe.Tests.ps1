BeforeAll {
    $script:ObserveScript = Join-Path $PSScriptRoot '..\..\..\hooks\the-agent-guild-observe\observe.ps1'
    if (Test-Path -LiteralPath $script:ObserveScript -PathType Leaf) {
        . $script:ObserveScript
    }
}

Describe 'TAG Observe writer' {
    BeforeEach {
        $script:OriginalCopilotHome = $env:COPILOT_HOME
        $script:OriginalTagObserve = $env:TAG_OBSERVE
        $script:ProfileRoot = Join-Path (
            [System.IO.Path]::GetFullPath((Resolve-Path -LiteralPath $TestDrive).Path)
        ) ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:ProfileRoot -Force | Out-Null
        $env:COPILOT_HOME = $script:ProfileRoot
        Remove-Item Env:\TAG_OBSERVE -ErrorAction Ignore

        $versionPath = Join-Path $script:ProfileRoot '.the-agent-guild-version'
        [System.IO.File]::WriteAllText($versionPath, "version=2.3.4`n", [System.Text.UTF8Encoding]::new($false))
    }

    AfterEach {
        if ($null -eq $script:OriginalCopilotHome) {
            Remove-Item Env:\COPILOT_HOME -ErrorAction Ignore
        }
        else {
            $env:COPILOT_HOME = $script:OriginalCopilotHome
        }
        if ($null -eq $script:OriginalTagObserve) {
            Remove-Item Env:\TAG_OBSERVE -ErrorAction Ignore
        }
        else {
            $env:TAG_OBSERVE = $script:OriginalTagObserve
        }
    }

    It 'AC-OBS-1 writes one ordered line for a valid event' {
        $output = @(Write-TagObserveEvent -Hook 'db-call-guard' -Event 'safeguard.decision' `
                -Outcome 'FINDING' -Decision 'deny' -Category 'Modify' -ElapsedMilliseconds 42)

        $output.Count | Should -Be 0
        $observeRoot = Join-Path $env:COPILOT_HOME 'tag\observe'
        $utcDay = [datetime]::UtcNow.ToString('yyyyMMdd', [System.Globalization.CultureInfo]::InvariantCulture)
        $path = Join-Path $observeRoot "events-$utcDay.jsonl"
        Test-Path -LiteralPath $path -PathType Leaf | Should -BeTrue

        $text = [System.IO.File]::ReadAllText($path)
        $text.EndsWith("`n") | Should -BeTrue
        $text.Contains("`r") | Should -BeFalse
        $bytes = [System.IO.File]::ReadAllBytes($path)
        ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) |
            Should -BeFalse
        $lines = [System.IO.File]::ReadAllLines($path)
        $lines.Count | Should -Be 1
        $timestampMatch = [System.Text.RegularExpressions.Regex]::Match($text, '"ts":"(?<Timestamp>[^"]+)"')
        $timestampMatch.Success | Should -BeTrue
        $timestampMatch.Groups['Timestamp'].Value |
            Should -Match '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{7}Z$'
        $record = $lines[0] | ConvertFrom-Json -AsHashtable
        @($record.Keys) | Should -Be @('v', 'ts', 'tag', 'hook', 'event', 'outcome', 'decision', 'category', 'ms')
        $record.v | Should -Be 1
        $record.tag | Should -BeExactly '2.3.4'
        $record.hook | Should -BeExactly 'db-call-guard'
        $record.event | Should -BeExactly 'safeguard.decision'
        $record.outcome | Should -BeExactly 'FINDING'
        $record.decision | Should -BeExactly 'deny'
        $record.category | Should -BeExactly 'Modify'
        $record.ms | Should -Be 42
    }

    It 'AC-OBS-1 reads the tag from a multi-line version marker' {
        $versionPath = Join-Path $script:ProfileRoot '.the-agent-guild-version'
        [System.IO.File]::WriteAllText($versionPath, "version=2.0`nupdated=11-December-2026`n")
        Write-TagObserveEvent -Hook 'session-start' -Event 'hook.completed' -Outcome 'ok' -ElapsedMilliseconds 1
        $day = [datetime]::UtcNow.ToString('yyyyMMdd', [cultureinfo]::InvariantCulture)
        $line = [System.IO.File]::ReadAllText((Join-Path $script:ProfileRoot "tag\observe\events-$day.jsonl"))
        $line | Should -Match '"tag":"2\.0"'
    }

    It 'AC-OBS-1 uses unknown when no version line is valid' {
        $versionPath = Join-Path $script:ProfileRoot '.the-agent-guild-version'
        [System.IO.File]::WriteAllText($versionPath, "version=invalid`nupdated=11-December-2026`n")
        Write-TagObserveEvent -Hook 'session-start' -Event 'hook.completed' -Outcome 'ok' -ElapsedMilliseconds 1
        $day = [datetime]::UtcNow.ToString('yyyyMMdd', [cultureinfo]::InvariantCulture)
        $line = [System.IO.File]::ReadAllText((Join-Path $script:ProfileRoot "tag\observe\events-$day.jsonl"))
        $line | Should -Match '"tag":"unknown"'
    }

    It 'AC-OBS-1 writes JSON null decision and category for a non-guard event: <Case>' -TestCases @(
        @{ Case = 'explicit null'; Omit = $false }
        @{ Case = 'omitted'; Omit = $true }
    ) {
        param($Case, $Omit)
        if ($Omit) {
            $output = @(Write-TagObserveEvent -Hook 'session-start' -Event 'hook.completed' -Outcome 'ok' `
                    -ElapsedMilliseconds 3)
        }
        else {
            $output = @(Write-TagObserveEvent -Hook 'session-start' -Event 'hook.completed' -Outcome 'ok' `
                    -Decision $null -Category $null -ElapsedMilliseconds 3)
        }

        $output.Count | Should -Be 0
        $utcDay = [datetime]::UtcNow.ToString('yyyyMMdd', [System.Globalization.CultureInfo]::InvariantCulture)
        $path = Join-Path $env:COPILOT_HOME "tag\observe\events-$utcDay.jsonl"
        Test-Path -LiteralPath $path -PathType Leaf | Should -BeTrue
        $lines = [System.IO.File]::ReadAllLines($path)
        $lines.Count | Should -Be 1
        $lines[0].Contains('"hook":"session-start","event":"hook.completed","outcome":"ok","decision":null,"category":null,"ms":3}') |
            Should -BeTrue
        $record = $lines[0] | ConvertFrom-Json -AsHashtable
        @($record.Keys) | Should -Be @('v', 'ts', 'tag', 'hook', 'event', 'outcome', 'decision', 'category', 'ms')
        $record.decision | Should -BeNullOrEmpty
        $record.category | Should -BeNullOrEmpty
    }

    It 'records a <Hook> decision of <Decision> with category <Category>' -TestCases @(
        @{ Hook = 'db-call-guard'; Decision = 'deny'; Category = 'PrivacyMode' }
        @{ Hook = 'secret-redactor'; Decision = 'redact'; Category = 'Secret' }
        @{ Hook = 'command-guard'; Decision = 'deny'; Category = 'Discard' }
        @{ Hook = 'command-guard'; Decision = 'deny'; Category = 'History' }
        @{ Hook = 'command-guard'; Decision = 'deny'; Category = 'Merge' }
        @{ Hook = 'command-guard'; Decision = 'deny'; Category = 'Publish' }
        @{ Hook = 'stop-gate'; Decision = 'block'; Category = 'Checks' }
    ) {
        param($Hook, $Decision, $Category)
        Write-TagObserveEvent -Hook $Hook -Event 'safeguard.decision' -Outcome 'FINDING' `
            -Decision $Decision -Category $Category -ElapsedMilliseconds 12
        $utcDay = [datetime]::UtcNow.ToString('yyyyMMdd', [System.Globalization.CultureInfo]::InvariantCulture)
        $record = [System.IO.File]::ReadAllLines((Join-Path $env:COPILOT_HOME "tag\observe\events-$utcDay.jsonl"))[-1] |
            ConvertFrom-Json -AsHashtable
        $record.hook | Should -BeExactly $Hook
        $record.decision | Should -BeExactly $Decision
        $record.category | Should -BeExactly $Category
    }

    It 'AC-OBS-2 rejects <Case> without throwing or writing' -TestCases @(
        @{ Case = 'an invalid hook'; Hook = 'other'; Event = 'hook.completed'; Outcome = 'ok'; Decision = $null; Category = $null; Elapsed = 12; OmitHook = $false }
        @{ Case = 'a missing hook'; Hook = $null; Event = 'hook.completed'; Outcome = 'ok'; Decision = $null; Category = $null; Elapsed = 12; OmitHook = $true }
        @{ Case = 'an invalid event'; Hook = 'session-start'; Event = 'other'; Outcome = 'ok'; Decision = $null; Category = $null; Elapsed = 12; OmitHook = $false }
        @{ Case = 'a null event'; Hook = 'session-start'; Event = $null; Outcome = 'ok'; Decision = $null; Category = $null; Elapsed = 12; OmitHook = $false }
        @{ Case = 'an invalid decision'; Hook = 'db-call-guard'; Event = 'safeguard.decision'; Outcome = 'FINDING'; Decision = 'allow'; Category = 'Modify'; Elapsed = 12; OmitHook = $false }
        @{ Case = 'an invalid category'; Hook = 'db-call-guard'; Event = 'safeguard.decision'; Outcome = 'FINDING'; Decision = 'deny'; Category = 'Query'; Elapsed = 12; OmitHook = $false }
        @{ Case = 'a negative elapsed time'; Hook = 'session-start'; Event = 'hook.completed'; Outcome = 'ok'; Decision = $null; Category = $null; Elapsed = -1; OmitHook = $false }
        @{ Case = 'a 33-character outcome'; Hook = 'session-start'; Event = 'hook.completed'; Outcome = [string]::new('x', 33); Decision = $null; Category = $null; Elapsed = 12; OmitHook = $false }
        @{ Case = 'a string elapsed time'; Hook = 'session-start'; Event = 'hook.completed'; Outcome = 'ok'; Decision = $null; Category = $null; Elapsed = '12'; OmitHook = $false }
        @{ Case = 'a fractional elapsed time'; Hook = 'session-start'; Event = 'hook.completed'; Outcome = 'ok'; Decision = $null; Category = $null; Elapsed = [double]1.5; OmitHook = $false }
    ) {
        param($Case, $Hook, $Event, $Outcome, $Decision, $Category, $Elapsed, $OmitHook)
        $observeRoot = Join-Path $env:COPILOT_HOME 'tag\observe'
        $utcDay = [datetime]::UtcNow.ToString('yyyyMMdd', [System.Globalization.CultureInfo]::InvariantCulture)
        $path = Join-Path $observeRoot "events-$utcDay.jsonl"
        $output = @()
        $thrown = $null
        try {
            if ($OmitHook) {
                $output = @(Write-TagObserveEvent -Event $Event -Outcome $Outcome -Decision $Decision `
                        -Category $Category -ElapsedMilliseconds $Elapsed)
            }
            else {
                $output = @(Write-TagObserveEvent -Hook $Hook -Event $Event -Outcome $Outcome `
                        -Decision $Decision -Category $Category -ElapsedMilliseconds $Elapsed)
            }
        }
        catch {
            $thrown = $_
        }

        $thrown | Should -BeNullOrEmpty
        $output.Count | Should -Be 0
        Test-Path -LiteralPath $path | Should -BeFalse
    }

    It 'AC-OBS-3 writes nothing when TAG_OBSERVE is off' {
        $env:TAG_OBSERVE = 'off'
        $output = @(Write-TagObserveEvent -Hook 'session-start' -Event 'hook.completed' -Outcome 'ok' `
                -Decision $null -Category $null -ElapsedMilliseconds 0)

        $output.Count | Should -Be 0
        Test-Path -LiteralPath (Join-Path $env:COPILOT_HOME 'tag\observe') | Should -BeFalse
    }

    It 'AC-OBS-3 writes nothing when the disabled file exists' {
        $observeRoot = Join-Path $env:COPILOT_HOME 'tag\observe'
        New-Item -ItemType Directory -Path $observeRoot -Force | Out-Null
        New-Item -ItemType File -Path (Join-Path $observeRoot 'disabled') | Out-Null
        $output = @(Write-TagObserveEvent -Hook 'session-start' -Event 'hook.completed' -Outcome 'ok' `
                -Decision $null -Category $null -ElapsedMilliseconds 0)

        $output.Count | Should -Be 0
        @(Get-ChildItem -LiteralPath $observeRoot -File -Filter 'events-*.jsonl').Count | Should -Be 0

        Remove-Item -LiteralPath (Join-Path $observeRoot 'disabled')
        Write-TagObserveEvent -Hook 'session-start' -Event 'hook.completed' -Outcome 'ok' `
            -Decision $null -Category $null -ElapsedMilliseconds 0
        @(Get-ChildItem -LiteralPath $observeRoot -File -Filter 'events-*.jsonl').Count | Should -Be 1
    }

    It 'AC-OBS-3 positive control writes the same call when collection is enabled' {
        Write-TagObserveEvent -Hook 'session-start' -Event 'hook.completed' -Outcome 'ok' `
            -Decision $null -Category $null -ElapsedMilliseconds 0
        @(Get-ChildItem -LiteralPath (Join-Path $env:COPILOT_HOME 'tag\observe') -File -Filter 'events-*.jsonl').Count |
            Should -Be 1
    }

    It 'AC-OBS-4 skips a write promptly when another thread holds the mutex' {
        $ready = [System.Threading.ManualResetEventSlim]::new($false)
        $release = [System.Threading.ManualResetEventSlim]::new($false)
        $runspace = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace()
        $runspace.Open()
        $worker = [System.Management.Automation.PowerShell]::Create()
        $worker.Runspace = $runspace
        $null = $worker.AddScript({
                param($Ready, $Release)
                $mutex = [System.Threading.Mutex]::new($false, 'Local\TAG-Observe-Write')
                try {
                    $null = $mutex.WaitOne()
                    $Ready.Set()
                    $null = $Release.Wait([System.TimeSpan]::FromSeconds(5))
                    $mutex.ReleaseMutex()
                }
                finally {
                    $mutex.Dispose()
                }
            }).AddArgument($ready).AddArgument($release)
        $async = $worker.BeginInvoke()

        try {
            $ready.Wait([System.TimeSpan]::FromSeconds(2)) | Should -BeTrue
            $timer = [System.Diagnostics.Stopwatch]::StartNew()
            $output = @(Write-TagObserveEvent -Hook 'session-start' -Event 'hook.completed' -Outcome 'ok' `
                    -Decision $null -Category $null -ElapsedMilliseconds 0)
            $timer.Stop()

            $timer.ElapsedMilliseconds | Should -BeLessThan 200
            $output.Count | Should -Be 0
            $observeRoot = Join-Path $env:COPILOT_HOME 'tag\observe'
            $utcDay = [datetime]::UtcNow.ToString('yyyyMMdd', [System.Globalization.CultureInfo]::InvariantCulture)
            Test-Path -LiteralPath (Join-Path $observeRoot "events-$utcDay.jsonl") | Should -BeFalse
        }
        finally {
            $release.Set()
            $async.AsyncWaitHandle.WaitOne([System.TimeSpan]::FromSeconds(5)) | Should -BeTrue
            $null = $worker.EndInvoke($async)
            $worker.Dispose()
            $runspace.Dispose()
            $ready.Dispose()
            $release.Dispose()
        }

        Write-TagObserveEvent -Hook 'session-start' -Event 'hook.completed' -Outcome 'ok' `
            -Decision $null -Category $null -ElapsedMilliseconds 0
        $utcDay = [datetime]::UtcNow.ToString('yyyyMMdd', [System.Globalization.CultureInfo]::InvariantCulture)
        Test-Path -LiteralPath (Join-Path $env:COPILOT_HOME "tag\observe\events-$utcDay.jsonl") | Should -BeTrue
    }

    It 'AC-OBS-5 does not append to a file at the 5 MB cap' {
        $observeRoot = Join-Path $env:COPILOT_HOME 'tag\observe'
        New-Item -ItemType Directory -Path $observeRoot -Force | Out-Null
        $utcDay = [datetime]::UtcNow.ToString('yyyyMMdd', [System.Globalization.CultureInfo]::InvariantCulture)
        $path = Join-Path $observeRoot "events-$utcDay.jsonl"
        [System.IO.File]::WriteAllBytes($path, [byte[]]::new(5 * 1024 * 1024))

        $output = @(Write-TagObserveEvent -Hook 'session-start' -Event 'hook.completed' -Outcome 'ok' `
                -Decision $null -Category $null -ElapsedMilliseconds 0)

        $output.Count | Should -Be 0
        (Get-Item -LiteralPath $path).Length | Should -Be (5 * 1024 * 1024)

        [System.IO.File]::WriteAllBytes($path, [byte[]]::new((5 * 1024 * 1024) - 1))
        Write-TagObserveEvent -Hook 'session-start' -Event 'hook.completed' -Outcome 'ok' `
            -Decision $null -Category $null -ElapsedMilliseconds 0
        (Get-Item -LiteralPath $path).Length | Should -BeGreaterThan ((5 * 1024 * 1024) - 1)
    }

    It 'AC-OBS-6 does not write through an observe-directory junction' {
        $profileRoot = $script:ProfileRoot
        $tagRoot = Join-Path $profileRoot 'tag'
        $observeRoot = Join-Path $tagRoot 'observe'
        $target = Join-Path $script:ProfileRoot 'junction-target'
        New-Item -ItemType Directory -Path $tagRoot, $target -Force | Out-Null
        New-Item -ItemType Junction -Path $observeRoot -Target $target | Out-Null

        try {
            $output = @(Write-TagObserveEvent -Hook 'session-start' -Event 'hook.completed' -Outcome 'ok' `
                    -Decision $null -Category $null -ElapsedMilliseconds 0)

            $output.Count | Should -Be 0
            @(Get-ChildItem -LiteralPath $target -File -Filter 'events-*.jsonl').Count | Should -Be 0
            $utcDay = [datetime]::UtcNow.ToString('yyyyMMdd', [System.Globalization.CultureInfo]::InvariantCulture)
            Test-Path -LiteralPath (Join-Path $observeRoot "events-$utcDay.jsonl") | Should -BeFalse
        }
        finally {
            if (Test-Path -LiteralPath $observeRoot) {
                (Get-Item -LiteralPath $observeRoot).Delete()
            }
        }

        Write-TagObserveEvent -Hook 'session-start' -Event 'hook.completed' -Outcome 'ok' `
            -Decision $null -Category $null -ElapsedMilliseconds 0
        $utcDay = [datetime]::UtcNow.ToString('yyyyMMdd', [System.Globalization.CultureInfo]::InvariantCulture)
        Test-Path -LiteralPath (Join-Path $observeRoot "events-$utcDay.jsonl") | Should -BeTrue
    }
}
