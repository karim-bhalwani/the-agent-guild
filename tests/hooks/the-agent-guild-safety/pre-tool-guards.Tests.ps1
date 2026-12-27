BeforeAll {
    . (Join-Path $PSScriptRoot '..\HookTestHelpers.ps1')
    $script:RepoRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..\..')).Path
    $script:SourceHooks = Join-Path $script:RepoRoot 'hooks'

    function New-GuardProfile {
        # A profile with the hooks folder only, minus the named files.
        param([string[]]$Without = @(), [switch]$Privacy)
        $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $root, (Join-Path $root 'tag-data-privacy') -Force | Out-Null
        Copy-Item -LiteralPath $script:SourceHooks -Destination $root -Recurse
        foreach ($file in $Without) { Remove-Item -LiteralPath (Join-Path $root 'hooks' $file) }
        if ($Privacy) { Set-Content -LiteralPath (Join-Path $root 'tag-data-privacy\block-mssql-tool') -Value '' }
        $root
    }

    function Invoke-Guards {
        param([string]$Root, [string]$Command, [string]$Payload, [hashtable]$Environment = @{})
        if (-not $Payload) { $Payload = @{ toolName = 'powershell'; cwd = $TestDrive; toolArgs = @{ command = $Command } } | ConvertTo-Json -Compress }
        $values = @{ COPILOT_HOME = $Root }
        foreach ($key in $Environment.Keys) { $values[$key] = $Environment[$key] }
        $config = Get-Content -LiteralPath (Join-Path $script:SourceHooks 'the-agent-guild-guards.json') -Raw | ConvertFrom-Json
        $result = Invoke-TestHook -Mode '-Command' -Target $config.hooks.preToolUse[0].powershell -Payload $Payload -WorkingDirectory $TestDrive -Environment $values
        $result.ExitCode | Should -Be 0
        $result.Stderr | Should -BeNullOrEmpty
        $result.Stdout.Trim() | ConvertFrom-Json -AsHashtable -NoEnumerate
    }

    function Get-EventLine {
        param([string]$Root)
        foreach ($file in Get-ChildItem -LiteralPath (Join-Path $Root 'tag' 'observe') -Filter 'events-*.jsonl' -File -ErrorAction Ignore) {
            [System.IO.File]::ReadAllLines($file.FullName) | ForEach-Object { ConvertFrom-Json $_ }
        }
    }
    $script:Whole = New-GuardProfile
}

Describe 'pre-tool-guards' {
    It 'answers for both guards through one process: <Command>' -ForEach @(
        @{ Command = 'sqlcmd -Q "DELETE FROM dbo.Marker9Z"'; Reason = 'TAG data safety' }
        @{ Command = 'git push --force origin Marker9Z'; Reason = 'TAG command safety' }
        @{ Command = 'terraform destroy -var Marker9Z'; Reason = 'TAG command safety' }
        @{ Command = 'git status'; Reason = $null }
        @{ Command = 'sqlcmd -Q "SELECT 1"'; Reason = $null }
    ) {
        $answer = Invoke-Guards -Root $script:Whole -Command $Command
        if (-not $Reason) { $answer.Count | Should -Be 0; return }
        $answer['permissionDecision'] | Should -BeExactly 'deny'
        $answer['permissionDecisionReason'] | Should -BeLike "$Reason*"
        $answer['permissionDecisionReason'] | Should -Not -BeLike '*Marker9Z*'
    }

    It 'denies an edit of the installed hooks, and allows other edits' {
        $edit = { param($Path) @{ toolName = 'edit'; cwd = $TestDrive; toolArgs = @{ path = $Path } } | ConvertTo-Json -Compress }
        (Invoke-Guards -Root $script:Whole -Payload (& $edit (Join-Path $script:Whole 'hooks\the-agent-guild-safety.json')))['permissionDecision'] | Should -BeExactly 'deny'
        (Invoke-Guards -Root $script:Whole -Payload (& $edit 'notes.md')).Count | Should -Be 0
    }

    It 'denies a merge through the GitHub MCP server, and the registration sends it here' {
        $config = Get-Content -LiteralPath (Join-Path $script:SourceHooks 'the-agent-guild-guards.json') -Raw | ConvertFrom-Json
        $matcher = $config.hooks.preToolUse[0].matcher
        foreach ($tool in 'io-github-github-github-mcp-server-merge_pull_request', 'github-mcp-server-delete_repository') {
            $tool -cmatch $matcher | Should -BeTrue -Because $tool
            $payload = @{ toolName = $tool; cwd = $TestDrive; toolArgs = @{ repo = 'Marker9Z' } } | ConvertTo-Json -Compress
            $answer = Invoke-Guards -Root $script:Whole -Payload $payload
            $answer['permissionDecision'] | Should -BeExactly 'deny'
            $answer['permissionDecisionReason'] | Should -Not -BeLike '*Marker9Z*'
        }
        foreach ($tool in 'view', 'github-mcp-server-create_pull_request', 'github-mcp-server-merge_pull_request_x') {
            $tool -cmatch $matcher | Should -BeFalse -Because $tool
        }
    }

    It 'keeps the other guard when <Case>' -ForEach @(
        @{ Case = 'the data hooks are turned off'; Without = @('the-agent-guild-data.json'); Sql = $false; Git = $true }
        @{ Case = 'the safety hooks are turned off'; Without = @('the-agent-guild-safety.json'); Sql = $true; Git = $false }
        @{ Case = 'the database guard is missing'; Without = @('the-agent-guild-data\db-call-guard.ps1'); Sql = $false; Git = $true }
        @{ Case = 'the command guard is missing'; Without = @('the-agent-guild-safety\command-guard.ps1'); Sql = $true; Git = $false }
        @{ Case = 'the folder checks are missing'; Without = @('the-agent-guild-safety\path-guard.ps1'); Sql = $true; Git = $true }
    ) {
        $root = New-GuardProfile -Without $Without
        ((Invoke-Guards -Root $root -Command 'sqlcmd -Q "DROP TABLE dbo.T"')['permissionDecision'] -eq 'deny') | Should -Be $Sql
        ((Invoke-Guards -Root $root -Command 'git push --force')['permissionDecision'] -eq 'deny') | Should -Be $Git
    }

    It 'applies privacy mode to the terminal' {
        $root = New-GuardProfile -Privacy
        (Invoke-Guards -Root $root -Command 'sqlcmd -Q "SELECT 1"')['permissionDecisionReason'] | Should -BeLike 'TAG data privacy mode*'
        (Invoke-Guards -Root $root -Command 'git status').Count | Should -Be 0
    }

    It 'gives no decision for <_>' -ForEach @('garbage', '7', '{"toolName":"powershell"}') {
        (Invoke-Guards -Root $script:Whole -Payload $_).Count | Should -Be 0
    }

    It 'records one Observe event for each guard that ran, with no command text' {
        $root = New-GuardProfile
        $null = Invoke-Guards -Root $root -Command 'git status Marker9Z' -Environment @{ TAG_OBSERVE = $null }
        $null = Invoke-Guards -Root $root -Command 'sqlcmd -Q "DROP TABLE Marker9Z"' -Environment @{ TAG_OBSERVE = $null }
        $null = Invoke-Guards -Root $root -Command 'pulumi destroy' -Environment @{ TAG_OBSERVE = $null }
        $events = @(Get-EventLine -Root $root)
        @($events | ForEach-Object { "$($_.hook)|$($_.decision)|$($_.category)" }) | Should -Be @(
            'db-call-guard|none|', 'command-guard|none|', 'db-call-guard|deny|Schema', 'db-call-guard|none|', 'command-guard|deny|Teardown')
        ($events | ConvertTo-Json) | Should -Not -Match 'Marker9Z'
    }

    It 'loads the database guard only for a command that can hold a database call' {
        $root = New-GuardProfile
        Set-Content -LiteralPath (Join-Path $root 'hooks\the-agent-guild-data\db-call-guard.ps1') -Value 'throw "loaded"'
        $edit = @{ toolName = 'edit'; cwd = $TestDrive; toolArgs = @{ path = 'a.md'; new_str = '"powershell" sqlcmd' } } | ConvertTo-Json -Compress
        $null = Invoke-Guards -Root $root -Command 'git status' -Environment @{ TAG_OBSERVE = $null }
        $null = Invoke-Guards -Root $root -Payload $edit -Environment @{ TAG_OBSERVE = $null }
        $null = Invoke-Guards -Root $root -Command 'sqlcmd -Q "SELECT 1"' -Environment @{ TAG_OBSERVE = $null }
        @(Get-EventLine -Root $root | ForEach-Object { "$($_.hook)|$($_.event)|$($_.outcome)" }) | Should -Be @(
            'db-call-guard|safeguard.decision|SKIPPED', 'command-guard|safeguard.decision|SKIPPED'
            'command-guard|safeguard.decision|SKIPPED'
            'db-call-guard|hook.error|failed', 'command-guard|safeguard.decision|SKIPPED')
    }

    It 'stays inside the host time limit for a large script' {
        $command = "sqlcmd -Q `"SELECT '" + ('x' * 60000) + "'`"; Remove-Item missing -Recurse"
        $clock = [System.Diagnostics.Stopwatch]::StartNew()
        $null = Invoke-Guards -Root $script:Whole -Command $command
        $clock.Elapsed.TotalSeconds | Should -BeLessThan 5
    }
}

Describe 'the check that decides whether to load the database guard' {
    BeforeAll {
        . (Join-Path $script:SourceHooks 'the-agent-guild-safety\pre-tool-guards.ps1') -LibraryOnly
        function Get-ShellEvent {
            param([string]$Command)
            @{ toolName = 'powershell'; cwd = $TestDrive; toolArgs = @{ command = $Command } } | ConvertTo-Json -Compress
        }
    }

    It 'never leaves out a command that the database guard would act on' {
        $commands = foreach ($file in 'data-db-call-guard-corpus.json', 'command-guard-corpus.json', 'path-guard-corpus.json') {
            $corpus = Get-Content -LiteralPath (Join-Path $script:RepoRoot 'tests\fixtures' $file) -Raw | ConvertFrom-Json -AsHashtable
            foreach ($case in $corpus['cases']) {
                if ($case.ContainsKey('command')) { $case['command'] }
                elseif ($case['toolName'] -eq 'powershell') { $case['toolArgs']['command'] }
            }
        }
        @($commands).Count | Should -BeGreaterThan 400
        $skipped = 0
        foreach ($command in $commands) {
            $eventText = Get-ShellEvent $command
            if (Test-PreToolNeedsDatabaseGuard -EventText $eventText) { continue }
            $skipped++
            foreach ($privacy in $true, $false) {
                (Get-DbCallGuardDecision -EventText $eventText -PrivacyMode:$privacy).Outcome | Should -BeExactly 'SKIPPED' -Because $command
            }
        }
        $skipped | Should -BeGreaterThan 100
    }

    It 'needs the guard for every client and driver it knows' {
        $names = @($script:DbGuardClients) + 'write-sqltabledata', 'remove-dbadatabase', 'sqlpackage', 'dotnet ef database drop', 'aiosqlite',
            'Read-SqlTableData', 'Data.Odbc', 'Data.OleDb', 'Data.Sqlite', 'python', 'python3.12', 'py', 'osql', 'pyodbc', 'pymssql', 'psycopg', 'psycopg2', 'sqlalchemy',
            'System.Data.SqlClient', 'Microsoft.Data.SqlClient', 'tag-data-privacy/extracts'
        foreach ($name in $names) { Test-PreToolNeedsDatabaseGuard -EventText (Get-ShellEvent "x $($name.ToUpperInvariant())") | Should -BeTrue -Because $name }
    }

    It 'needs the guard for the spelling <_>' -ForEach @(
        'sq`lcmd -Q "DROP TABLE t"', 'sq"lc"md -Q "DROP TABLE t"', "sq'lc'md -Q x", '& "s`u{71}lcmd" -Q x', 'uv run load.py'
        "$([char]0x017F)qlcmd -Q x"
    ) {
        Test-PreToolNeedsDatabaseGuard -EventText (Get-ShellEvent $_) | Should -BeTrue
    }

    It 'leaves an event it cannot read to the guard: <_>' -ForEach @('garbage', '7', '{"toolName":"powershell"}', '{"toolName":"powershell","toolArgs":{"command":7}}') {
        Test-PreToolNeedsDatabaseGuard -EventText $_ | Should -BeTrue
    }

    It 'does not need the guard for <_>' -ForEach @('git status', 'npm test', 'Get-ChildItem -Recurse | Select-Object -First 5') {
        Test-PreToolNeedsDatabaseGuard -EventText (Get-ShellEvent $_) | Should -BeFalse
    }
}

Describe 'small advisory hooks' {
    It 'subagent-start prepends the same short rules every time' {
        $config = Get-Content -LiteralPath (Join-Path $script:SourceHooks 'the-agent-guild-subagents.json') -Raw | ConvertFrom-Json
        foreach ($payload in '{"agentName":"guardian"}', '') {
            $result = Invoke-TestHook -Mode '-Command' -Target $config.hooks.subagentStart[0].powershell -Payload $payload `
                -WorkingDirectory $TestDrive -Environment @{ COPILOT_HOME = $script:Whole }
            $result.ExitCode | Should -Be 0
            $answer = $result.Stdout | ConvertFrom-Json -AsHashtable
            @($answer.Keys) | Should -Be @('additionalContext')
            $answer['additionalContext'] | Should -BeLike 'TAG dispatch rules*DONE_WITH_CONCERNS*'
            $answer['additionalContext'].Length | Should -BeLessThan 800
        }
    }

    It 'host-error records only where an error happened: <Context>' -ForEach @(
        @{ Context = 'model_call'; Category = 'ModelCall' }, @{ Context = 'tool_execution'; Category = 'ToolExecution' }
        @{ Context = 'something-Marker9Z'; Category = 'OtherError' }
    ) {
        $root = New-GuardProfile
        $config = Get-Content -LiteralPath (Join-Path $script:SourceHooks 'the-agent-guild-observe.json') -Raw | ConvertFrom-Json
        $payload = @{ errorContext = $Context; recoverable = $true; error = @{ message = 'Marker9Z'; name = 'Marker9Z'; stack = 'Marker9Z' } } | ConvertTo-Json -Compress
        $result = Invoke-TestHook -Mode '-Command' -Target $config.hooks.errorOccurred[0].powershell -Payload $payload `
            -WorkingDirectory $TestDrive -Environment @{ COPILOT_HOME = $root; TAG_OBSERVE = $null }
        $result.ExitCode | Should -Be 0
        $result.Stdout.Trim() | Should -BeExactly '{}'
        $events = @(Get-EventLine -Root $root)
        $events.Count | Should -Be 1
        "$($events[0].hook)|$($events[0].event)|$($events[0].category)" | Should -BeExactly "host-error|hook.completed|$Category"
        ($events | ConvertTo-Json) | Should -Not -Match 'Marker9Z'
    }
}
