BeforeAll {
    . (Join-Path $PSScriptRoot '..\HookTestHelpers.ps1')
    $script:RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path
    $script:Utf8 = [System.Text.UTF8Encoding]::new($false)

    function Invoke-ReportCli {
        param([string[]]$Arguments)
        $cli = Join-Path $script:Profile 'hooks\the-agent-guild-observe\tag-observe.ps1'
        $result = Invoke-TestHook -Mode '-Command' -Target "& '$cli' $($Arguments -join ' '); exit `$LASTEXITCODE" `
            -WorkingDirectory $TestDrive -Environment @{ COPILOT_HOME = $script:Profile; TAG_OBSERVE = $null } -TimeoutSeconds 30
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stdout
    }

    function Get-Html {
        param([string[]]$Arguments = @())
        $null = Invoke-ReportCli (@('dashboard', '-NoOpen') + $Arguments)
        [System.IO.File]::ReadAllText((Join-Path $script:Profile 'tag\observe\reports\dashboard.html'))
    }

    function Get-Section {
        param([string]$Html, [string]$Id)
        $match = [regex]::Match($Html, "(?s)<section id=""$Id"".*?</section>")
        $match.Success | Should -BeTrue -Because "section $Id exists"
        $match.Value
    }

    function Enable-Usage {
        param([double]$DaysAgo = 20)
        $text = [datetime]::UtcNow.AddDays(-$DaysAgo).ToString('o', [cultureinfo]::InvariantCulture)
        [System.IO.File]::WriteAllText((Join-Path $script:Root 'usage-enabled'), $text, $script:Utf8)
    }

    function Add-Usage {
        param([string]$Kind, [string]$Name, [string]$Action, [string]$Outcome = 'ok', [int]$Count = 1, [double]$DaysAgo = 0.01)
        $time = [datetime]::UtcNow.AddDays(-$DaysAgo)
        $line = [ordered]@{ v = 1; ts = $time.ToString('o'); tag = '2.0'; kind = $Kind; name = $Name; action = $Action; outcome = $Outcome } | ConvertTo-Json -Compress
        $path = Join-Path $script:Root "usage-$($time.ToString('yyyyMMdd', [cultureinfo]::InvariantCulture)).jsonl"
        [System.IO.File]::AppendAllText($path, "$line`n" * $Count, $script:Utf8)
    }

    function Add-Fixture {
        Add-Usage 'agent' 'guardian' 'started' -Count 3
        Add-Usage 'skill' 'implementer' 'invoked' -Count 4
        Add-Usage 'skill' 'implementer' 'invoked' 'failed' -Count 2
        Add-Usage 'skill' 'implementer' 'read' -Count 7
        Add-Usage 'skill' 'tdd-standards' 'read' -Count 5
        Add-Usage 'mcp' 'list_tables' 'called' -Count 6
        Add-Usage 'mcp' 'check_query' 'called' 'failed'
        Add-Usage 'agent' 'architect' 'started' -DaysAgo 12
    }

    $script:Installed = Join-Path ([System.IO.Path]::GetFullPath($TestDrive)) 'installed'
    $install = Invoke-TestHook -Mode '-File' -Target (Join-Path $script:RepoRoot 'install.ps1') -TimeoutSeconds 60 `
        -WorkingDirectory $TestDrive -Environment @{ INSTALL_TARGET_ROOT = $script:Installed; COPILOT_HOME = $script:Installed }
    $install.ExitCode | Should -Be 0 -Because ($install.Stdout + $install.Stderr)
    $script:AgentCount = @(Get-ChildItem -LiteralPath (Join-Path $script:RepoRoot 'agents') -Filter '*.agent.md').Count
    $script:SkillCount = @(Get-ChildItem -LiteralPath (Join-Path $script:RepoRoot 'skills') -Directory |
            Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'SKILL.md') }).Count
}

Describe 'TAG Observe usage in the report and dashboard' {
    BeforeEach {
        $script:Profile = Join-Path ([System.IO.Path]::GetFullPath($TestDrive)) ([guid]::NewGuid().ToString('N'))
        Copy-Item -LiteralPath $script:Installed -Destination $script:Profile -Recurse
        $script:Root = Join-Path $script:Profile 'tag\observe'
        [System.IO.Directory]::CreateDirectory($script:Root) | Out-Null
    }

    It 'AC-USE-20 shows a reminder with a working command while usage is off' {
        Add-Fixture
        $html = Get-Html
        $usage = Get-Section $html 'usage'
        $usage | Should -Match 'Usage recording is off'
        $usage | Should -Not -Match '<table|implementer'
        $html | Should -Not -Match 'id="not-seen"'
        Get-Section $html 'attention' | Should -Not -Match '(?i)usage'
        $report = Invoke-ReportCli @('report')
        $report | Should -Match 'Usage recording is off'
        $report | Should -Not -Match 'implementer'
        $command = [System.Net.WebUtility]::HtmlDecode([regex]::Match($usage, '<code>(.*?enable-usage)</code>').Groups[1].Value)
        $run = Invoke-TestHook -Mode '-Command' -Target $command -WorkingDirectory $TestDrive -TimeoutSeconds 30 `
            -Environment @{ COPILOT_HOME = $script:Profile; TAG_OBSERVE = $null }
        $run.ExitCode | Should -Be 0 -Because $run.Stderr
        Test-Path -LiteralPath (Join-Path $script:Root 'usage-enabled') | Should -BeTrue
        $html = Get-Html
        $html | Should -Not -Match 'Usage recording is off'
        Get-Section $html 'attention' | Should -Not -Match '(?i)usage'
    }

    It 'AC-USE-14 shows the same usage numbers in the report and dashboard' {
        Enable-Usage
        Add-Fixture
        $report = Invoke-ReportCli @('report')
        $report | Should -Match '- agent guardian: starts: 3; last seen: \d{4}-\d\d-\d\d \d\d:\d\d'
        $report | Should -Match '- skill implementer: calls: 6; failed: 2; file reads: 7; last seen: '
        $report | Should -Match '- skill tdd-standards: calls: 0; failed: 0; file reads: 5; last seen: '
        $report | Should -Match '- mcp list_tables: calls: 6; failed: 0; last seen: '
        $report | Should -Match '- mcp check_query: calls: 1; failed: 1; last seen: '
        $report | Should -Not -Match 'agent architect: starts' -Because 'it is outside the 7-day window'
        $usage = Get-Section (Get-Html) 'usage'
        foreach ($row in @('guardian</th><td>3', 'implementer</th><td>6</td><td>2</td><td>7', 'tdd-standards</th><td>0</td><td>0</td><td>5',
                'list_tables</th><td>6</td><td>0', 'check_query</th><td>1</td><td>1')) {
            $usage | Should -Match ([regex]::Escape("<th scope=""row"">$row</td>"))
        }
        $usage | Should -Not -Match 'architect'
        Get-Section (Get-Html @('-Days', '15')) 'usage' | Should -Match 'architect</th><td>1</td>'
    }

    It 'shows how many components were seen, in the report and dashboard' {
        Enable-Usage
        Add-Fixture
        $report = Invoke-ReportCli @('report')
        $report | Should -Match '(?m)^Agents: .*unknown: 0; seen: 1\r?$'
        $report | Should -Match '(?m)^Skills: .*unknown: 0; seen: 2\r?$'
        $report | Should -Match '(?m)^MCP server: .*unknown: 0; seen: 1\r?$'
        $components = Get-Section (Get-Html) 'components'
        $components | Should -Match 'Agents</th>(?:<td>\d+</td>){5}<td>1</td>'
        $components | Should -Match 'Skills</th>(?:<td>\d+</td>){5}<td>2</td>'
    }

    It 'AC-USE-16 says that instruction loading is not observable, with usage <State>' -TestCases @(@{ State = 'on' }, @{ State = 'off' }) {
        param($State)
        if ($State -eq 'on') { Enable-Usage }
        Invoke-ReportCli @('report') | Should -Match '(?m)^Instructions: .*unknown: 0; seen: loading not observable\r?$'
        $components = Get-Section (Get-Html) 'components'
        $components | Should -Match 'Instructions</th>(?:<td>\d+</td>){5}<td>loading not observable</td>'
        if ($State -eq 'off') { $components | Should -Match 'Agents</th>(?:<td>\d+</td>){5}<td>usage off</td>' }
    }

    It 'shows in the header whether usage recording is on' {
        Get-Html | Should -Match '(?s)<header.*Usage recording: off</p>.*</header>'
        Enable-Usage
        Get-Html | Should -Match '(?s)<header.*Usage recording: on</p>.*</header>'
    }

    It 'AC-USE-15 lists unseen components only when usage was on for the whole window' {
        Enable-Usage -DaysAgo 2.5
        Add-Fixture
        $html = Get-Html
        $section = Get-Section $html 'not-seen'
        $section | Should -Match 'Usage was on for 2 of 7 days'
        $section | Should -Not -Match 'brainstorming'
        Invoke-ReportCli @('report') | Should -Match 'Usage was on for 2 of 7 days'
        Enable-Usage -DaysAgo 8
        $section = Get-Section (Get-Html) 'not-seen'
        $section | Should -Match 'Not seen does not mean not needed'
        $section | Should -Match "Agents \($($script:AgentCount - 1)\)"
        $section | Should -Match "Skills \($($script:SkillCount - 2)\)"
        $section | Should -Match 'brainstorming'
        $section | Should -Match 'architect'
        # guardian is also a skill, which was not used, so check the agent list alone.
        ($section -split '<h3>Skills')[0] | Should -Not -Match 'guardian</li>'
        $section | Should -Not -Match 'implementer|tdd-standards'
        Invoke-ReportCli @('report') | Should -Match "Skills not seen \($($script:SkillCount - 2)\): .*brainstorming"
    }

    It 'does not list unseen components when <Case>' -TestCases @(
        @{ Case = 'the start time is unreadable'; Text = 'edited' }
        @{ Case = 'the start time is in the future'; Text = '2999-01-01T00:00:00Z' }
    ) {
        param($Text)
        Enable-Usage
        [System.IO.File]::WriteAllText((Join-Path $script:Root 'usage-enabled'), $Text)
        $section = Get-Section (Get-Html) 'not-seen'
        $section | Should -Not -Match 'brainstorming'
    }

    It 'says that usage is paused while collection is off, and keeps the numbers' {
        Enable-Usage
        Add-Fixture
        $null = Invoke-ReportCli @('disable')
        $html = Get-Html
        $usage = Get-Section $html 'usage'
        $usage | Should -Match 'paused'
        $usage | Should -Match 'implementer'
        Get-Section $html 'not-seen' | Should -Not -Match 'brainstorming'
    }

    It 'AC-USE-17 never shows hostile or malformed usage lines' {
        Enable-Usage
        Add-Usage 'skill' 'implementer' 'invoked'
        Add-Usage 'skill' '<script>alert(1)</script>' 'invoked'
        Add-Usage 'agent' 'has space' 'started'
        Add-Usage 'instruction' 'core-behavior' 'started'
        Add-Usage 'skill' 'implementer' 'started'
        Add-Usage 'mcp' 'list_tables' 'called' 'odd-outcome'
        $file = @(Get-ChildItem -LiteralPath $script:Root -Filter 'usage-*.jsonl')[0].FullName
        [System.IO.File]::AppendAllText($file, "not json <b>`n7`n{`"ts`":`"x`"}`n")
        $html = Get-Html
        $html | Should -Not -Match '(?i)<script|https?://|<b>|has space|odd-outcome'
        $html | Should -Match "default-src 'none'"
        $usage = Get-Section $html 'usage'
        $usage | Should -Match 'implementer</th><td>1</td>'
        $usage | Should -Match '8 malformed usage lines skipped'
        $usage | Should -Not -Match 'list_tables'
        $html | Should -Match '<p>0 malformed lines skipped</p>'
    }

    It 'shows what the data privacy server allowed and refused, and hides unexpected lines' {
        $now = [datetime]::UtcNow
        $lines = @(
            foreach ($i in 1..3) { "{`"v`":1,`"ts`":`"$($now.ToString('o'))`",`"tool`":`"check_query`",`"decision`":`"allow`",`"reason`":`"ok`"}" }
            foreach ($i in 1..2) { "{`"v`":1,`"ts`":`"$($now.ToString('o'))`",`"tool`":`"read_extract`",`"decision`":`"deny`",`"reason`":`"pii_detected`"}" }
            # Python writes the offset instead of Z.
            "{`"v`":1,`"ts`":`"$($now.ToString('yyyy-MM-ddTHH:mm:ss.ffffff'))+00:00`",`"tool`":`"read_extract`",`"decision`":`"deny`",`"reason`":`"blocked_column`"}"
            "{`"v`":1,`"ts`":`"$($now.AddDays(-20).ToString('o'))`",`"tool`":`"list_tables`",`"decision`":`"allow`",`"reason`":`"ok`"}"
            "{`"v`":1,`"ts`":`"$($now.ToString('o'))`",`"tool`":`"<b>x`",`"decision`":`"allow`",`"reason`":`"ok`"}"
            "{`"v`":1,`"ts`":`"$($now.ToString('o'))`",`"tool`":`"list_tables`",`"decision`":`"maybe`",`"reason`":`"ok`"}"
            'not json'
        )
        $day = $now.ToString('yyyyMMdd', [cultureinfo]::InvariantCulture)
        [System.IO.File]::WriteAllLines((Join-Path $script:Root "mcp-$day.jsonl"), [string[]]$lines)

        $report = Invoke-ReportCli @('report')
        $report | Should -Match '(?m)^- check_query: allowed: 3; refused: 0\r?$'
        $report | Should -Match '(?m)^- read_extract: allowed: 0; refused: 3 \(blocked_column: 1, pii_detected: 2\)\r?$'
        $report | Should -Not -Match '- list_tables'

        $section = Get-Section (Get-Html) 'mcp-decisions'
        $section | Should -Match 'read_extract</th><td>0</td><td>3</td><td>blocked_column: 1, pii_detected: 2<'
        $section | Should -Match '3 malformed lines skipped'
        $section | Should -Not -Match '<b>|list_tables'
    }

    It 'explains an empty window and the limits of the counts' {
        Enable-Usage
        $html = Get-Html
        $usage = Get-Section $html 'usage'
        $usage | Should -Match 'No TAG agents were started as subagents'
        $usage | Should -Match 'Agents you pick yourself are not counted'
        $html | Should -Match 'href="#usage"'
        $html | Should -Match 'href="#not-seen"'
    }

    It 'leaves SKIPPED rows out of the latest events and says how many' {
        $day = [datetime]::UtcNow.ToString('yyyyMMdd', [cultureinfo]::InvariantCulture)
        $lines = foreach ($i in 1..130) {
            [ordered]@{
                v = 1; ts = [datetime]::UtcNow.AddSeconds(-$i).ToString('o'); tag = '2.0'; hook = 'db-call-guard'; event = 'safeguard.decision'
                outcome = $(if ($i -le 120) { 'SKIPPED' } else { 'CLEAN' }); decision = 'none'; category = $null; ms = 5
            } | ConvertTo-Json -Compress
        }
        [System.IO.File]::WriteAllLines((Join-Path $script:Root "events-$day.jsonl"), [string[]]$lines)
        $html = Get-Html
        $events = Get-Section $html 'latest-events'
        @([regex]::Matches($events, 'data-event-row="true"')).Count | Should -Be 10
        $events | Should -Not -Match '<td>SKIPPED</td>'
        $events | Should -Match '120 SKIPPED events are left out'
        $html | Should -Match 'data-metric="events">130<'
    }
}
