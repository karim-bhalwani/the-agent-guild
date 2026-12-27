BeforeAll {
    . (Join-Path $PSScriptRoot '..\HookTestHelpers.ps1')
    $script:RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path
    $script:Utf8 = [System.Text.UTF8Encoding]::new($false)
    $script:Marker = 'private-marker-5b1e'

    function Invoke-UsageCli {
        param([string[]]$Arguments, [hashtable]$Environment = @{})
        $values = @{ COPILOT_HOME = $script:Profile; TAG_OBSERVE = $null }
        foreach ($key in $Environment.Keys) { $values[$key] = $Environment[$key] }
        $cli = Join-Path $script:Profile 'hooks\the-agent-guild-observe\tag-observe.ps1'
        Invoke-TestHook -Mode '-Command' -Target "& '$cli' $($Arguments -join ' '); exit `$LASTEXITCODE" `
            -WorkingDirectory $TestDrive -Environment $values -TimeoutSeconds 30
    }

    # Runs the command from the registration that enable-usage installs, as the host does.
    function Invoke-Recorder {
        param([string]$EventName, [string]$Payload, [hashtable]$Environment = @{})
        $values = @{ COPILOT_HOME = $script:Profile; TAG_OBSERVE = $null }
        foreach ($key in $Environment.Keys) { $values[$key] = $Environment[$key] }
        $config = Get-Content -LiteralPath (Join-Path $script:RepoRoot 'hooks\the-agent-guild-observe\usage-registration.json.template') -Raw | ConvertFrom-Json -AsHashtable
        Invoke-TestHook -Mode '-Command' -Target $config['hooks'][$EventName][0]['powershell'] -Payload $Payload `
            -WorkingDirectory $TestDrive -Environment $values
    }

    function Invoke-ViewRedactor {
        param([string]$Payload, [hashtable]$Environment = @{})
        $values = @{ COPILOT_HOME = $script:Profile; TAG_OBSERVE = $null }
        foreach ($key in $Environment.Keys) { $values[$key] = $Environment[$key] }
        Invoke-TestHook -Mode '-File' -Target (Join-Path $script:Profile 'hooks\the-agent-guild-safety\secret-redactor.ps1') `
            -Payload $Payload -WorkingDirectory $TestDrive -Environment $values
    }

    function Get-ToolPayload {
        param([string]$Tool, [hashtable]$Arguments, [string]$ResultType = 'success', [string]$Text = $script:Marker, [switch]$Failure)
        $payload = @{ sessionId = $script:Marker; timestamp = 1; cwd = $script:Workspace; toolCallId = $script:Marker; toolName = $Tool; toolArgs = $Arguments }
        if ($Failure) { $payload.error = $script:Marker }
        else { $payload.toolResult = @{ resultType = $ResultType; textResultForLlm = $Text } }
        $payload | ConvertTo-Json -Depth 5 -Compress
    }

    function Get-AgentPayload {
        param([string]$Name)
        @{
            sessionId = $script:Marker; timestamp = 1; cwd = $script:Workspace; agentName = $Name; agentType = $Name
            agentDescription = $script:Marker; agentDisplayName = $script:Marker; transcriptPath = "C:\$script:Marker"
        } | ConvertTo-Json -Compress
    }

    function Get-UsageLine {
        foreach ($file in Get-ChildItem -LiteralPath (Join-Path $script:Profile 'tag\observe') -Filter 'usage-*.jsonl' -File -ErrorAction Ignore) {
            [System.IO.File]::ReadAllLines($file.FullName)
        }
    }

    function Enable-Usage {
        $root = Join-Path $script:Profile 'tag\observe'
        [System.IO.Directory]::CreateDirectory($root) | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $root 'usage-enabled'), '2026-12-01T00:00:00.0000000Z', $script:Utf8)
    }

    function Install-Profile {
        param([string]$Path)
        $install = Invoke-TestHook -Mode '-File' -Target (Join-Path $script:RepoRoot 'install.ps1') -TimeoutSeconds 60 `
            -WorkingDirectory $TestDrive -Environment @{ INSTALL_TARGET_ROOT = $Path; COPILOT_HOME = $Path }
        $install.ExitCode | Should -Be 0 -Because ($install.Stdout + $install.Stderr)
    }

    $script:Installed = Join-Path ([System.IO.Path]::GetFullPath($TestDrive)) 'installed'
    Install-Profile $script:Installed
    $script:Workspace = Join-Path ([System.IO.Path]::GetFullPath($TestDrive)) $script:Marker
    New-Item -ItemType Directory -Path $script:Workspace | Out-Null
    $script:Secret = 'q7Zp2Lx9Vb4Nc8Rt'
    [System.IO.File]::WriteAllText((Join-Path $script:Workspace '.env'), "API_KEY=$script:Secret`n", $script:Utf8)
}

Describe 'TAG Observe usage records' {
    BeforeEach {
        $script:Profile = Join-Path ([System.IO.Path]::GetFullPath($TestDrive)) ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:Profile | Out-Null
        Copy-Item -LiteralPath (Join-Path $script:Installed 'hooks'), (Join-Path $script:Installed 'tag') -Destination $script:Profile -Recurse
        Copy-Item -LiteralPath (Join-Path $script:Installed '.the-agent-guild-version') -Destination $script:Profile
        $script:SkillPath = Join-Path $script:Profile 'skills\tdd-standards\SKILL.md'
    }

    It 'AC-USE-4 records nothing after an install, until usage is turned on' {
        $null = Invoke-Recorder 'postToolUse' (Get-ToolPayload 'skill' @{ skill = 'implementer' })
        $null = Invoke-Recorder 'subagentStart' (Get-AgentPayload 'guardian')
        $null = Invoke-Recorder 'postToolUse' (Get-ToolPayload 'view' @{ path = $script:SkillPath })
        @(Get-UsageLine).Count | Should -Be 0
    }

    It 'AC-USE-5 and AC-USE-7 record one exact line for <Case>, without private text' -TestCases @(
        @{ Case = 'a skill call'; EventName = 'postToolUse'; Tool = 'skill'; Arguments = @{ skill = 'implementer'; note = 'private-marker-5b1e' }; Kind = 'skill'; Name = 'implementer'; Action = 'invoked'; Outcome = 'ok' }
        @{ Case = 'a skill call with a failed result'; EventName = 'postToolUse'; Tool = 'skill'; ResultType = 'failure'; Arguments = @{ skill = 'implementer' }; Kind = 'skill'; Name = 'implementer'; Action = 'invoked'; Outcome = 'failed' }
        @{ Case = 'a failed skill call'; EventName = 'postToolUseFailure'; Tool = 'skill'; Arguments = @{ skill = 'implementer' }; Kind = 'skill'; Name = 'implementer'; Action = 'invoked'; Outcome = 'failed' }
        @{ Case = 'an MCP call'; EventName = 'postToolUse'; Tool = 'tag-data-privacy-list_tables'; Arguments = @{ source = 'private-marker-5b1e' }; Kind = 'mcp'; Name = 'list_tables'; Action = 'called'; Outcome = 'ok' }
        @{ Case = 'a refused MCP call'; EventName = 'postToolUseFailure'; Tool = 'tag-data-privacy-check_query'; Arguments = @{ sql = 'private-marker-5b1e' }; Kind = 'mcp'; Name = 'check_query'; Action = 'called'; Outcome = 'failed' }
        @{ Case = 'a subagent start'; EventName = 'subagentStart'; Tool = $null; Arguments = $null; Kind = 'agent'; Name = 'guardian'; Action = 'started'; Outcome = 'ok' }
        @{ Case = 'a skill file read'; EventName = 'view'; Tool = 'view'; Arguments = $null; Kind = 'skill'; Name = 'tdd-standards'; Action = 'read'; Outcome = 'ok' }
    ) {
        param($EventName, $Tool, $Arguments, $ResultType = 'success', $Kind, $Name, $Action, $Outcome)
        Enable-Usage
        $result = switch ($EventName) {
            'view' { Invoke-Recorder 'postToolUse' (Get-ToolPayload 'view' @{ path = $script:SkillPath; view_range = @(1, 5) }) }
            'subagentStart' { Invoke-Recorder $EventName (Get-AgentPayload 'guardian') }
            default { Invoke-Recorder $EventName (Get-ToolPayload $Tool $Arguments $ResultType -Failure:($EventName -eq 'postToolUseFailure')) }
        }
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stdout.Trim() | Should -BeExactly '{}'
        $result.Stderr | Should -BeExactly ''
        $lines = @(Get-UsageLine)
        $lines.Count | Should -Be 1
        $lines[0] | Should -Match ('^\{"v":1,"ts":"\d{4}-\d\d-\d\dT[\d:.]+Z","tag":"[\d.]+","kind":"' + $Kind + '","name":"' + $Name + '","action":"' + $Action + '","outcome":"' + $Outcome + '"\}$')
        $all = Get-ChildItem -LiteralPath (Join-Path $script:Profile 'tag\observe') -File | ForEach-Object { [System.IO.File]::ReadAllText($_.FullName) }
        $all -join '' | Should -Not -Match $script:Marker
    }

    It 'AC-USE-6 and AC-USE-21 ignore names and tools that are not TAG''s' {
        Enable-Usage
        foreach ($name in @('someone-elses-skill', 'plugin:implementer', 'IMPLEMENTER', '../implementer', 'implementer/SKILL.md', ('a' * 65), '', 'schema_versions.py')) {
            $result = Invoke-Recorder 'postToolUse' (Get-ToolPayload 'skill' @{ skill = $name })
            $result.Stdout.Trim() | Should -BeExactly '{}'
        }
        foreach ($tool in @('powershell', 'view', 'skills', 'tag-data-privacy-other', 'x-tag-data-privacy-list_tables')) {
            $null = Invoke-Recorder 'postToolUseFailure' (Get-ToolPayload $tool @{ skill = 'implementer'; path = $script:SkillPath } -Failure)
        }
        foreach ($name in @('someone', 'Guardian', 'github:guardian')) { $null = Invoke-Recorder 'subagentStart' (Get-AgentPayload $name) }
        @(Get-UsageLine).Count | Should -Be 0
    }

    It 'AC-USE-8 prints {} and exits 0 for <Case>' -TestCases @(
        @{ Case = 'empty input'; Payload = '' }
        @{ Case = 'malformed input'; Payload = '{"toolName":' }
        @{ Case = 'a non-object'; Payload = '7' }
        @{ Case = 'wrong types'; Payload = '{"toolName":["skill"],"toolArgs":7}' }
        @{ Case = 'oversized input'; Payload = '{"toolName":"skill","toolArgs":{"skill":"implementer"},"toolResult":{"resultType":"success"},"pad":"' + ('a' * 1048600) + '"}' }
        @{ Case = 'a missing library'; Remove = 'hooks\the-agent-guild-observe\usage.ps1' }
        @{ Case = 'a missing writer'; Remove = 'hooks\the-agent-guild-observe\observe.ps1' }
        @{ Case = 'a missing recorder'; Remove = 'hooks\the-agent-guild-observe\usage-recorder.ps1' }
        @{ Case = 'a missing install record'; Remove = 'tag\install-manifest.json' }
    ) {
        param($Payload, $Remove)
        Enable-Usage
        if ($Remove) {
            Remove-Item -LiteralPath (Join-Path $script:Profile $Remove)
            $Payload = Get-ToolPayload 'skill' @{ skill = 'implementer' }
        }
        # A missing recorder exits before it reads its input.
        if ($Remove -like '*recorder.ps1') { $Payload = '' }
        $result = Invoke-Recorder 'postToolUse' $Payload
        $result.ExitCode | Should -Be 0
        $result.Stdout.Trim() | Should -BeExactly '{}'
        $result.Stderr | Should -BeExactly ''
        @(Get-UsageLine).Count | Should -Be 0
    }

    It 'AC-USE-9 keeps usage out of the redactor when usage is <Case>' -TestCases @(
        @{ Case = 'on'; Library = $null }
        @{ Case = 'missing'; Library = '' }
        @{ Case = 'throwing'; Library = "throw 'boom'" }
        @{ Case = 'unparsable'; Library = 'param( {' }
        @{ Case = 'noisy'; Library = "'noise'; Write-Error 'noise'; Write-Warning 'noise'; Write-Host 'noise'; function Add-TagSkillReadUsage { 'noise'; Write-Error 'noise' }" }
    ) {
        param($Library)
        $payload = Get-ToolPayload 'view' @{ path = $script:SkillPath } -Text "before $script:Secret after"
        $off = Invoke-ViewRedactor $payload
        Enable-Usage
        $path = Join-Path $script:Profile 'hooks\the-agent-guild-observe\usage.ps1'
        if ($Library) { [System.IO.File]::WriteAllText($path, $Library, $script:Utf8) }
        elseif ($null -ne $Library) { Remove-Item -LiteralPath $path }
        $on = Invoke-ViewRedactor $payload
        $off.Stdout | Should -Match 'REDACTED-BY-TAG'
        $on.Stdout | Should -BeExactly $off.Stdout
        $on.Stderr | Should -BeExactly $off.Stderr
        $on.ExitCode | Should -Be $off.ExitCode
        $file = @(Get-ChildItem -LiteralPath (Join-Path $script:Profile 'tag\observe') -Filter 'events-*.jsonl')[0]
        $health = @([System.IO.File]::ReadAllLines($file.FullName) | ForEach-Object { $_ -replace '"ts":"[^"]*"' -replace '"ms":\d+' })
        $health.Count | Should -Be 2
        $health[1] | Should -BeExactly $health[0]
        # The redactor protects; counting is the recorder's own process.
        @(Get-UsageLine).Count | Should -Be 0
    }

    It 'AC-USE-10 counts only a skill file opened from the profile' {
        Enable-Usage
        foreach ($path in @(
                (Join-Path $script:Workspace 'skills\tdd-standards\SKILL.md')
                (Join-Path $script:Profile 'skills\tdd-standards\references\SKILL.md')
                (Join-Path $script:Profile 'skills\unknown\SKILL.md')
                'skills\tdd-standards\SKILL.md'
                (Join-Path $script:Profile 'skills\tdd-standards\..\..\agents\SKILL.md')
            )) { $null = Invoke-Recorder 'postToolUse' (Get-ToolPayload 'view' @{ path = $path }) }
        $null = Invoke-Recorder 'postToolUse' (Get-ToolPayload 'view' @{ path = $script:SkillPath } 'failure')
        $null = Invoke-Recorder 'postToolUse' (Get-ToolPayload 'grep' @{ path = $script:SkillPath })
        @(Get-UsageLine).Count | Should -Be 0
        $null = Invoke-Recorder 'postToolUse' (Get-ToolPayload 'view' @{ path = $script:SkillPath.Replace('\', '/').ToUpperInvariant().Replace('TDD-STANDARDS', 'tdd-standards') })
        @(Get-UsageLine).Count | Should -Be 1
    }

    It 'AC-USE-11 stops usage records when collection is off by <Case>' -TestCases @(@{ Case = 'command' }, @{ Case = 'variable' }) {
        param($Case)
        Enable-Usage
        $environment = @{}
        if ($Case -eq 'command') { (Invoke-UsageCli @('disable')).ExitCode | Should -Be 0 } else { $environment.TAG_OBSERVE = 'off' }
        $null = Invoke-Recorder 'subagentStart' (Get-AgentPayload 'guardian') $environment
        $null = Invoke-Recorder 'postToolUse' (Get-ToolPayload 'view' @{ path = $script:SkillPath }) $environment
        @(Get-UsageLine).Count | Should -Be 0
    }

    It 'turns usage on and off, and explains what is recorded' {
        $flag = Join-Path $script:Profile 'tag\observe\usage-enabled'
        $registration = Join-Path $script:Profile 'hooks\the-agent-guild-usage.json'
        Test-Path -LiteralPath $registration | Should -BeFalse -Because 'an install registers no usage hook'
        (Invoke-UsageCli @('status')).Stdout | Should -Match '(?m)^Usage: off; turn it on with enable-usage'
        $null = Invoke-UsageCli @('enable-usage', '-WhatIf')
        Test-Path -LiteralPath $flag | Should -BeFalse
        $on = Invoke-UsageCli @('enable-usage')
        $on.ExitCode | Should -Be 0 -Because $on.Stderr
        $on.Stdout | Should -Match 'names of TAG agents, skills, and MCP tools'
        $on.Stdout | Should -Match 'Nothing is uploaded'
        (Get-FileHash -LiteralPath $registration).Hash |
            Should -BeExactly (Get-FileHash -LiteralPath (Join-Path $script:RepoRoot 'hooks\the-agent-guild-observe\usage-registration.json.template')).Hash
        $since = [System.IO.File]::ReadAllText($flag)
        $since | Should -Match '^\d{4}-\d\d-\d\dT[\d:.]+Z$'
        $null = Invoke-UsageCli @('enable-usage')
        [System.IO.File]::ReadAllText($flag) | Should -BeExactly $since -Because 'a second call keeps the start time'
        (Invoke-UsageCli @('status')).Stdout | Should -Match ('(?m)^Usage: on since ' + [regex]::Escape($since))
        $null = Invoke-Recorder 'subagentStart' (Get-AgentPayload 'guardian')
        $off = Invoke-UsageCli @('disable-usage')
        $off.ExitCode | Should -Be 0 -Because $off.Stderr
        Test-Path -LiteralPath $flag | Should -BeFalse
        Test-Path -LiteralPath $registration | Should -BeFalse
        $null = Invoke-Recorder 'subagentStart' (Get-AgentPayload 'guardian')
        @(Get-UsageLine).Count | Should -Be 1 -Because 'turning usage off keeps existing records'
    }

    It 'says that usage stays paused while collection is off' {
        $null = Invoke-UsageCli @('disable')
        (Invoke-UsageCli @('enable-usage')).Stdout | Should -Match 'collection is off'
        (Invoke-UsageCli @('status')).Stdout | Should -Match '(?m)^Usage: paused'
    }

    It 'AC-USE-12 prunes every record type by age and by total size' {
        $root = Join-Path $script:Profile 'tag\observe'
        Enable-Usage
        $day = { param($Offset) [datetime]::UtcNow.AddDays(-$Offset).ToString('yyyyMMdd', [cultureinfo]::InvariantCulture) }
        foreach ($name in @("events-$(& $day 100).jsonl", "usage-$(& $day 100).jsonl", "mcp-$(& $day 100).jsonl", "usage-$(& $day 5).jsonl", 'usage-notes.jsonl', 'usage.txt')) {
            [System.IO.File]::WriteAllText((Join-Path $root $name), 'x')
        }
        $null = Invoke-UsageCli @('prune')
        @(Get-ChildItem -LiteralPath $root -File | Sort-Object Name).Name | Should -Be @("usage-$(& $day 5).jsonl", 'usage-enabled', 'usage-notes.jsonl', 'usage.txt')
        Remove-Item -LiteralPath (Join-Path $root "usage-$(& $day 5).jsonl")
        foreach ($name in @("usage-$(& $day 3).jsonl", "events-$(& $day 2).jsonl", "usage-$(& $day 1).jsonl")) {
            [System.IO.File]::WriteAllBytes((Join-Path $root $name), [byte[]]::new(1MB - 10))
        }
        $null = Invoke-UsageCli @('prune', '-MaxMB', '2')
        @(Get-ChildItem -LiteralPath $root -File -Filter '*-2*.jsonl' | Sort-Object Name).Name | Should -Be @("events-$(& $day 2).jsonl", "usage-$(& $day 1).jsonl")
    }

    It 'AC-USE-13 keeps usage records and the setting through a reinstall' {
        Enable-Usage
        $path = Join-Path $script:Profile 'tag\observe\usage-20261201.jsonl'
        [System.IO.File]::WriteAllText($path, "synthetic`n")
        Install-Profile $script:Profile
        [System.IO.File]::ReadAllText($path) | Should -BeExactly "synthetic`n"
        [System.IO.File]::ReadAllText((Join-Path $script:Profile 'tag\observe\usage-enabled')) | Should -BeExactly '2026-12-01T00:00:00.0000000Z'
    }

    It 'AC-USE-18 keeps usage records out of hook health' {
        Enable-Usage
        $null = Invoke-Recorder 'subagentStart' (Get-AgentPayload 'guardian')
        @(Get-ChildItem -LiteralPath (Join-Path $script:Profile 'tag\observe') -Filter 'events-*').Count | Should -Be 0
        $report = Invoke-UsageCli @('report')
        $report.Stdout | Should -Match '0 malformed lines skipped'
        $report.Stdout | Should -Not -Match '## usage-recorder'
        $report.Stdout | Should -Match '(?s)## session-start\s+Status: unknown\s+Events: 0;'
    }

    It 'AC-USE-19 lists exactly the tools that the MCP server offers' {
        $server = [System.IO.File]::ReadAllText((Join-Path $script:RepoRoot 'mcp\tag-data-privacy\src\tag_data_privacy\server.py'))
        $offered = @([regex]::Matches($server, '(?s)@server\.tool\(.*?\n    def (\w+)\(') | ForEach-Object { $_.Groups[1].Value } | Sort-Object)
        $offered.Count | Should -Be ([regex]::Matches($server, '@server\.tool\(').Count)
        . (Join-Path $script:RepoRoot 'hooks\the-agent-guild-observe\usage.ps1')
        @(Get-TagUsageMcpTool | Sort-Object) | Should -Be $offered
    }

    It 'writes nothing past the daily size limit' {
        Enable-Usage
        $day = [datetime]::UtcNow.ToString('yyyyMMdd', [cultureinfo]::InvariantCulture)
        $path = Join-Path $script:Profile "tag\observe\usage-$day.jsonl"
        [System.IO.File]::WriteAllBytes($path, [byte[]]::new(5MB))
        $null = Invoke-Recorder 'subagentStart' (Get-AgentPayload 'guardian')
        (Get-Item -LiteralPath $path).Length | Should -Be 5MB
    }
}
