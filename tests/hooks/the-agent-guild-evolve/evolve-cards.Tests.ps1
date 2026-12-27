BeforeAll {
    . (Join-Path $PSScriptRoot '..\HookTestHelpers.ps1')
    $script:RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path
    $script:TestRoot = [System.IO.Path]::GetFullPath($TestDrive)
    foreach ($file in 'the-agent-guild-observe\observe.ps1', 'the-agent-guild-evolve\evolve.ps1', 'the-agent-guild-evolve\evolve-cards.ps1') {
        . (Join-Path $script:RepoRoot "hooks\$file")
    }
    $script:Saved = @{ Home = $env:COPILOT_HOME; Observe = $env:TAG_OBSERVE }
    $env:TAG_OBSERVE = ''
    # The same day for every record, also when the test runs at midnight.
    $script:Now = [datetime]::UtcNow.Date.AddHours(12)

    function Get-DayName { param([int]$DaysAgo) $script:Now.AddDays(-$DaysAgo).ToString('yyyyMMdd', [cultureinfo]::InvariantCulture) }

    function Add-Card {
        # One record for each day.
        param([string]$Code, [int[]]$DaysAgo, [string]$Project = 'unnamed', [int]$Count = 1, [string]$Source)
        if (-not $Source) { $Source = switch ($Code.Split('/')[0]) { 'ruff' { 'check' } 'check' { 'check' } 'gate' { 'gate' } 'session' { 'session' } default { 'tool' } } }
        foreach ($day in $DaysAgo) {
            $line = [ordered]@{ v = 1; ts = $script:Now.AddDays(-$day).ToString('o'); tag = '2.0'; source = $Source; code = $Code; project = $Project } | ConvertTo-Json -Compress
            [System.IO.File]::AppendAllText((Join-Path $script:Root "evolve-$(Get-DayName $day).jsonl"), "$line`n" * $Count)
        }
    }

    function Get-Summary { Get-TagEvolveSummary -Now $script:Now }

    function Invoke-ProfileCli {
        param([string]$Arguments, [string]$Script = 'the-agent-guild-evolve\tag-evolve.ps1')
        $result = Invoke-TestHook -Mode '-Command' -Target "& '$(Join-Path $script:Profile "hooks\$Script")' $Arguments; exit `$LASTEXITCODE" `
            -WorkingDirectory $script:TestRoot -Environment @{ COPILOT_HOME = $script:Profile; TAG_OBSERVE = $null } -TimeoutSeconds 30
        $result.ExitCode | Should -Be 0 -Because ($result.Stdout + $result.Stderr)
        $result.Stdout.Replace("`r", '')
    }

    function Get-Report { Invoke-ProfileCli 'report' 'the-agent-guild-observe\tag-observe.ps1' }

    function Get-DashboardHtml {
        $null = Invoke-ProfileCli 'dashboard -NoOpen' 'the-agent-guild-observe\tag-observe.ps1'
        [System.IO.File]::ReadAllText((Join-Path $script:Profile 'tag\observe\reports\dashboard.html')).Replace("`r", '')
    }

    function Write-Decision {
        param([string]$Code, [int]$DaysAgo, [int]$Days = 3, [int]$ActiveDays = 20, [string]$Scope = 'all projects', [string]$Decision = 'accepted', [string]$Project = '')
        $item = [ordered]@{ code = $Code; project = $Project; decision = $Decision; scope = $Scope; date = $script:Now.AddDays(-$DaysAgo).ToString('yyyy-MM-dd'); days = $Days; activeDays = $ActiveDays; records = $Days }
        [System.IO.File]::WriteAllText((Join-Path $script:Root 'decisions.json'), (ConvertTo-Json -Depth 3 -InputObject ([ordered]@{ version = 1; decisions = @($item) })))
    }

    function Invoke-FailingCli {
        param([string]$Arguments)
        $result = Invoke-TestHook -Mode '-Command' -Target "& '$(Join-Path $script:Profile 'hooks\the-agent-guild-evolve\tag-evolve.ps1')' $Arguments; exit `$LASTEXITCODE" `
            -WorkingDirectory $script:TestRoot -Environment @{ COPILOT_HOME = $script:Profile; TAG_OBSERVE = $null } -TimeoutSeconds 30
        $result.ExitCode | Should -Be 1 -Because ($result.Stdout + $result.Stderr)
        $result.Stderr
    }

    function Get-Part {
        param([string]$Html, [string]$Id)
        $start = $Html.IndexOf("<section id=""$Id""")
        $start | Should -BeGreaterThan 0
        $Html.Substring($start, $Html.IndexOf('</section>', $start) - $start)
    }
}

AfterAll {
    $env:COPILOT_HOME = $script:Saved.Home
    $env:TAG_OBSERVE = $script:Saved.Observe
}

Describe 'TAG Evolve cards' {
    BeforeEach {
        $script:Profile = Join-Path $script:TestRoot ([guid]::NewGuid().ToString('N'))
        $script:Root = Join-Path $script:Profile 'tag\evolve'
        $null = New-Item -ItemType Directory -Path $script:Root -Force
        [System.IO.File]::WriteAllText((Join-Path $script:Root 'enabled'), '2026-12-01T00:00:00Z')
        $env:COPILOT_HOME = $script:Profile
    }

    It 'AC-EVO-14 needs three different days in the last 30' {
        Add-Card 'view/other' 0 -Count 40
        Add-Card 'edit/other' 0, 1, 29
        Add-Card 'create/other' 0, 1, 31
        Add-Card 'skill/failed' 0, 1, 30
        Add-Card 'mcp/failed' 31, 32, 33
        $summary = Get-Summary
        $summary.Ready.Code | Should -Be 'edit/other'
        $summary.Ready[0].Days | Should -Be 3
        @($summary.Watching.Code) | Should -Be @('create/other', 'skill/failed', 'view/other')
        ($summary.Watching | Where-Object Code -EQ 'view/other').Records | Should -Be 40
        ($summary.Watching | Where-Object Code -EQ 'create/other').Blocks | Should -Be @(2, 1, 0)
    }

    It 'AC-EVO-15 suggests <Scope> for <Case>' -ForEach @(
        @{ Case = 'one day in each of three projects'; Code = 'view/file-missing'; Scope = 'all projects'; Data = @{ a = @(1); b = @(2); c = @(3) } }
        @{ Case = 'a Ruff rule in two projects'; Code = 'ruff/F401'; Scope = 'Python files'; Data = @{ a = @(1, 2); b = @(3) } }
        @{ Case = 'five days in one and one in another'; Code = 'view/file-missing'; Scope = 'the a project'; Data = @{ a = @(1, 2, 3, 4, 5); b = @(6) } }
        @{ Case = 'three days in one and two in others'; Code = 'view/file-missing'; Scope = 'all projects'; Data = @{ a = @(1, 2, 3); b = @(4); c = @(4) } }
        @{ Case = 'a Ruff rule in one project'; Code = 'ruff/F401'; Scope = 'the a project'; Data = @{ a = @(1, 2, 3) } }
        @{ Case = 'one named project and unnamed ones'; Code = 'view/file-missing'; Scope = 'the a project'; Data = @{ a = @(1); unnamed = @(2, 3, 4) } }
        @{ Case = 'unnamed records only'; Code = 'view/file-missing'; Scope = 'scope unknown'; Data = @{ unnamed = @(1, 2, 3) } }
    ) {
        foreach ($project in $Data.Keys) { Add-Card $Code $Data[$project] $project }
        $summary = Get-Summary
        $summary.Ready.Count | Should -Be 1
        $summary.Ready[0].Scope | Should -BeExactly $Scope
        foreach ($project in $Data.Keys) { $summary.Ready[0].Projects[$project] | Should -Be $Data[$project].Count }
    }

    It 'AC-EVO-15 makes one gate card per project, and never adds codes together' {
        Add-Card 'gate/check-failed' 1, 2, 3 'a'
        Add-Card 'gate/check-failed' 1, 2, 3 'b'
        Add-Card 'gate/check-failed' 4 'c'
        Add-Card 'view/file-missing' 1, 2
        Add-Card 'view/parent-missing' 3
        $summary = Get-Summary
        $summary.Ready.Project | Should -Be @('a', 'b')
        $summary.Ready.Scope | Should -Be @('the a project', 'the b project')
        $summary.Watching.Count | Should -Be 3
    }

    It 'counts a day once when several projects share it' {
        Add-Card 'view/file-missing' 1, 2 'a'
        Add-Card 'view/file-missing' 1, 2 'b'
        $card = (Get-Summary).Watching[0]
        $card.Days | Should -Be 2
        $card.Records | Should -Be 4
    }

    It 'orders cards by days, then records, then code' {
        Add-Card 'view/other' 1, 2, 3
        Add-Card 'edit/other' 1, 2, 3
        Add-Card 'create/other' 1, 2, 3 -Count 2
        Add-Card 'skill/failed' 1, 2, 3, 4
        (Get-Summary).Ready.Code | Should -Be @('skill/failed', 'create/other', 'edit/other', 'view/other')
    }

    It 'counts active days, and does not make a card of them' {
        Add-Card 'session/start' 0, 1, 2, 3, 40 -Count 5
        $summary = Get-Summary
        $summary.ActiveDays | Should -Be @(4, 1, 0)
        $summary.Ready.Count + $summary.Watching.Count | Should -Be 0
    }

    It 'skips and counts lines with other content' {
        Add-Card 'view/other' 1
        $line = '{"v":1,"ts":"' + $script:Now.ToString('o') + '","tag":"2.0","source":"tool","code":"CODE","project":"PROJECT"}'
        $lines = @('not json', '', '[]', '{}', $line.Replace('CODE', '<b>x</b>'), $line.Replace('CODE', 'ruff/F401'), $line.Replace('CODE', 'view/other').Replace('PROJECT', '<img>'),
            $line.Replace('CODE', 'view/other').Replace('PROJECT', 'a').Replace('"ts":"', '"ts":"x'))
        [System.IO.File]::WriteAllLines((Join-Path $script:Root "evolve-$(Get-DayName 0).jsonl"), [string[]]$lines)
        $summary = Get-Summary
        $summary.Malformed | Should -Be 8
        $summary.Watching.Count | Should -Be 1
    }

    It 'describes every code that the writer accepts' {
        foreach ($code in @('view', 'edit' | ForEach-Object { "$_/parent-missing"; "$_/file-missing"; "$_/file-present"; "$_/other" }) + @(
                'view/range-on-existing-file', 'create/parent-missing', 'create/file-present', 'create/other', 'apply_patch/failed', 'powershell/failed', 'skill/failed',
                'mcp/failed', 'other/failed', 'check/syntax', 'check/secret', 'check/local-links', 'check/skill-contract', 'ruff/invalid-syntax', 'ruff/F401', 'gate/check-failed')) {
            Get-TagEvolveDescription -Code $code | Should -Not -BeNullOrEmpty -Because $code
        }
        Get-TagEvolveDescription -Code 'ruff/F401' | Should -Match 'F401'
    }

    It 'AC-HIS-2 keeps 90 days and 10 MB, and deletes the oldest first' {
        foreach ($day in 0, 90, 91) { Add-Card 'view/other' $day }
        foreach ($name in 'evolve-notes.jsonl', 'projects.json') { [System.IO.File]::WriteAllText((Join-Path $script:Root $name), 'x') }
        Invoke-TagEvolvePrune -Now $script:Now
        Test-Path -LiteralPath (Join-Path $script:Root "evolve-$(Get-DayName 91).jsonl") | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $script:Root "evolve-$(Get-DayName 90).jsonl") | Should -BeTrue
        foreach ($day in 3, 2, 1) { [System.IO.File]::WriteAllBytes((Join-Path $script:Root "evolve-$(Get-DayName $day).jsonl"), [byte[]]::new(4MB)) }
        Invoke-TagEvolvePrune -Now $script:Now
        @(Get-ChildItem -LiteralPath $script:Root).Name | Should -Be @("evolve-$(Get-DayName 2).jsonl", "evolve-$(Get-DayName 1).jsonl", "evolve-$(Get-DayName 0).jsonl",
            'enabled', 'evolve-notes.jsonl', 'projects.json' | Sort-Object)
    }
}

Describe 'TAG Evolve results' {
    BeforeEach {
        $script:Profile = Join-Path $script:TestRoot ([guid]::NewGuid().ToString('N'))
        $script:Root = Join-Path $script:Profile 'tag\evolve'
        $null = New-Item -ItemType Directory -Path $script:Root -Force
        $env:COPILOT_HOME = $script:Profile
    }

    It 'AC-DEC-3 says "<Result>" for <Before> of <Active> before and <After> of <Later> after' -ForEach @(
        @{ Before = 3; Active = 20; After = 0; Later = 19; Result = 'cannot tell yet'; More = 1 }
        @{ Before = 3; Active = 20; After = 1; Later = 20; Result = 'better'; More = 0 }
        @{ Before = 3; Active = 20; After = 2; Later = 20; Result = 'no change'; More = 0 }
        @{ Before = 10; Active = 10; After = 0; Later = 4; Result = 'cannot tell yet'; More = 1 }
        @{ Before = 10; Active = 10; After = 2; Later = 5; Result = 'better'; More = 0 }
        @{ Before = 10; Active = 10; After = 3; Later = 5; Result = 'no change'; More = 0 }
        @{ Before = 10; Active = 10; After = 0; Later = 0; Result = 'cannot tell yet'; More = 5 }
        @{ Before = 4; Active = 10; After = 2; Later = 10; Result = 'better'; More = 0 }
        @{ Before = 3; Active = 10; After = 0; Later = 9; Result = 'cannot tell yet'; More = 1 }
    ) {
        # The decision is older than all records. The day of the decision itself is not "after".
        Write-Decision 'view/other' 40 -Days $Before -ActiveDays $Active
        Add-Card 'view/other' 40
        if ($Later) { Add-Card 'session/start' (1..$Later) }
        if ($After) { Add-Card 'view/other' (1..$After) }
        $accepted = (Get-Summary).Accepted[0]
        $accepted.Result | Should -BeExactly $Result
        $accepted.AfterDays | Should -Be $After
        $accepted.AfterActiveDays | Should -Be $Later
        $accepted.Needed | Should -Be $More
    }

    It 'AC-DEC-4 counts only the days of the chosen project' {
        Write-Decision 'view/other' 40 -Days 5 -ActiveDays 10 -Scope 'the web-app project'
        Add-Card 'session/start' (1..12) 'web-app'
        Add-Card 'session/start' (13..30) 'reports'
        Add-Card 'view/other' (13..30) 'reports'
        $accepted = (Get-Summary).Accepted[0]
        $accepted.AfterActiveDays | Should -Be 12
        $accepted.AfterDays | Should -Be 0
        $accepted.Result | Should -BeExactly 'better'
    }

    It 'AC-DEC-5 does not call missing records better' {
        Write-Decision 'view/other' 40 -Days 10 -ActiveDays 10
        (Get-Summary).Accepted[0].Result | Should -BeExactly 'cannot tell yet'
    }

    It 'AC-DEC-6 hides a dismissed card for 90 days (<DaysAgo> days ago: hidden <Hidden>)' -ForEach @(@{ DaysAgo = 0; Hidden = $true }, @{ DaysAgo = 89; Hidden = $true }, @{ DaysAgo = 90; Hidden = $false }) {
        Add-Card 'view/other' 1, 2, 3
        Write-Decision 'view/other' $DaysAgo -Decision 'dismissed'
        $summary = Get-Summary
        $summary.Ready.Count | Should -Be ([int](-not $Hidden))
        $summary.Dismissed.Count | Should -Be ([int]$Hidden)
    }

    It 'AC-DEC-8 refuses decisions with other content: <Change>' -ForEach @(
        @{ Change = 'code'; Value = '<b>' }, @{ Change = 'scope'; Value = 'the <b> project' }, @{ Change = 'decision'; Value = 'maybe' }, @{ Change = 'date'; Value = 'x' }
        @{ Change = 'days'; Value = 0 }, @{ Change = 'activeDays'; Value = 1 }, @{ Change = 'project'; Value = '../x' }
    ) {
        Add-Card 'view/other' 1, 2, 3
        Write-Decision 'view/other' 1
        $path = Join-Path $script:Root 'decisions.json'
        $data = [System.IO.File]::ReadAllText($path) | ConvertFrom-Json -AsHashtable
        $data['decisions'][0][$Change] = $Value
        [System.IO.File]::WriteAllText($path, ($data | ConvertTo-Json -Depth 4))
        $summary = Get-Summary
        $summary.DecisionsValid | Should -BeFalse
        $summary.Accepted.Count | Should -Be 0
        $summary.Ready.Count | Should -Be 1
    }
}

Describe 'TAG Evolve in list, report, and dashboard' {
    BeforeEach {
        $script:Profile = Join-Path $script:TestRoot ([guid]::NewGuid().ToString('N'))
        $script:Root = Join-Path $script:Profile 'tag\evolve'
        $null = New-Item -ItemType Directory -Path $script:Root, (Join-Path $script:Profile 'hooks') -Force
        foreach ($category in 'the-agent-guild-observe', 'the-agent-guild-evolve') {
            Copy-Item -LiteralPath (Join-Path $script:RepoRoot "hooks\$category") -Destination (Join-Path $script:Profile 'hooks') -Recurse
        }
        [System.IO.File]::WriteAllText((Join-Path $script:Root 'enabled'), '2026-12-01T00:00:00Z')
        $env:COPILOT_HOME = $script:Profile
    }

    It 'AC-DSH-1, AC-DSH-3 and AC-DSH-5 show the same cards and numbers everywhere, in order' {
        Add-Card 'skill/failed' 1, 2, 3, 4, 5, 40 'web-app'
        Add-Card 'view/other' 1, 2, 3, 4
        Add-Card 'edit/other' 1, 2, 3 -Count 2
        Add-Card 'create/other' 1, 2, 3
        foreach ($i in 100..111) { Add-Card "ruff/E$i" 1 }
        Add-Card 'session/start' 1, 2, 40

        $data = Invoke-ProfileCli 'list -Json' | ConvertFrom-Json
        $data.ready.code | Should -Be @('skill/failed', 'view/other', 'edit/other', 'create/other')
        $data.ready[0].days | Should -Be 5
        $data.ready[0].projects.'web-app' | Should -Be 5
        $data.ready[0].blocks | Should -Be @(5, 1, 0)
        $data.watching.Count | Should -Be 12

        $html = Get-DashboardHtml
        $html | Should -Match 'href="#evolve"'
        $html.IndexOf('<section id="evolve"') | Should -BeGreaterThan $html.IndexOf('<section id="attention"')
        $html.IndexOf('<section id="evolve"') | Should -BeLessThan $html.IndexOf('<section id="components"')
        $section = Get-Part $html 'evolve'
        $places = @('skill/failed', 'view/other', 'edit/other', 'ruff/E100', 'ruff/E109' | ForEach-Object { $section.IndexOf("<code>$_</code>") })
        $places | Should -Not -Contain -1
        $places | Should -Be @($places | Sort-Object)
        foreach ($hidden in 'create/other', 'ruff/E110', 'ruff/E111') { $section.Contains($hidden) | Should -BeFalse }
        $section | Should -Match '3 more'
        $section | Should -Match 'often does not mean important'
        $section | Should -Match '5 days, 5 records'
        $section | Should -Match 'web-app: 5'
        $section | Should -Match '<dt>Days 31-60</dt><dd>1 day</dd><dt>Days 61-90</dt><dd>0 days</dd>'
        Get-Part $html 'attention' | Should -Not -Match 'skill/failed'

        $report = Get-Report
        $text = $report.Substring($report.IndexOf("`n## Evolve`n"))
        $text = $text.Substring(0, $text.IndexOf("`n## ", 5))
        foreach ($card in $data.ready | Select-Object -First 3) {
            $text | Should -Match ([regex]::Escape("- $($card.code): $($card.days) days, $($card.records) records"))
        }
        $text | Should -Match '3 more'
        $report | Should -Match '(?m)^- Evolve, days with records: 5 \| 1 \| no data$'
        $report | Should -Match '(?m)^- Evolve, skill/failed: 5 days \| 1 day \| no data$'
        Get-Part $html 'history' | Should -Match 'Evolve, skill/failed</th><td>5 days</td><td>1 day</td><td>no data</td>'

        $list = Invoke-ProfileCli 'list'
        foreach ($code in 'create/other', 'ruff/E111') { $list.Contains($code) | Should -BeTrue }
        $list | Should -Match 'project add'
    }

    It 'AC-DSH-2 shows the enable command and no card while Evolve is off' {
        Add-Card 'view/other' 1, 2, 3
        Remove-Item -LiteralPath (Join-Path $script:Root 'enabled')
        $html = Get-DashboardHtml
        $section = Get-Part $html 'evolve'
        $section | Should -Match 'tag-evolve.ps1&quot; enable'
        $html.Contains('view/other') | Should -BeFalse
        $report = Get-Report
        $report | Should -Match 'tag-evolve.ps1" enable'
        $report.Contains('view/other') | Should -BeFalse
    }

    It 'says paused while Observe is off, and still shows the cards' {
        Add-Card 'view/other' 1, 2, 3
        $null = New-Item -ItemType Directory -Path (Join-Path $script:Profile 'tag\observe') -Force
        [System.IO.File]::WriteAllText((Join-Path $script:Profile 'tag\observe\disabled'), '')
        $section = Get-Part (Get-DashboardHtml) 'evolve'
        $section | Should -Match 'paused'
        $section | Should -Match 'view/other'
    }

    It 'says that nothing is recorded yet' {
        Get-Part (Get-DashboardHtml) 'evolve' | Should -Match 'No problem has come back yet'
        Invoke-ProfileCli 'list' | Should -Match 'No problem has come back yet'
        (Invoke-ProfileCli 'list -Json' | ConvertFrom-Json).ready.Count | Should -Be 0
    }

    It 'AC-DSH-4 shows no text from a hostile record or project file' {
        $line = '{"v":1,"ts":"' + $script:Now.ToString('o') + '","tag":"2.0","source":"tool","code":"view/other","project":"PROJECT"}'
        [System.IO.File]::WriteAllLines((Join-Path $script:Root "evolve-$(Get-DayName 0).jsonl"), [string[]]@(
                $line.Replace('PROJECT', '<script>alert(1)</script>'), $line.Replace('view/other', '<img src=http://x.example>').Replace('PROJECT', 'a'), $line.Replace('PROJECT', 'a')))
        [System.IO.File]::WriteAllText((Join-Path $script:Root 'projects.json'), '{"version":1,"projects":[{"root":"C:\\x","name":"<script>"}]}')
        [System.IO.File]::WriteAllText((Join-Path $script:Root 'enabled'), '<script>')
        $html = Get-DashboardHtml
        $html | Should -Not -Match '(?i)<script|<img|x\.example|https?://'
        Get-Part $html 'evolve' | Should -Match '2 malformed'
        Invoke-ProfileCli 'list' | Should -Not -Match '<'
    }

    It 'keeps Observe working when the Evolve folder is <State>' -ForEach @(@{ State = 'missing' }, @{ State = 'broken' }) {
        $folder = Join-Path $script:Profile 'hooks\the-agent-guild-evolve'
        if ($State -eq 'missing') { Remove-Item -LiteralPath $folder -Recurse }
        else { [System.IO.File]::WriteAllText((Join-Path $folder 'evolve-cards.ps1'), 'if (') }
        $html = Get-DashboardHtml
        Get-Part $html 'evolve' | Should -Match 'could not be read'
        Get-Part $html 'history' | Should -Match 'Hook health'
        Get-Report | Should -Match '## session-start'
    }

    It 'deletes old Evolve records from <Command>' -ForEach @(
        @{ Command = 'list'; Cli = 'the-agent-guild-evolve\tag-evolve.ps1' }, @{ Command = 'report'; Cli = 'the-agent-guild-observe\tag-observe.ps1' }
        @{ Command = 'dashboard -NoOpen'; Cli = 'the-agent-guild-observe\tag-observe.ps1' }
    ) {
        Add-Card 'view/other' 90, 91
        $null = Invoke-ProfileCli $Command $Cli
        @(Get-ChildItem -LiteralPath $script:Root -Filter 'evolve-*').Name | Should -Be "evolve-$(Get-DayName 90).jsonl"
    }

    It 'AC-DEC-1 and AC-DEC-9 accepts a ready card and shows it everywhere' {
        Add-Card 'view/other' 0, 1, 2 'web-app'
        Add-Card 'session/start' 0, 1, 2, 3, 4 'web-app'
        Add-Card 'edit/other' 1
        $section = Get-Part (Get-DashboardHtml) 'evolve'
        $section | Should -Match '<code>tag-evolve.ps1 accept view/other</code>'
        $section | Should -Match '<code>/evolve view/other</code>'
        $section | Should -Match '<dt>Days 31-60</dt><dd>0 days</dd><dt>Days 61-90</dt><dd>0 days</dd>'
        $section | Should -Match '<code>tag-evolve.ps1 dismiss view/other</code>'
        $list = Invoke-ProfileCli 'list'
        $list | Should -Match 'tag-evolve.ps1 accept view/other'
        $list | Should -Match '/evolve view/other'

        $before = @(Get-ChildItem -LiteralPath $script:Profile -Recurse -File | Get-FileHash | ForEach-Object { "$($_.Path) $($_.Hash)" })
        $null = Invoke-ProfileCli 'accept view/other -WhatIf'
        Test-Path -LiteralPath (Join-Path $script:Root 'decisions.json') | Should -BeFalse
        Invoke-ProfileCli 'accept view/other' | Should -Match 'the web-app project'
        $path = Join-Path $script:Root 'decisions.json'
        @(Get-ChildItem -LiteralPath $script:Profile -Recurse -File | Where-Object FullName -NE $path | Get-FileHash | ForEach-Object { "$($_.Path) $($_.Hash)" }) | Should -Be $before
        $decision = ([System.IO.File]::ReadAllText($path) | ConvertFrom-Json).decisions
        @($decision).Count | Should -Be 1
        $decision.scope | Should -BeExactly 'the web-app project'
        $decision.date | Should -BeExactly ([datetime]::UtcNow.ToString('yyyy-MM-dd'))
        @($decision.days, $decision.activeDays, $decision.records) | Should -Be @(3, 5, 3)

        $data = Invoke-ProfileCli 'list -Json' | ConvertFrom-Json
        $data.ready.Count | Should -Be 0
        $data.accepted[0].code | Should -BeExactly 'view/other'
        $data.accepted[0].result | Should -BeExactly 'cannot tell yet'
        $text = 'view/other: cannot tell yet; before: 3 of 5 active days; after: 0 of 0; about 5 more active days needed'
        (Invoke-ProfileCli 'list').Contains($text) | Should -BeTrue
        (Get-Report).Contains($text) | Should -BeTrue
        $section = Get-Part (Get-DashboardHtml) 'evolve'
        $section.Contains('cannot tell yet; before: 3 of 5 active days; after: 0 of 0; about 5 more active days needed') | Should -BeTrue
        $section | Should -Not -Match 'accept view/other'

        Invoke-FailingCli 'accept edit/other' | Should -Match 'is not a ready card'
        Invoke-FailingCli 'accept nonsense' | Should -Match 'is not a ready card'
        Invoke-FailingCli 'accept' | Should -Match 'Give the code'
        Invoke-FailingCli 'dismiss view/other' | Should -Match 'forget it first'
    }

    It 'AC-DEC-2 takes another scope, and asks for one when none is known' {
        Add-Card 'view/other' 1, 2, 3
        Invoke-FailingCli 'accept view/other' | Should -Match '-Scope'
        Invoke-FailingCli 'accept view/other -Scope web-app' | Should -Match 'has no record of this problem'
        Invoke-FailingCli "accept view/other -Scope '<b>'" | Should -Match 'has no record of this problem'
        Invoke-ProfileCli 'accept view/other -Scope all' | Should -Match 'all projects'
        Add-Card 'ruff/F401' 1, 2, 3 'a'
        Invoke-ProfileCli 'accept ruff/F401 -Scope python' | Should -Match 'Python files'
        Invoke-ProfileCli 'accept ruff/F401 -Scope a' | Should -Match 'the a project'
        (Invoke-ProfileCli 'list -Json' | ConvertFrom-Json).accepted.Count | Should -Be 2
    }

    It 'AC-DEC-2 needs the project name for a gate card' {
        Add-Card 'gate/check-failed' 1, 2, 3 'a'
        Add-Card 'gate/check-failed' 1, 2, 3 'b'
        Get-Part (Get-DashboardHtml) 'evolve' | Should -Match 'accept gate/check-failed -Name a'
        Invoke-FailingCli 'accept gate/check-failed' | Should -Match '-Name'
        $null = Invoke-ProfileCli 'accept gate/check-failed -Name a'
        $data = Invoke-ProfileCli 'list -Json' | ConvertFrom-Json
        $data.accepted.project | Should -BeExactly 'a'
        $data.ready.project | Should -BeExactly 'b'
    }

    It 'AC-DEC-6 and AC-DEC-7 dismisses and forgets one card' {
        Add-Card 'view/other' 1, 2, 3 'a'
        Add-Card 'edit/other' 1, 2, 3 'a'
        $null = Invoke-ProfileCli 'dismiss view/other'
        $null = Invoke-ProfileCli 'accept edit/other'
        Invoke-ProfileCli 'list' | Should -Match '1 dismissed'
        Get-Part (Get-DashboardHtml) 'evolve' | Should -Match '1 dismissed'
        Invoke-ProfileCli 'forget view/other' | Should -Match 'forgotten'
        $data = Invoke-ProfileCli 'list -Json' | ConvertFrom-Json
        $data.ready.code | Should -BeExactly 'view/other'
        $data.accepted.code | Should -BeExactly 'edit/other'
        Invoke-FailingCli 'forget view/other' | Should -Match 'no decision'
    }

    It 'AC-DEC-8 keeps an unreadable decisions.json and still shows cards' {
        Add-Card 'view/other' 1, 2, 3 'a'
        $path = Join-Path $script:Root 'decisions.json'
        [System.IO.File]::WriteAllText($path, '{ broken')
        foreach ($command in 'accept', 'dismiss', 'forget') { Invoke-FailingCli "$command view/other" | Should -Match 'nothing was changed' }
        [System.IO.File]::ReadAllText($path) | Should -BeExactly '{ broken'
        Invoke-ProfileCli 'list' | Should -Match '(?s)decisions.json is not valid.*view/other'
        $section = Get-Part (Get-DashboardHtml) 'evolve'
        $section | Should -Match 'decisions.json is not valid'
        $section | Should -Match 'view/other'
        Get-Report | Should -Match 'decisions.json is not valid'
    }

    It 'AC-DEC-10 writes a report for the maintainer without names or paths' {
        Add-Card 'view/other' 1, 2, 3 'secret-customer'
        Add-Card 'gate/check-failed' 1, 2, 3 'secret-customer'
        Add-Card 'check/syntax' 1, 2, 3, 40 'secret-customer'
        [System.IO.File]::WriteAllText((Join-Path $script:Root 'projects.json'), '{"version":1,"projects":[{"root":"C:\\secret-folder","name":"secret-customer"}]}')
        $null = Invoke-ProfileCli 'accept view/other'
        $null = Invoke-ProfileCli 'dismiss check/syntax'
        Invoke-FailingCli 'report' | Should -Match '-ForMaintainer'
        $output = Invoke-ProfileCli 'report -ForMaintainer'
        $files = @(Get-ChildItem -LiteralPath (Join-Path $script:Root 'reports') -File)
        $files.Count | Should -Be 1
        $output.Contains($files[0].FullName) | Should -BeTrue
        $output | Should -Match 'Nothing was sent'
        $text = [System.IO.File]::ReadAllText($files[0].FullName)
        $text | Should -Not -Match 'secret|C:\\'
        $text | Should -Match '(?m)^\| check/syntax \| 3 \| 3 \| 3 \| 1 \| 0 \| dismissed \|  \|\r?$'
        $text | Should -Match '(?m)^\| view/other \| 3 \| 3 \| 3 \| 0 \| 0 \| accepted, one project \| cannot tell yet'
        $text | Should -Match 'gate/check-failed'
    }

    It 'names the page after its three parts' {
        $html = Get-DashboardHtml
        $html | Should -Match '<title>TAG Dashboard</title>'
        $html | Should -Match '(?s)<h1>TAG Dashboard</h1>.*?Observability, Safeguards, and Evolution'
    }
}
