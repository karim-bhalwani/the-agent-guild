BeforeDiscovery {
    $corpusPath = Join-Path $PSScriptRoot '..\..\fixtures\command-guard-corpus.json'
    $script:CorpusCases = @((Get-Content -LiteralPath $corpusPath -Raw | ConvertFrom-Json -AsHashtable)['cases'])
    $script:AssertedCases = @($script:CorpusCases | Where-Object { $_['label'] -ne 'gap' })
}

BeforeAll {
    . (Join-Path $PSScriptRoot '..\HookTestHelpers.ps1')
    $script:RepoRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..\..')).Path
    $script:HookScript = Join-Path $script:RepoRoot 'hooks\the-agent-guild-safety\command-guard.ps1'
    . $script:HookScript -LibraryOnly
    $script:CorpusPath = Join-Path $script:RepoRoot 'tests\fixtures\command-guard-corpus.json'
    $script:ReasonPrefix = 'TAG command safety blocked a command that '
    $script:ReasonSuffix = ' Do not retry it another way. Show the user the exact command and what would be lost so they can run it themselves.'

    function Initialize-TreeFixture {
        param([string]$Name)
        $path = Join-Path $TestDrive $Name
        New-Item -ItemType Directory -Path (Join-Path $path 'sub'), (Join-Path $path 'a b') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $path 'app.txt') -Value 'one'
        Set-Content -LiteralPath (Join-Path $path 'force') -Value 'one'
        Set-Content -LiteralPath (Join-Path $path 'sub\keep.txt') -Value 'one'
        Set-Content -LiteralPath (Join-Path $path 'a b\keep.txt') -Value 'one'
        $null = git -C $path init --quiet 2>&1
        $null = git -C $path -c core.autocrlf=false add -A 2>&1
        $null = git -C $path -c core.autocrlf=false -c user.name=t -c user.email=t@example.test -c commit.gpgsign=false commit --quiet -m init 2>&1
        $path
    }
    foreach ($tree in 'clean', 'dirty', 'staged', 'untracked') { $null = Initialize-TreeFixture -Name $tree }
    Set-Content -LiteralPath (Join-Path $TestDrive 'dirty\app.txt') -Value 'two'
    Set-Content -LiteralPath (Join-Path $TestDrive 'staged\app.txt') -Value 'two'
    $null = git -C (Join-Path $TestDrive 'staged') -c core.autocrlf=false add app.txt 2>&1
    Set-Content -LiteralPath (Join-Path $TestDrive 'untracked\new.txt') -Value 'new'
    New-Item -ItemType Directory -Path (Join-Path $TestDrive 'norepo') -Force | Out-Null

    function Get-GuardEventText {
        param([string]$Command, [string]$Tree = 'clean', [string]$ToolName = 'powershell')
        @{ sessionId = 's'; timestamp = 1; cwd = (Join-Path $TestDrive $Tree); toolName = $ToolName
            toolArgs = @{ command = $Command; description = 'test' } } | ConvertTo-Json -Compress
    }

    function Get-Decision {
        param([string]$Command, [string]$Tree = 'clean')
        Get-CommandGuardDecision -EventText (Get-GuardEventText -Command $Command -Tree $Tree)
    }

    function Invoke-Guard {
        param([string]$Payload)
        Invoke-TestHook -Mode '-File' -Target $script:HookScript -Payload $Payload -WorkingDirectory $TestDrive
    }
}

AfterAll {
    # Git makes its object files read-only, which stops Pester from removing the test drive.
    Get-ChildItem -LiteralPath $TestDrive -Recurse -Force -File | ForEach-Object { $_.IsReadOnly = $false }
}

Describe 'command-guard corpus' {
    It 'still denies a force push after any command it knows, with <Case>' -ForEach @(
        @{ Case = 'no arguments'; Arguments = '' }
        @{ Case = 'only an option'; Arguments = ' --version' }
        @{ Case = 'only a value known at run time'; Arguments = ' $value' }
        @{ Case = 'an empty argument'; Arguments = " ''" }
    ) {
        $names = @($script:CmdGuardPublishers) + @($script:PathGuardTeardowns) + @($script:PathGuardTeardownCmdlets) + @('gh', 'gh api', 'git', 'Remove-Item') +
            @('add', 'branch', 'checkout', 'clean', 'commit', 'merge', 'push', 'reset', 'restore', 'stash', 'switch', 'worktree' | ForEach-Object { "git $_" })
        $names.Count | Should -BeGreaterThan 40
        foreach ($name in $names) {
            $command = "$name$Arguments; git push --force"
            (Get-Decision -Command $command).Decision | Should -BeExactly 'deny' -Because $command
        }
    }

    It 'has at least 120 labeled cases with unique ids and every category' {
        $cases = @((Get-Content -LiteralPath $script:CorpusPath -Raw | ConvertFrom-Json -AsHashtable)['cases'])
        $cases.Count | Should -BeGreaterOrEqual 120
        @($cases.id | Sort-Object -Unique).Count | Should -Be $cases.Count
        @($cases | Where-Object { $_['label'] -notin 'deny', 'allow', 'gap' }).Count | Should -Be 0
        @($cases | Where-Object { $_['label'] -eq 'deny' } | ForEach-Object { $_['category'] } | Sort-Object -Unique) |
            Should -Be @('Discard', 'History', 'Merge', 'Publish')
    }

    It '<id> is <label>: <command>' -ForEach $script:AssertedCases {
        $result = Get-Decision -Command $command -Tree $tree
        if ($label -eq 'deny') {
            $result.Decision | Should -BeExactly 'deny' -Because $command
            $result.CategoryKey | Should -BeExactly $category -Because $command
        }
        else {
            $result.Decision | Should -BeExactly 'none' -Because $command
        }
    }

    It 'reports documented gaps without asserting them' {
        $gaps = @((Get-Content -LiteralPath $script:CorpusPath -Raw | ConvertFrom-Json -AsHashtable)['cases'] |
            Where-Object { $_['label'] -eq 'gap' })
        $gaps.Count | Should -BeGreaterThan 0
        $caught = @($gaps | Where-Object { (Get-Decision -Command $_['command'] -Tree $_['tree']).Decision -eq 'deny' })
        Write-Information -InformationAction Continue "Documented gap cases: $($gaps.Count); denied anyway: $($caught.Count) $(@($caught | ForEach-Object { $_['id'] }) -join ',')."
    }
}

Describe 'command-guard outcomes' {
    It 'returns a category-only reason for <Key>' -ForEach @(
        @{ Key = 'Discard'; Command = 'git clean -f SecretMarker7Q'; Words = 'would discard work that cannot be recovered. Commit or stash (including untracked files) first instead.' }
        @{ Key = 'History'; Command = 'git push --force origin SecretMarker7Q'; Words = 'would rewrite or delete remote history.' }
        @{ Key = 'Merge'; Command = 'gh pr merge SecretMarker7Q'; Words = 'would merge into a shared branch.' }
        @{ Key = 'Publish'; Command = 'npm publish SecretMarker7Q'; Words = 'would publish or delete a release, package, or repository.' }
    ) {
        $result = Get-Decision -Command $Command
        $result.Outcome | Should -BeExactly 'FINDING'
        $output = ConvertTo-CommandGuardOutput -Result $result
        $parsed = $output | ConvertFrom-Json -AsHashtable
        @($parsed.Keys | Sort-Object) | Should -Be @('permissionDecision', 'permissionDecisionReason')
        $parsed['permissionDecision'] | Should -BeExactly 'deny'
        $parsed['permissionDecisionReason'] | Should -BeExactly ($script:ReasonPrefix + $Words + $script:ReasonSuffix)
        $output.Contains('SecretMarker7Q') | Should -BeFalse
    }

    It 'uses CLEAN for a recognized command with nothing to lose and SKIPPED for unrelated ones' {
        (Get-Decision -Command 'git reset --hard').Outcome | Should -BeExactly 'CLEAN'
        (Get-Decision -Command 'Get-ChildItem').Outcome | Should -BeExactly 'SKIPPED'
        ConvertTo-CommandGuardOutput -Result (Get-Decision -Command 'git status') | Should -BeExactly '{}'
    }

    It 'ignores other tools' -ForEach @('bash', 'Powershell', 'view', 'mssql_run_query') {
        $result = Get-CommandGuardDecision -EventText (Get-GuardEventText -Command 'git push --force' -ToolName $_)
        $result.Outcome | Should -BeExactly 'SKIPPED'
        $result.Decision | Should -BeExactly 'none'
    }

    It 'denies the GitHub MCP tool <Tool> as <Key>' -ForEach @(
        @{ Tool = 'io-github-github-github-mcp-server-merge_pull_request'; Key = 'Merge' }
        @{ Tool = 'github-mcp-server-merge_pull_request'; Key = 'Merge' }
        @{ Tool = 'mcp_github_merge_pull_request'; Key = 'Merge' }
        @{ Tool = 'merge_pull_request'; Key = 'Merge' }
        @{ Tool = 'github-mcp-server-delete_repository'; Key = 'Publish' }
    ) {
        # Without arguments too: the tool's name says enough.
        foreach ($payload in @{ toolName = $Tool; toolArgs = @{ owner = 'example'; repo = 'Marker9Z'; pullNumber = 7 } }, @{ toolName = $Tool }) {
            $result = Get-CommandGuardDecision -EventText ($payload | ConvertTo-Json -Compress)
            "$($result.Decision)|$($result.CategoryKey)" | Should -BeExactly "deny|$Key"
            ConvertTo-CommandGuardOutput -Result $result | Should -Not -Match 'Marker9Z'
        }
    }

    It 'allows the GitHub MCP tool <_>' -ForEach @(
        'github-mcp-server-create_pull_request', 'github-mcp-server-update_pull_request', 'github-mcp-server-pull_request_read'
        'github-mcp-server-create_repository', 'github-mcp-server-delete_file', 'automerge_pull_request', 'merge_pull_request_status'
    ) {
        (Get-CommandGuardDecision -EventText (@{ toolName = $_; toolArgs = @{} } | ConvertTo-Json -Compress)).Outcome | Should -BeExactly 'SKIPPED'
    }

    It 'returns no decision for unrecognized or malformed input <_>' -ForEach @(
        '', 'not json', 'null', '7', '[{"toolName":"powershell"}]', '{"toolName":"powershell"}',
        '{"toolName":"powershell","toolArgs":"git push -f"}', '{"toolName":"powershell","toolArgs":{"command":7}}',
        '{"toolName":7,"toolArgs":{"command":"git push -f"}}', '{"toolName":"powershell","toolArgs":{"command":["git push -f"]}}'
    ) {
        $result = Get-CommandGuardDecision -EventText $_
        $result.Outcome | Should -BeExactly 'INCONCLUSIVE-unrecognized'
        ConvertTo-CommandGuardOutput -Result $result | Should -BeExactly '{}'
    }

    It 'reads tool arguments sent as JSON text' {
        foreach ($case in @(@('git push --force', 'deny'), @('git status', 'none'))) {
            $text = @{ toolName = 'powershell'; toolArgs = (@{ command = $case[0] } | ConvertTo-Json -Compress) } | ConvertTo-Json -Compress
            (Get-CommandGuardDecision -EventText $text).Decision | Should -BeExactly $case[1]
        }
    }

    It 'treats a missing or relative cwd as unknown state' -ForEach @(
        '{"toolName":"powershell","toolArgs":{"command":"git reset --hard"}}'
        '{"toolName":"powershell","cwd":"relative","toolArgs":{"command":"git reset --hard"}}'
    ) {
        $result = Get-CommandGuardDecision -EventText $_
        $result.Decision | Should -BeExactly 'deny'
        $result.CategoryKey | Should -BeExactly 'Discard'
    }

    It 'denies when git status cannot answer' {
        Mock Invoke-CommandGuardStatus { $null }
        (Get-Decision -Command 'git reset --hard').CategoryKey | Should -BeExactly 'Discard'
    }

    It 'denies a recognized command as Unassessed when the deadline has expired' {
        $result = Get-CommandGuardDecision -EventText (Get-GuardEventText -Command 'git reset --hard') -DeadlineMilliseconds 0
        $result.Outcome | Should -BeExactly 'INCONCLUSIVE-recognized'
        $result.CategoryKey | Should -BeExactly 'Unassessed'
        $result.Decision | Should -BeExactly 'deny'
        $other = Get-CommandGuardDecision -EventText (Get-GuardEventText -Command 'Get-ChildItem') -DeadlineMilliseconds 0
        $other.Decision | Should -BeExactly 'none'
    }

    It 'denies an oversized command only when a guarded command is recognized' {
        $padding = ' # ' + ('x' * 70000)
        (Get-Decision -Command ('git push --force' + $padding)).CategoryKey | Should -BeExactly 'Unassessed'
        (Get-Decision -Command ('Get-ChildItem' + $padding)).Decision | Should -BeExactly 'none'
    }

    It 'survives deeply nested input quickly' {
        $clock = [System.Diagnostics.Stopwatch]::StartNew()
        (Get-Decision -Command ('(' * 60000)).Decision | Should -BeExactly 'none'
        $clock.Elapsed.TotalSeconds | Should -BeLessThan 3
    }

    It 'bounds the parser on unterminated nested subexpression strings' {
        $clock = [System.Diagnostics.Stopwatch]::StartNew()
        (Get-Decision -Command ('"$(' * 20000)).Decision | Should -BeExactly 'none'
        (Get-Decision -Command ('git push -f; ' + ('"$(' * 20000))).CategoryKey | Should -BeExactly 'Unassessed'
        $clock.Elapsed.TotalSeconds | Should -BeLessThan 3
    }

    It 'applies the 1 Mi character input cap' {
        $prefix = '{"toolName":"powershell","toolArgs":{"command":"gh pr merge"},"pad":"'
        $suffix = '"}'
        $atLimit = $prefix + ('a' * (1048576 - $prefix.Length - $suffix.Length)) + $suffix
        (Get-CommandGuardDecision -EventText $atLimit).Decision | Should -BeExactly 'deny'
        (Get-CommandGuardDecision -EventText ($atLimit + ' ')).Outcome | Should -BeExactly 'INCONCLUSIVE-unrecognized'
    }

    It 'does not write to the repository while reading tree state' {
        $index = Join-Path $TestDrive 'clean\.git\index'
        (Get-Item -LiteralPath (Join-Path $TestDrive 'clean\app.txt')).LastWriteTimeUtc = [datetime]::UtcNow.AddMinutes(1)
        $before = (Get-FileHash -LiteralPath $index).Hash
        (Get-Decision -Command 'git reset --hard').Decision | Should -BeExactly 'none'
        (Get-FileHash -LiteralPath $index).Hash | Should -BeExactly $before
    }
}

Describe 'command-guard process contract' {
    It 'writes one JSON object, exits 0, and keeps stderr empty: <Name>' -ForEach @(
        @{ Name = 'deny'; Command = 'git push --force Marker9Z'; Tree = 'clean'; Expected = 'deny' }
        @{ Name = 'dirty reset'; Command = 'git reset --hard'; Tree = 'dirty'; Expected = 'deny' }
        @{ Name = 'clean reset'; Command = 'git reset --hard'; Tree = 'clean'; Expected = 'none' }
        @{ Name = 'garbage'; Command = $null; Tree = 'clean'; Expected = 'none' }
        @{ Name = 'oversized'; Command = 'a' * 1048600; Tree = 'clean'; Expected = 'none' }
    ) {
        $payload = if ($null -eq $Command) { 'garbage' } else { Get-GuardEventText -Command $Command -Tree $Tree }
        $result = Invoke-Guard -Payload $payload
        $result.ExitCode | Should -Be 0
        $result.Stderr | Should -BeNullOrEmpty
        $parsed = $result.Stdout.Trim() | ConvertFrom-Json -AsHashtable -NoEnumerate
        $parsed | Should -BeOfType [System.Collections.IDictionary]
        if ($Expected -eq 'deny') {
            $parsed['permissionDecision'] | Should -BeExactly 'deny'
            $result.Stdout.Contains('Marker9Z') | Should -BeFalse
        }
        else {
            $parsed.Count | Should -Be 0
        }
    }

    It 'still denies when the observe module is absent' {
        $copy = Join-Path $TestDrive 'alone\hooks\safety\command-guard.ps1'
        New-Item -ItemType Directory -Path (Split-Path $copy) -Force | Out-Null
        Copy-Item -LiteralPath $script:HookScript -Destination $copy
        $result = Invoke-TestHook -Mode '-File' -Target $copy -Payload (Get-GuardEventText -Command 'gh pr merge') -WorkingDirectory $TestDrive
        $result.ExitCode | Should -Be 0
        $result.Stderr | Should -BeNullOrEmpty
        ($result.Stdout | ConvertFrom-Json -AsHashtable)['permissionDecision'] | Should -BeExactly 'deny'
    }
}
