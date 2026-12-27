BeforeAll {
    . (Join-Path $PSScriptRoot '..\HookTestHelpers.ps1')
    $script:RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path
    $script:Utf8 = [System.Text.UTF8Encoding]::new($false)
    # Noon keeps every fixture record on its intended UTC day.
    $script:Today = [datetime]::UtcNow.Date

    function Invoke-HistoryCli {
        param([string[]]$Arguments)
        $cli = Join-Path $script:Profile 'hooks\the-agent-guild-observe\tag-observe.ps1'
        $result = Invoke-TestHook -Mode '-Command' -Target "& '$cli' $($Arguments -join ' '); exit `$LASTEXITCODE" `
            -WorkingDirectory $TestDrive -Environment @{ COPILOT_HOME = $script:Profile; TAG_OBSERVE = $null } -TimeoutSeconds 30
        $result.ExitCode | Should -Be 0 -Because ($result.Stdout + $result.Stderr)
        $result.Stdout
    }

    function Get-DayPath {
        param([string]$Prefix, [int]$DaysAgo)
        Join-Path $script:Root "$Prefix-$($script:Today.AddDays(-$DaysAgo).ToString('yyyyMMdd', [cultureinfo]::InvariantCulture)).jsonl"
    }

    function Add-Record {
        param([string]$Prefix, [int]$DaysAgo, [System.Collections.IDictionary]$Fields, [int]$Count = 1)
        $record = [ordered]@{ v = 1; ts = $script:Today.AddDays(-$DaysAgo).AddHours(12).ToString('o', [cultureinfo]::InvariantCulture) }
        foreach ($key in $Fields.Keys) { $record[$key] = $Fields[$key] }
        [System.IO.File]::AppendAllText((Get-DayPath $Prefix $DaysAgo), (($record | ConvertTo-Json -Compress) + "`n") * $Count, $script:Utf8)
    }

    function Add-GuardEvent {
        param([int]$DaysAgo, [int]$Count = 1, [string]$Decision = 'none', [string]$Kind = 'safeguard.decision')
        Add-Record 'events' $DaysAgo @{ hook = 'command-guard'; event = $Kind; outcome = 'ALLOWED'; decision = $Decision; ms = 5 } $Count
    }

    function Get-HistoryText {
        # The History part of the text report, without its heading.
        param([string[]]$Arguments = @())
        $report = (Invoke-HistoryCli (@('report') + $Arguments)).Replace("`r", '')
        $start = $report.IndexOf("## History (UTC days)`n")
        $start | Should -BeGreaterThan 0
        $rest = $report.Substring($start)
        $rest.Substring(0, $rest.IndexOf("`n`n"))
    }

    function Get-HistoryHtml {
        param([string[]]$Arguments = @())
        $null = Invoke-HistoryCli (@('dashboard', '-NoOpen') + $Arguments)
        $html = [System.IO.File]::ReadAllText((Join-Path $script:Profile 'tag\observe\reports\dashboard.html')).Replace("`r", '')
        $start = $html.IndexOf('<section id="history"')
        $start | Should -BeGreaterThan $html.IndexOf('<section id="evolve"')
        $start | Should -BeLessThan $html.IndexOf('<section id="components"')
        $html | Should -Match 'href="#history"'
        $html.Substring($start, $html.IndexOf('</section>', $start) - $start)
    }
}

Describe 'TAG Observe history' {
    BeforeEach {
        $script:Profile = Join-Path ([System.IO.Path]::GetFullPath($TestDrive)) ([guid]::NewGuid().ToString('N'))
        $hooks = Join-Path $script:Profile 'hooks\the-agent-guild-observe'
        $null = [System.IO.Directory]::CreateDirectory($hooks)
        foreach ($name in 'observe.ps1', 'tag-observe.ps1') {
            Copy-Item -LiteralPath (Join-Path $script:RepoRoot "hooks\the-agent-guild-observe\$name") -Destination $hooks
        }
        $script:Root = Join-Path $script:Profile 'tag\observe'
        $null = [System.IO.Directory]::CreateDirectory($script:Root)
    }

    It 'AC-HIS-1 <Command> keeps 90 days and deletes day 91' -ForEach @(
        @{ Command = 'report' }, @{ Command = 'dashboard' }, @{ Command = 'doctor' }, @{ Command = 'prune' }
    ) {
        foreach ($prefix in 'events', 'usage', 'mcp') {
            foreach ($day in 0, 31, 90, 91) { [System.IO.File]::WriteAllText((Get-DayPath $prefix $day), "{}`n") }
        }
        $cli = Join-Path $script:Profile 'hooks\the-agent-guild-observe\tag-observe.ps1'
        # This minimal profile makes doctor exit with 2, which does not matter here.
        $result = Invoke-TestHook -Mode '-Command' -Target "& '$cli' $Command $(if ($Command -eq 'dashboard') { '-NoOpen' }); exit `$LASTEXITCODE" `
            -WorkingDirectory $TestDrive -Environment @{ COPILOT_HOME = $script:Profile; TAG_OBSERVE = $null } -TimeoutSeconds 30
        $result.ExitCode | Should -BeIn @(0, 2) -Because $result.Stderr
        foreach ($prefix in 'events', 'usage', 'mcp') {
            foreach ($day in 0, 31, 90) { Test-Path -LiteralPath (Get-DayPath $prefix $day) | Should -BeTrue -Because "$prefix day $day" }
            Test-Path -LiteralPath (Get-DayPath $prefix 91) | Should -BeFalse -Because "$prefix day 91"
        }
    }

    It 'AC-HIS-2 the size limit deletes the oldest day first, across record types' {
        foreach ($item in @('events', 80), @('usage', 70), @('mcp', 2), @('events', 1)) {
            [System.IO.File]::WriteAllBytes((Get-DayPath $item[0] $item[1]), [byte[]]::new(1MB - 10))
        }
        $null = Invoke-HistoryCli @('prune', '-MaxMB', '2')
        Test-Path -LiteralPath (Get-DayPath 'events' 80) | Should -BeFalse
        Test-Path -LiteralPath (Get-DayPath 'usage' 70) | Should -BeFalse
        Test-Path -LiteralPath (Get-DayPath 'mcp' 2) | Should -BeTrue
        Test-Path -LiteralPath (Get-DayPath 'events' 1) | Should -BeTrue
    }

    It 'AC-HIS-3 puts records in the block of their UTC day' {
        Add-GuardEvent 0 1
        Add-GuardEvent 29 2
        Add-GuardEvent 30 4
        Add-GuardEvent 59 8
        Add-GuardEvent 60 16
        Add-GuardEvent 89 32
        Add-GuardEvent 90 64
        $text = Get-HistoryText
        $text | Should -Match '(?m)^- Hook health, days with records: 2 \| 2 \| 2$'
        $text | Should -Match '(?m)^- Hook health, command-guard: 3 events, 0 errors, 0 denied \| 12 events, 0 errors, 0 denied \| 48 events, 0 errors, 0 denied$'
    }

    It 'AC-HIS-4 separates no data from zero' {
        Add-GuardEvent 1 3
        Add-GuardEvent 2 2 'deny'
        Add-GuardEvent 3 1 'none' 'hook.error'
        Add-GuardEvent 65 1
        Add-Record 'mcp' 40 @{ tool = 'check_query'; decision = 'allow'; reason = 'ok' }
        $text = Get-HistoryText
        $text | Should -Match '(?m)^- Hook health, days with records: 3 \| no data \| 1$'
        $text | Should -Match '(?m)^- Hook health, command-guard: 6 events, 1 errors, 2 denied \| no data \| 1 events, 0 errors, 0 denied$'
        $text | Should -Match '(?m)^- Hook health, file-advisors: 0 events, 0 errors \| no data \| 0 events, 0 errors$'
        $text | Should -Match '(?m)^- Data privacy server, calls: no data \| 1 allowed, 0 refused \| no data$'
    }

    It 'shows usage per kind when usage is on, and leaves it out when it is off' {
        Add-Record 'usage' 1 @{ kind = 'agent'; name = 'guardian'; action = 'started'; outcome = 'ok' } 3
        Add-Record 'usage' 1 @{ kind = 'skill'; name = 'tester'; action = 'invoked'; outcome = 'ok' } 2
        Add-Record 'usage' 1 @{ kind = 'skill'; name = 'tester'; action = 'read'; outcome = 'ok' } 5
        Add-Record 'usage' 35 @{ kind = 'mcp'; name = 'list_tables'; action = 'called'; outcome = 'ok' } 4
        Get-HistoryText | Should -Not -Match '(?m)^- Usage'
        [System.IO.File]::WriteAllText((Join-Path $script:Root 'usage-enabled'), $script:Today.AddDays(-40).ToString('o'))
        $text = Get-HistoryText
        $text | Should -Match '(?m)^- Usage, agent starts: 3 \| 0 \| no data$'
        $text | Should -Match '(?m)^- Usage, skill calls: 2 \| 0 \| no data$'
        $text | Should -Match '(?m)^- Usage, skill file reads: 5 \| 0 \| no data$'
        $text | Should -Match '(?m)^- Usage, MCP tool calls: 0 \| 4 \| no data$'
    }

    It 'AC-HIS-5 keeps the blocks the same for every window' {
        Add-GuardEvent 1 3
        Add-GuardEvent 20 4
        Add-GuardEvent 45 5
        Get-HistoryText @('-Days', '1') | Should -BeExactly (Get-HistoryText @('-Days', '60'))
        $report = Invoke-HistoryCli @('report', '-Days', '60')
        $report | Should -Match '(?s)## command-guard.*?Events: 12;'
        (Invoke-HistoryCli @('report')) | Should -Match '(?s)## command-guard.*?Events: 3;'
    }

    It 'shows the same numbers in the dashboard as in the report' {
        Add-GuardEvent 1 3
        Add-GuardEvent 2 2 'deny'
        Add-GuardEvent 70 7
        $text = Get-HistoryText
        $section = Get-HistoryHtml
        $cells = @([regex]::Matches($section, '<tr><th scope="row">([^<]*)</th><td>([^<]*)</td><td>([^<]*)</td><td>([^<]*)</td></tr>') |
                ForEach-Object { "- $($_.Groups[1].Value): $($_.Groups[2].Value) | $($_.Groups[3].Value) | $($_.Groups[4].Value)" })
        $cells.Count | Should -BeGreaterThan 8
        $cells | Should -Be @($text.Split("`n") | Where-Object { $_.StartsWith('- ') })
        $section | Should -Match 'Days 1-30'
        $section | Should -Match 'Days 61-90'
        $section | Should -Match '<div class="table-wrap" role="region" tabindex="0" aria-label="History table">'
    }

    It 'AC-HIS-6 counts a mixed file as the previous reader did' {
        $stamp = $script:Today.AddDays(-1).AddHours(12)
        $utc = $stamp.ToString('o', [cultureinfo]::InvariantCulture)
        $lines = [string[]]@(
            "{`"ts`":`"$utc`",`"hook`":`"command-guard`",`"event`":`"hook.completed`",`"outcome`":`"ALLOWED`",`"ms`":3}"
            "{`"ts`":`"$($stamp.ToString('yyyy-MM-ddTHH:mm:ss.ffffff'))+00:00`",`"hook`":`"command-guard`",`"event`":`"safeguard.decision`",`"decision`":`"deny`",`"ms`":1.5}"
            "{`"ts`":`"$($stamp.AddHours(2).ToString('yyyy-MM-ddTHH:mm:ss'))+02:00`",`"hook`":`"command-guard`",`"event`":`"hook.error`",`"ms`":null}"
            "{`"ts`":`"$utc`",`"hook`":`"unknown-hook`",`"event`":`"hook.completed`"}"
            "{`"ts`":`"$utc`",`"hook`":null}"
            "{`"ts`":`"$utc`",`"hook`":`"command-guard`",`"event`":`"hook.completed`",`"extra`":{`"a`":[1,2]}}"
            "{`"ts`":`"$($script:Today.AddYears(-1).ToString('o'))`",`"hook`":`"command-guard`",`"event`":`"hook.completed`"}"
            '{"ts":null,"hook":"command-guard"}', '{"hook":"command-guard"}', '{"ts":"not-a-date"}', '{"ts":true}'
            '', '{', '[', '[]', 'null', '1', '"text"', 'garbage', "{`"ts`":`"$utc`",`"hook`":`"comm"
        )
        [System.IO.File]::WriteAllLines((Get-DayPath 'events' 1), $lines)

        # The previous reader, kept here as the reference.
        $expected = @{ Records = 0; Errors = 0; Denied = 0; Malformed = 0 }
        $cutoff = [datetime]::UtcNow.AddDays(-7)
        foreach ($line in $lines) {
            try {
                $record = ConvertFrom-Json -InputObject $line -AsHashtable -ErrorAction Stop
                if ($record -isnot [System.Collections.IDictionary] -or $null -eq $record['ts']) { throw [System.FormatException]::new() }
                $value = $record['ts']
                $text = if ($value -is [datetime]) { $value.ToString('o', [cultureinfo]::InvariantCulture) } else { [string]$value }
                $time = [datetime]::Parse($text, [cultureinfo]::InvariantCulture, 'RoundtripKind').ToUniversalTime()
                if ($time -ge $cutoff -and [string]$record['hook'] -ceq 'command-guard') {
                    $expected.Records++
                    if ($record['event'] -ceq 'hook.error') { $expected.Errors++ }
                    if ($record['decision'] -ceq 'deny') { $expected.Denied++ }
                }
            }
            catch { $expected.Malformed++ }
        }
        $expected.Records | Should -Be 4
        $expected.Malformed | Should -Be 13

        $report = Invoke-HistoryCli @('report')
        $report | Should -Match "(?m)^$($expected.Malformed) malformed lines skipped"
        $report | Should -Match "(?s)## command-guard.*?Events: $($expected.Records); ok: 3; errors: $($expected.Errors)"
        $report | Should -Match "Denials returned: $($expected.Denied)"
        $report | Should -Match 'Median: 2 ms; p95: 3 ms; max: 3 ms / 5000 ms; n: 2'
        $report | Should -Match "- Hook health, command-guard: 4 events, $($expected.Errors) errors, $($expected.Denied) denied \| no data"
    }
}
