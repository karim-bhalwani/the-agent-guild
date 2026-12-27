BeforeAll {
    . (Join-Path $PSScriptRoot '..\HookTestHelpers.ps1')
    $script:RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path

    function Invoke-ObserveCli {
        param([string]$ProfileRoot, [string[]]$Arguments)
        $start = [System.Diagnostics.ProcessStartInfo]::new()
        $start.FileName = (Get-Command pwsh -CommandType Application).Source
        $start.ArgumentList.Add('-NoProfile')
        $start.ArgumentList.Add('-File')
        $start.ArgumentList.Add((Join-Path $ProfileRoot 'hooks\the-agent-guild-observe\tag-observe.ps1'))
        foreach ($argument in $Arguments) { $start.ArgumentList.Add($argument) }
        $start.Environment['COPILOT_HOME'] = $ProfileRoot
        $null = $start.Environment.Remove('TAG_OBSERVE')
        $start.UseShellExecute = $false
        $start.RedirectStandardOutput = $true
        $start.RedirectStandardError = $true
        $process = [System.Diagnostics.Process]::Start($start)
        try {
            $stdout = $process.StandardOutput.ReadToEndAsync()
            $stderr = $process.StandardError.ReadToEndAsync()
            if (-not $process.WaitForExit(30000)) {
                $process.Kill($true)
                throw 'CLI test timed out.'
            }
            return @{ ExitCode = $process.ExitCode; Stdout = $stdout.Result; Stderr = $stderr.Result }
        }
        finally { $process.Dispose() }
    }

    function Install-ObserveProfile {
        param([string]$ProfileRoot)
        $result = Invoke-TestHook -Mode '-File' -Target (Join-Path $script:RepoRoot 'install.ps1') `
            -WorkingDirectory $TestDrive -Environment @{ INSTALL_TARGET_ROOT = $ProfileRoot; COPILOT_HOME = $ProfileRoot }
        $result.ExitCode | Should -Be 0 -Because ($result.Stdout + $result.Stderr)
    }

    function Write-ObserveFixture {
        param([string]$ProfileRoot, [int]$Count, [int]$SlowMs = 0)
        $root = Join-Path $ProfileRoot 'tag\observe'
        [System.IO.Directory]::CreateDirectory($root) | Out-Null
        $day = [datetime]::UtcNow.ToString('yyyyMMdd', [cultureinfo]::InvariantCulture)
        $lines = foreach ($i in 1..$Count) {
            $isError = $Count -eq 100 -and $i -le 2
            @{
                v = 1; ts = [datetime]::UtcNow.ToString('o'); tag = '2.0'; hook = 'db-call-guard'
                event = $(if ($isError) { 'hook.error' } else { 'safeguard.decision' })
                outcome = $(if ($isError) { 'failed' } else { 'FINDING' })
                decision = $(if ($isError) { 'none' } else { 'deny' })
                category = $(if ($isError) { $null } else { 'Modify' })
                ms = $(if ($SlowMs) { $SlowMs } else { $i })
            } | ConvertTo-Json -Compress
        }
        [System.IO.File]::WriteAllLines((Join-Path $root "events-$day.jsonl"), [string[]]$lines)
    }

    function Add-HealthyHookFixture {
        param([string]$ProfileRoot, [string[]]$Hooks)
        $root = Join-Path $ProfileRoot 'tag\observe'
        $day = [datetime]::UtcNow.ToString('yyyyMMdd', [cultureinfo]::InvariantCulture)
        $lines = foreach ($hook in $Hooks) {
            foreach ($i in 1..30) {
                @{
                    v = 1; ts = [datetime]::UtcNow.ToString('o'); tag = '2.0'; hook = $hook
                    event = 'hook.completed'; outcome = 'ok'; decision = $null; category = $null; ms = 100
                } | ConvertTo-Json -Compress
            }
        }
        [System.IO.File]::AppendAllText((Join-Path $root "events-$day.jsonl"), (($lines -join "`n") + "`n"))
    }
}

Describe 'TAG Observe CLI' {
    BeforeEach {
        $script:Profile = Join-Path ([System.IO.Path]::GetFullPath($TestDrive)) ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:Profile -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $script:RepoRoot 'hooks') -Destination $script:Profile -Recurse
        [System.IO.File]::WriteAllText((Join-Path $script:Profile '.the-agent-guild-version'),
            "version=2.0`nupdated=11-December-2026`n")
    }

    It 'AC-OBS-11 reports all hooks unknown with no observations' {
        $result = Invoke-ObserveCli $script:Profile @('report')
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        foreach ($hook in @('session-start', 'file-advisors', 'db-call-guard', 'secret-redactor', 'command-guard')) {
            $result.Stdout | Should -Match "(?s)$hook.*?unknown"
        }
        $result.Stdout | Should -Match '2\.0'
    }

    It 'shows the stop gate as off until a check is registered, then as unknown' {
        $result = Invoke-ObserveCli $script:Profile @('report')
        $result.Stdout | Should -Match '(?s)## stop-gate\s+Status: off'
        [System.IO.Directory]::CreateDirectory((Join-Path $script:Profile 'tag')) | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $script:Profile 'tag\gates.json'), '{"version":1,"gates":[]}')
        $result = Invoke-ObserveCli $script:Profile @('report')
        $result.Stdout | Should -Match '(?s)## stop-gate\s+Status: unknown'
    }

    It 'AC-OBS-11 marks only a hook with a failed doctor check critical' {
        Remove-Item -LiteralPath (Join-Path $script:Profile 'hooks\the-agent-guild-core\file-advisors.ps1')
        $result = Invoke-ObserveCli $script:Profile @('report')
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stdout | Should -Match '(?s)## session-start\s+Status: unknown'
        $result.Stdout | Should -Match '(?s)## file-advisors\s+Status: critical'
        $result.Stdout | Should -Match '(?s)## db-call-guard\s+Status: unknown'
    }

    It 'AC-OBS-11 writes a bare report filename in the reports directory without a BOM' {
        $result = Invoke-ObserveCli $script:Profile @('report', '-OutFile', 'health.md')
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $path = Join-Path $script:Profile 'tag\observe\reports\health.md'
        $bytes = [System.IO.File]::ReadAllBytes($path)
        $bytes[0] | Should -Be 35
        [System.IO.File]::ReadAllText($path) | Should -Match 'TAG Observe report'
        $result.Stdout | Should -BeNullOrEmpty
    }

    It 'AC-OBS-11 uses the first valid version line and reports unknown if none is valid' {
        $marker = Join-Path $script:Profile '.the-agent-guild-version'
        [System.IO.File]::WriteAllText($marker, "version=invalid`n version=3.1 `nversion=4.0`n")
        $result = Invoke-ObserveCli $script:Profile @('report')
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stdout | Should -Match 'TAG version: 3\.1'
        [System.IO.File]::WriteAllText($marker, "version=invalid`nupdated=11-December-2026`n")
        $result = Invoke-ObserveCli $script:Profile @('report')
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stdout | Should -Match 'TAG version: unknown'
    }

    It 'AC-OBS-12 reports counts and nearest-rank statistics for 100 events' {
        Write-ObserveFixture $script:Profile 100
        $result = Invoke-ObserveCli $script:Profile @('report')
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stdout | Should -Match '(?i)events[^0-9]*100'
        $result.Stdout | Should -Match '(?i)ok[^0-9]*98'
        $result.Stdout | Should -Match '(?i)errors?[^0-9]*2'
        $result.Stdout | Should -Match '(?i)observed error rate[^0-9]*2\.0%'
        $result.Stdout | Should -Match '(?i)median:\s*50 ms'
        $result.Stdout | Should -Match '(?i)p95:\s*95 ms'
        $result.Stdout | Should -Match '(?i)max:\s*100 ms / 5000 ms; n:\s*100'
        $result.Stdout | Should -Match '(?i)warning'
        $result.Stdout | Should -Match '(?i)denials returned[^0-9]*98'
        $result.Stdout | Should -Match '(?i)FINDING[^0-9]*98'
        $result.Stdout | Should -Match '(?i)Modify[^0-9]*98'
    }

    It 'reports each safety hook decision under its own label' {
        $root = Join-Path $script:Profile 'tag\observe'
        [System.IO.Directory]::CreateDirectory($root) | Out-Null
        $day = [datetime]::UtcNow.ToString('yyyyMMdd', [cultureinfo]::InvariantCulture)
        $lines = foreach ($item in @(
                @{ Hook = 'secret-redactor'; Decision = 'redact'; Category = 'Secret' }
                @{ Hook = 'command-guard'; Decision = 'deny'; Category = 'Publish' }
                @{ Hook = 'stop-gate'; Decision = 'block'; Category = 'Checks' }
            )) {
            foreach ($i in 1..30) {
                @{
                    v = 1; ts = [datetime]::UtcNow.ToString('o'); tag = '2.0'; hook = $item.Hook
                    event = 'safeguard.decision'; outcome = 'FINDING'; decision = $item.Decision
                    category = $item.Category; ms = $(if ($item.Hook -eq 'stop-gate') { 90000 } else { 100 })
                } | ConvertTo-Json -Compress
            }
        }
        [System.IO.File]::WriteAllLines((Join-Path $root "events-$day.jsonl"), [string[]]$lines)

        $result = Invoke-ObserveCli $script:Profile @('report')
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stdout | Should -Match '(?s)## secret-redactor\s+Status: healthy.*?Results redacted: 30.*?Secret: 30'
        $result.Stdout | Should -Match '(?s)## command-guard\s+Status: healthy.*?Denials returned: 30.*?Publish: 30'
        # The stop gate runs the project's own checks, so slow runs are not a hook problem.
        $result.Stdout | Should -Match '(?s)## stop-gate\s+Status: healthy.*?/ 600000 ms.*?Stops blocked: 30.*?Checks: 30'

        $dashboard = Invoke-ObserveCli $script:Profile @('dashboard', '-NoOpen')
        $dashboard.ExitCode | Should -Be 0 -Because $dashboard.Stderr
        $html = [System.IO.File]::ReadAllText((Join-Path $root 'reports\dashboard.html'))
        foreach ($text in @('Results redacted: 30', 'Denials returned: 30', 'Stops blocked: 30')) {
            $html | Should -Match ([regex]::Escape($text))
        }
        foreach ($card in @(@('secret-redactor', 'Secret'), @('command-guard', 'Publish'), @('stop-gate', 'Checks'))) {
            $html.Contains("<article class=""card"" data-guard=""$($card[0])""><h3>$($card[0])</h3>") | Should -BeTrue
            $html.Contains("<h4>Category</h4><dl><dt>$($card[1])</dt><dd>30</dd></dl>") | Should -BeTrue
        }
        # This guard has no records here.
        $html | Should -Match 'data-guard="db-call-guard"><h3>db-call-guard</h3>\s*<p>Denials returned: 0</p>\s*<p>No decisions recorded.</p>\s*</article>'
    }

    It 'AC-OBS-12 warns on p95 above the threshold at 30 samples' {
        Write-ObserveFixture $script:Profile 30 1001
        $result = Invoke-ObserveCli $script:Profile @('report')
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stdout | Should -Match '(?s)db-call-guard.*warning'
    }

    It 'AC-OBS-12 marks 29 observations unknown' {
        Write-ObserveFixture $script:Profile 29 1001
        $result = Invoke-ObserveCli $script:Profile @('report')
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stdout | Should -Match '(?s)db-call-guard.*unknown'
    }

    It 'AC-OBS-12 excludes timestamps just outside the UTC report window' {
        Write-ObserveFixture $script:Profile 30
        $root = Join-Path $script:Profile 'tag\observe'
        $path = @(Get-ChildItem -LiteralPath $root -Filter 'events-*.jsonl')[0].FullName
        $old = @{
            ts = [datetime]::UtcNow.AddDays(-7).AddMinutes(-1).ToString('o')
            hook = 'db-call-guard'; event = 'hook.error'; outcome = 'failed'; ms = 1
        } | ConvertTo-Json -Compress
        [System.IO.File]::AppendAllText($path, $old + "`n")
        $result = Invoke-ObserveCli $script:Profile @('report')
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stdout | Should -Match '(?s)## db-call-guard.*?Events: 30; ok: 30; errors: 0'
    }

    It 'AC-OBS-13 counts three malformed lines' {
        $root = Join-Path $script:Profile 'tag\observe'
        [System.IO.Directory]::CreateDirectory($root) | Out-Null
        $day = [datetime]::UtcNow.ToString('yyyyMMdd', [cultureinfo]::InvariantCulture)
        [System.IO.File]::WriteAllLines((Join-Path $root "events-$day.jsonl"), [string[]]@('{', 'garbage', '['))
        $result = Invoke-ObserveCli $script:Profile @('report')
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stdout | Should -Match '3 malformed lines skipped'
    }

    It 'AC-OBS-13 counts invalid timestamps as malformed' {
        $root = Join-Path $script:Profile 'tag\observe'
        [System.IO.Directory]::CreateDirectory($root) | Out-Null
        $day = [datetime]::UtcNow.ToString('yyyyMMdd', [cultureinfo]::InvariantCulture)
        [System.IO.File]::WriteAllText((Join-Path $root "events-$day.jsonl"), '{"ts":"not-a-date"}')
        $result = Invoke-ObserveCli $script:Profile @('report')
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stdout | Should -Match '1 malformed lines skipped'
    }

    It 'AC-OBS-14 prunes old days and preserves unrelated files' {
        $root = Join-Path $script:Profile 'tag\observe'
        [System.IO.Directory]::CreateDirectory($root) | Out-Null
        $old = Join-Path $root ('events-' + [datetime]::UtcNow.AddDays(-40).ToString('yyyyMMdd') + '.jsonl')
        $new = Join-Path $root ('events-' + [datetime]::UtcNow.AddDays(-10).ToString('yyyyMMdd') + '.jsonl')
        foreach ($path in @($old, $new, (Join-Path $root 'notes.txt'), (Join-Path $root 'events-bad.jsonl'))) {
            [System.IO.File]::WriteAllText($path, 'synthetic')
        }
        $result = Invoke-ObserveCli $script:Profile @('prune', '-Days', '30')
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        Test-Path -LiteralPath $old | Should -BeFalse
        foreach ($path in @($new, (Join-Path $root 'notes.txt'), (Join-Path $root 'events-bad.jsonl'))) {
            Test-Path -LiteralPath $path | Should -BeTrue
        }
    }

    It 'AC-OBS-14 prunes oldest files until size is within the cap' {
        $root = Join-Path $script:Profile 'tag\observe'
        [System.IO.Directory]::CreateDirectory($root) | Out-Null
        $paths = foreach ($offset in @(3, 2, 1)) {
            $path = Join-Path $root ('events-' + [datetime]::UtcNow.AddDays(-$offset).ToString('yyyyMMdd') + '.jsonl')
            [System.IO.File]::WriteAllBytes($path, [byte[]]::new(1MB - 10))
            $path
        }
        $result = Invoke-ObserveCli $script:Profile @('prune', '-MaxMB', '2')
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        Test-Path -LiteralPath $paths[0] | Should -BeFalse
        Test-Path -LiteralPath $paths[1] | Should -BeTrue
        Test-Path -LiteralPath $paths[2] | Should -BeTrue
    }

    It 'AC-OBS-14 WhatIf leaves old files untouched' {
        $root = Join-Path $script:Profile 'tag\observe'
        [System.IO.Directory]::CreateDirectory($root) | Out-Null
        $path = Join-Path $root ('events-' + [datetime]::UtcNow.AddDays(-40).ToString('yyyyMMdd') + '.jsonl')
        [System.IO.File]::WriteAllText($path, 'synthetic')
        $result = Invoke-ObserveCli $script:Profile @('prune', '-Days', '30', '-WhatIf')
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        Test-Path -LiteralPath $path | Should -BeTrue
    }

    It 'AC-OBS-14 report and doctor perform default pruning' {
        $root = Join-Path $script:Profile 'tag\observe'
        [System.IO.Directory]::CreateDirectory($root) | Out-Null
        $path = Join-Path $root ('events-' + [datetime]::UtcNow.AddDays(-91).ToString('yyyyMMdd') + '.jsonl')
        foreach ($command in @('report', 'doctor')) {
            [System.IO.File]::WriteAllText($path, 'synthetic')
            $result = Invoke-ObserveCli $script:Profile @($command)
            $result.ExitCode | Should -Be 0 -Because ($result.Stdout + $result.Stderr)
            Test-Path -LiteralPath $path | Should -BeFalse
        }
    }

    It 'doctor flags days when a guard should have run: <Case>' -ForEach @(
        @{ Case = 'edits without the guard'; Hooks = @('session-start', 'file-advisors'); Tag = 'installed'; Expected = 'WARN guard\.activity: files were edited on \d{4}-\d\d-\d\d but' }
        @{ Case = 'a session with no guard at all'; Hooks = @('session-start'); Tag = 'installed'; Expected = 'WARN guard\.activity: sessions started on' }
        @{ Case = 'both recorded'; Hooks = @('session-start', 'file-advisors', 'command-guard'); Tag = 'installed'; Expected = 'PASS guard\.activity' }
        @{ Case = 'events of another TAG version'; Hooks = @('file-advisors'); Tag = '1.0'; Expected = $null }
    ) {
        Install-ObserveProfile $script:Profile
        $root = Join-Path $script:Profile 'tag\observe'
        New-Item -ItemType Directory -Path $root -Force | Out-Null
        $version = $Tag
        if ($Tag -eq 'installed') {
            $version = (Get-Content -LiteralPath (Join-Path $script:Profile '.the-agent-guild-version') -Raw | ConvertFrom-StringData)['version']
            $version | Should -Not -BeNullOrEmpty
        }
        $now = [datetime]::UtcNow
        $lines = foreach ($hook in $Hooks) {
            [ordered]@{ v = 1; ts = $now.ToString('o'); tag = $version; hook = $hook; event = 'hook.completed'; outcome = 'ok'; decision = $null; category = $null; ms = 5 } | ConvertTo-Json -Compress
        }
        [System.IO.File]::WriteAllLines((Join-Path $root "events-$($now.ToString('yyyyMMdd')).jsonl"), [string[]]$lines)
        $result = Invoke-ObserveCli $script:Profile @('doctor')
        if ($Expected) { $result.Stdout | Should -Match $Expected } else { $result.Stdout | Should -Not -Match 'guard\.activity' }
    }

    It 'AC-OBS-15 doctor passes on a fresh install' {
        Install-ObserveProfile $script:Profile
        $result = Invoke-ObserveCli $script:Profile @('doctor')
        $result.ExitCode | Should -Be 0 -Because ($result.Stdout + $result.Stderr)
        $result.Stdout | Should -Not -Match '(?m)^FAIL '
        @($result.Stdout -split "`r?`n" | Where-Object { $_ -match '^PASS (config|exists|parses)\.' }).Count | Should -Be 21
        @($result.Stdout -split "`r?`n" | Where-Object { $_ -match '^(PASS|WARN|FAIL) ' }).Count | Should -Be 29
        $result.Stdout | Should -Match 'Host enforcement is not verified by doctor; see TAG Eval\.'
        Test-Path -LiteralPath (Join-Path $script:Profile 'tag\observe') | Should -BeFalse
    }

    It 'AC-OBS-15 doctor fails when guard is <Case>' -TestCases @(
        @{ Case = 'missing'; Content = $null }
        @{ Case = 'unparsable'; Content = 'param( {' }
        @{ Case = 'not denying'; Content = "'{}'" }
    ) {
        param($Case, $Content)
        Install-ObserveProfile $script:Profile
        $guard = Join-Path $script:Profile 'hooks\the-agent-guild-data\db-call-guard.ps1'
        if ($null -eq $Content) { Remove-Item -LiteralPath $guard }
        else { [System.IO.File]::WriteAllText($guard, $Content) }
        $result = Invoke-ObserveCli $script:Profile @('doctor')
        $result.ExitCode | Should -Be 2 -Because ($result.Stdout + $result.Stderr)
        $result.Stdout | Should -Match '(?m)^FAIL '
        if ($Case -eq 'missing') {
            $result.Stdout -split "`r?`n" | Should -Contain 'FAIL exists.db-call-guard: db-call-guard.ps1 missing'
        }
    }

    It 'AC-OBS-15 doctor runs the registered command of every guard: <Script>' -TestCases @(
        @{ Script = 'the-agent-guild-safety\pre-tool-guards.ps1'; Failed = @('command-guard', 'db-call-guard') }
        @{ Script = 'the-agent-guild-safety\secret-redactor.ps1'; Failed = @('secret-redactor') }
        @{ Script = 'the-agent-guild-data\db-call-guard.ps1'; Failed = @('database-tools') }
    ) {
        param($Script, $Failed)
        Install-ObserveProfile $script:Profile
        [System.IO.File]::WriteAllText((Join-Path $script:Profile "hooks\$Script"), "'{}'")
        Remove-Item -LiteralPath (Join-Path $script:Profile 'hooks\the-agent-guild-safety\tag-gate.ps1')
        $result = Invoke-ObserveCli $script:Profile @('doctor')
        $result.ExitCode | Should -Be 2 -Because ($result.Stdout + $result.Stderr)
        foreach ($name in $Failed) { $result.Stdout | Should -Match "(?m)^FAIL probe\.${name}: " }
        # The missing file does not hide the changed one.
        $result.Stdout | Should -Match '(?m)^FAIL inventory\.hook\.the-agent-guild-safety: missing \(hooks/the-agent-guild-safety/tag-gate\.ps1\)'
        $result.Stdout | Should -Match "(?m)^WARN inventory\.hook\.[a-z-]+: changed \([^)]*$([regex]::Escape($Script.Replace('\', '/')))"
    }

    It 'AC-OBS-15 doctor does not accept the privacy-mode fallback as a working guard' {
        Install-ObserveProfile $script:Profile
        $null = New-Item -ItemType Directory -Path (Join-Path $script:Profile 'tag-data-privacy')
        $null = New-Item -ItemType File -Path (Join-Path $script:Profile 'tag-data-privacy\block-mssql-tool')
        [System.IO.File]::WriteAllText((Join-Path $script:Profile 'hooks\the-agent-guild-data\db-call-guard.ps1'), "throw 'broken'")
        $result = Invoke-ObserveCli $script:Profile @('doctor')
        $result.ExitCode | Should -Be 2 -Because ($result.Stdout + $result.Stderr)
        $result.Stdout | Should -Match '(?m)^FAIL probe\.database-tools: '
    }

    It 'AC-OBS-15 shows a hook that was turned off as off, not failed: <Config>' -TestCases @(
        @{ Config = 'the-agent-guild-guards.json'; Off = @('command-guard', 'db-call-guard'); On = @('database-tools', 'secret-redactor') }
        @{ Config = 'the-agent-guild-safety.json'; Off = @('command-guard', 'secret-redactor'); On = @('db-call-guard', 'database-tools') }
        @{ Config = 'the-agent-guild-data.json'; Off = @('db-call-guard', 'database-tools'); On = @('command-guard', 'secret-redactor') }
    ) {
        param($Config, $Off, $On)
        Install-ObserveProfile $script:Profile
        Rename-Item -LiteralPath (Join-Path $script:Profile "hooks\$Config") -NewName "$Config.disabled"
        $result = Invoke-ObserveCli $script:Profile @('doctor')
        $result.ExitCode | Should -Be 0 -Because ($result.Stdout + $result.Stderr)
        $result.Stdout | Should -Not -Match '(?m)^FAIL '
        foreach ($name in $Off) { $result.Stdout | Should -Match "(?m)^OFF  probe\.${name}: " }
        foreach ($name in $On) { $result.Stdout | Should -Match "(?m)^PASS probe\.${name}: " }
        $result.Stdout | Should -Match "(?m)^OFF  config\.[a-z-]+: $([regex]::Escape($Config)) disabled"
        $report = Invoke-ObserveCli $script:Profile @('report')
        $report.Stdout | Should -Match '(?m)^Status: off'
        $report.Stdout | Should -Not -Match '(?m)^Status: critical'
        $report.Stdout | Should -Match 'Files not from TAG: 0'
    }

    It 'AC-OBS-15 warns if the installed Observe writer is missing' {
        Install-ObserveProfile $script:Profile
        Remove-Item -LiteralPath (Join-Path $script:Profile 'hooks\the-agent-guild-observe\observe.ps1')
        $result = Invoke-ObserveCli $script:Profile @('doctor')
        # AC-USE-2: a missing installed file fails doctor; the writer check itself still only warns.
        $result.ExitCode | Should -Be 2 -Because ($result.Stdout + $result.Stderr)
        $result.Stdout | Should -Match '(?m)^WARN observe\.writer: missing'
        $result.Stdout | Should -Match '(?m)^FAIL inventory\.hook\.the-agent-guild-observe: missing '
    }

    It 'AC-OBS-16 disable and enable control collection' {
        $disabled = Join-Path $script:Profile 'tag\observe\disabled'
        $result = Invoke-ObserveCli $script:Profile @('disable')
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        Test-Path -LiteralPath $disabled | Should -BeTrue
        (Get-Item -LiteralPath $disabled).Length | Should -Be 0
        $result = Invoke-ObserveCli $script:Profile @('status')
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stdout | Should -Match '(?i)\boff\b'
        $result = Invoke-ObserveCli $script:Profile @('enable')
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        Test-Path -LiteralPath $disabled | Should -BeFalse
    }

    It 'AC-OBS-16 status shows event file range and last event timestamp' {
        Write-ObserveFixture $script:Profile 30
        $path = @(Get-ChildItem -LiteralPath (Join-Path $script:Profile 'tag\observe') -Filter 'events-*.jsonl')[0]
        $last = [System.IO.File]::ReadAllLines($path.FullName)[-1] | ConvertFrom-Json -AsHashtable
        $result = Invoke-ObserveCli $script:Profile @('status')
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stdout | Should -Match 'Files: 1'
        $result.Stdout | Should -Match $path.Name.Substring(7, 8)
        $result.Stdout | Should -Match ([regex]::Escape(([datetime]$last.ts).ToUniversalTime().ToString('o')))
    }

    It 'AC-OBS-17 reinstall preserves observe event bytes' {
        Install-ObserveProfile $script:Profile
        $root = Join-Path $script:Profile 'tag\observe'
        [System.IO.Directory]::CreateDirectory($root) | Out-Null
        $path = Join-Path $root 'events-20261201.jsonl'
        [System.IO.File]::WriteAllText($path, "synthetic event`n")
        $hash = (Get-FileHash -LiteralPath $path).Hash
        Install-ObserveProfile $script:Profile
        (Get-FileHash -LiteralPath $path).Hash | Should -BeExactly $hash
    }

    It 'AC-001 lists critical, warning, and unknown hooks in the attention panel' {
        Write-ObserveFixture $script:Profile 100
        Remove-Item -LiteralPath (Join-Path $script:Profile 'hooks\the-agent-guild-core\file-advisors.ps1')
        $result = Invoke-ObserveCli $script:Profile @('dashboard', '-NoOpen')
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $html = [System.IO.File]::ReadAllText((Join-Path $script:Profile 'tag\observe\reports\dashboard.html'))
        $panel = [regex]::Match($html, '(?s)<section[^>]*id="attention"[^>]*>(?<body>.*?)</section>')
        $panel.Success | Should -BeTrue
        $panel.Groups['body'].Value | Should -Match '(?s)session-start.*?unknown'
        $panel.Groups['body'].Value | Should -Match '(?s)file-advisors.*?critical'
        $panel.Groups['body'].Value | Should -Match '(?s)db-call-guard.*?warning'
    }

    It 'AC-001 excludes healthy hooks from an otherwise populated attention panel' {
        Write-ObserveFixture $script:Profile 100
        Add-HealthyHookFixture $script:Profile @('file-advisors')
        $result = Invoke-ObserveCli $script:Profile @('dashboard', '-NoOpen')
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $html = [System.IO.File]::ReadAllText((Join-Path $script:Profile 'tag\observe\reports\dashboard.html'))
        $panel = [regex]::Match($html, '(?s)<section[^>]*id="attention"[^>]*>(?<body>.*?)</section>')
        $panel.Success | Should -BeTrue
        $panel.Groups['body'].Value | Should -Match '(?s)db-call-guard.*?warning'
        $panel.Groups['body'].Value | Should -Match '(?s)session-start.*?unknown'
        $panel.Groups['body'].Value | Should -Not -Match 'file-advisors'
    }

    It 'AC-002 describes an all-healthy panel without claiming proven health' {
        Write-ObserveFixture $script:Profile 30
        Add-HealthyHookFixture $script:Profile @('session-start', 'file-advisors', 'secret-redactor', 'command-guard')
        $result = Invoke-ObserveCli $script:Profile @('dashboard', '-NoOpen')
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $html = [System.IO.File]::ReadAllText((Join-Path $script:Profile 'tag\observe\reports\dashboard.html'))
        $panel = [regex]::Match($html, '(?s)<section[^>]*id="attention"[^>]*>(?<body>.*?)</section>')
        $panel.Success | Should -BeTrue
        $panel.Groups['body'].Value | Should -Match 'No hooks are currently marked for attention\.'
        $panel.Groups['body'].Value | Should -Not -Match '<li>'
    }

    It 'AC-006 links to the dashboard sections' {
        $result = Invoke-ObserveCli $script:Profile @('dashboard', '-NoOpen')
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $html = [System.IO.File]::ReadAllText((Join-Path $script:Profile 'tag\observe\reports\dashboard.html'))
        foreach ($target in @('components', 'hook-health', 'guard-decisions', 'daily-trend-section', 'latest-events')) {
            $html | Should -Match "href=""#$target"""
            $html | Should -Match "id=""$target"""
        }
    }

    It 'AC-007 provides keyboard-focusable regions for wide tables' {
        $result = Invoke-ObserveCli $script:Profile @('dashboard', '-NoOpen')
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $html = [System.IO.File]::ReadAllText((Join-Path $script:Profile 'tag\observe\reports\dashboard.html'))
        $html | Should -Match '(?s)<div class="table-wrap" role="region" tabindex="0" aria-label="Daily trend table">.*?<table id="daily-trend">'
        $html | Should -Match '(?s)<div class="table-wrap" role="region" tabindex="0" aria-label="Latest events table">.*?<table id="events-table">'
    }

    It 'AC-003 explains unknown status when collection is off' {
        Write-ObserveFixture $script:Profile 30
        $disabled = Invoke-ObserveCli $script:Profile @('disable')
        $disabled.ExitCode | Should -Be 0 -Because $disabled.Stderr
        $result = Invoke-ObserveCli $script:Profile @('dashboard', '-NoOpen')
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $html = [System.IO.File]::ReadAllText((Join-Path $script:Profile 'tag\observe\reports\dashboard.html'))
        $panel = [regex]::Match($html, '(?s)<section[^>]*id="attention"[^>]*>(?<body>.*?)</section>')
        $panel.Groups['body'].Value | Should -Match '(?s)db-call-guard.*?unknown'
        $html | Should -Match 'collection is off or fewer than 30 events'
    }

    It 'AC-010 reports a dashboard write failure without a success path' {
        $root = Join-Path $script:Profile 'tag\observe'
        [System.IO.Directory]::CreateDirectory($root) | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $root 'reports'), 'synthetic obstruction')
        $result = Invoke-ObserveCli $script:Profile @('dashboard', '-NoOpen')
        $result.ExitCode | Should -Not -Be 0
        $result.Stderr | Should -Match 'TAG Observe failed:'
        $result.Stdout | Should -Not -Match 'dashboard\.html'
    }

    It 'AC-010 preserves the dashboard and reports its path when opening fails' {
        $command = @'
function Start-Process { param([string]$FilePath) throw 'Synthetic browser failure' }
& (Join-Path $env:COPILOT_HOME 'hooks\the-agent-guild-observe\tag-observe.ps1') dashboard
'@
        $result = Invoke-TestHook -Mode '-Command' -Target $command -WorkingDirectory $TestDrive `
            -Environment @{ COPILOT_HOME = $script:Profile; TAG_OBSERVE = $null }
        $path = Join-Path $script:Profile 'tag\observe\reports\dashboard.html'
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        Test-Path -LiteralPath $path -PathType Leaf | Should -BeTrue
        $result.Stdout | Should -Match ([regex]::Escape("Open the dashboard manually: $path"))
    }

    It 'AC-OBS-19 dashboard writes the page and shows unknown hooks with no observations' {
        $result = Invoke-ObserveCli $script:Profile @('dashboard', '-NoOpen')
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $path = Join-Path $script:Profile 'tag\observe\reports\dashboard.html'
        Test-Path -LiteralPath $path | Should -BeTrue
        $result.Stdout.Trim() | Should -BeExactly $path
        $html = [System.IO.File]::ReadAllText($path)
        foreach ($hook in @('session-start', 'file-advisors', 'db-call-guard', 'secret-redactor', 'command-guard')) {
            $html | Should -Match "(?is)<article class=""card"" data-hook=""$hook"">.*?<span class=""badge status-unknown"">unknown</span>"
        }
    }

    It 'AC-OBS-20 dashboard card math matches report values for the AC-OBS-12 fixture' {
        Write-ObserveFixture $script:Profile 100
        $report = Invoke-ObserveCli $script:Profile @('report')
        $dashboard = Invoke-ObserveCli $script:Profile @('dashboard', '-NoOpen')
        $report.ExitCode | Should -Be 0 -Because $report.Stderr
        $dashboard.ExitCode | Should -Be 0 -Because $dashboard.Stderr
        $reportValues = [regex]::Match(
            $report.Stdout,
            '(?s)## db-call-guard\s+Status: (?<status>\w+)\s+Events: (?<events>\d+);.*?Observed error rate: (?<rate>[\d.]+)%\s+Median: (?<median>\d+) ms; p95: (?<p95>\d+) ms'
        )
        $html = [System.IO.File]::ReadAllText((Join-Path $script:Profile 'tag\observe\reports\dashboard.html'))
        $card = [regex]::Match($html, '(?is)<article class="card" data-hook="db-call-guard">(?<body>.*?)</article>')
        $reportValues.Success | Should -BeTrue
        $card.Success | Should -BeTrue
        foreach ($metric in @('events', 'error-rate', 'median', 'p95')) {
            $dashboardValue = [regex]::Match($card.Groups['body'].Value, "data-metric=""$metric"">(?<value>[^<]*)</")
            $dashboardValue.Success | Should -BeTrue
            $dashboardValue.Groups['value'].Value | Should -BeExactly $reportValues.Groups[$(
                switch ($metric) {
                    'events' { 'events' }
                    'error-rate' { 'rate' }
                    'median' { 'median' }
                    'p95' { 'p95' }
                }
            )].Value
        }
        $dashboardStatus = [regex]::Match($card.Groups['body'].Value, '<span class="badge status-(?<status>\w+)">')
        $dashboardStatus.Groups['status'].Value | Should -BeExactly $reportValues.Groups['status'].Value
    }

    It 'AC-OBS-21 dashboard is self-contained and applies a restrictive CSP' {
        $result = Invoke-ObserveCli $script:Profile @('dashboard', '-NoOpen')
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $html = [System.IO.File]::ReadAllText((Join-Path $script:Profile 'tag\observe\reports\dashboard.html'))
        $html | Should -Not -Match '(?i)<script'
        $html | Should -Not -Match '(?i)https?://'
        $html | Should -Match "default-src 'none'"
    }

    It 'AC-OBS-22 dashboard never includes malformed input as raw HTML' {
        $root = Join-Path $script:Profile 'tag\observe'
        [System.IO.Directory]::CreateDirectory($root) | Out-Null
        $day = [datetime]::UtcNow.ToString('yyyyMMdd', [cultureinfo]::InvariantCulture)
        $raw = '<script>alert(1)</script>'
        [System.IO.File]::WriteAllText((Join-Path $root "events-$day.jsonl"), $raw + "`n")
        $result = Invoke-ObserveCli $script:Profile @('dashboard', '-NoOpen')
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $html = [System.IO.File]::ReadAllText((Join-Path $root 'reports\dashboard.html'))
        $html | Should -Not -BeLike "*$raw*"
        $html | Should -Match '1 malformed lines skipped'
    }

    It 'AC-OBS-22 the dashboard encoding helper escapes HTML metacharacters' {
        $previousHome = $env:COPILOT_HOME
        try {
            $env:COPILOT_HOME = $script:Profile
            . (Join-Path $script:Profile 'hooks\the-agent-guild-observe\tag-observe.ps1') dashboard -NoOpen | Out-Null
            ConvertTo-ObserveHtml -Value '<a&"''>' | Should -BeExactly '&lt;a&amp;&quot;&#39;&gt;'
        }
        finally {
            if ($null -eq $previousHome) { Remove-Item Env:COPILOT_HOME -ErrorAction SilentlyContinue }
            else { $env:COPILOT_HOME = $previousHome }
        }
    }

    It 'AC-OBS-23 dashboard shows the latest 100 events first when 150 are available' {
        Write-ObserveFixture $script:Profile 150
        $eventFile = Get-ChildItem -LiteralPath (Join-Path $script:Profile 'tag\observe') -Filter 'events-*.jsonl' |
            Select-Object -First 1
        $newest = [System.IO.File]::ReadAllLines($eventFile.FullName) |
            ForEach-Object { ConvertFrom-Json -InputObject $_ -AsHashtable } |
            Sort-Object { ([datetime]$_['ts']).ToUniversalTime() } -Descending |
            Select-Object -First 1
        $expectedTs = ([datetime]$newest['ts']).ToUniversalTime().ToString('o', [cultureinfo]::InvariantCulture)
        $result = Invoke-ObserveCli $script:Profile @('dashboard', '-NoOpen')
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $html = [System.IO.File]::ReadAllText((Join-Path $script:Profile 'tag\observe\reports\dashboard.html'))
        @([regex]::Matches($html, '<tr data-event-row="true"')).Count | Should -Be 100
        $firstRow = [regex]::Match($html, '<tr data-event-row="true" data-event-ts="(?<ts>[^"]+)"')
        $firstRow.Success | Should -BeTrue
        $firstRow.Groups['ts'].Value | Should -BeExactly $expectedTs
    }

    It 'AC-OBS-24 dashboard overwrites the existing page on each run' {
        $first = Invoke-ObserveCli $script:Profile @('dashboard', '-NoOpen')
        $second = Invoke-ObserveCli $script:Profile @('dashboard', '-NoOpen')
        $first.ExitCode | Should -Be 0 -Because $first.Stderr
        $second.ExitCode | Should -Be 0 -Because $second.Stderr
        $reports = Join-Path $script:Profile 'tag\observe\reports'
        @(Get-ChildItem -LiteralPath $reports -Filter 'dashboard.html' -File).Count | Should -Be 1
    }

    It 'AC-OBS-24 dashboard excludes events older than the requested window' {
        Write-ObserveFixture $script:Profile 30
        $root = Join-Path $script:Profile 'tag\observe'
        $path = @(Get-ChildItem -LiteralPath $root -Filter 'events-*.jsonl')[0].FullName
        $oldTimestamp = [datetime]::UtcNow.AddDays(-3).ToString('o', [cultureinfo]::InvariantCulture)
        $old = @{
            ts = $oldTimestamp; hook = 'db-call-guard'; event = 'hook.error'
            outcome = 'failed'; decision = 'none'; category = 'Modify'; ms = 1
        } | ConvertTo-Json -Compress
        [System.IO.File]::AppendAllText($path, $old + "`n")
        $result = Invoke-ObserveCli $script:Profile @('dashboard', '-NoOpen', '-Days', '1')
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $html = [System.IO.File]::ReadAllText((Join-Path $root 'reports\dashboard.html'))
        $html | Should -Not -Match ([regex]::Escape($oldTimestamp))
        $html | Should -Match 'data-metric="events">30</'
    }
}
