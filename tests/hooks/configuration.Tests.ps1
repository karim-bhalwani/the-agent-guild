BeforeAll {
    . (Join-Path $PSScriptRoot 'HookTestHelpers.ps1')
    $script:RepoRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..')).Path
}

Describe 'Hook configuration' {
    It 'needs the same PowerShell version everywhere, so an old one fails at install and not silently in a guard' {
        $files = @(Get-ChildItem -LiteralPath (Join-Path $script:RepoRoot 'hooks') -Recurse -File -Filter '*.ps1') +
            @(Get-Item -LiteralPath (Join-Path $script:RepoRoot 'install.ps1'), (Join-Path $script:RepoRoot 'verify-installed-core.ps1'),
                (Join-Path $script:RepoRoot 'templates\hook\example-session-start.ps1'))
        $files.Count | Should -BeGreaterThan 10
        foreach ($file in $files) {
            @(Get-Content -LiteralPath $file.FullName -TotalCount 1)[0] | Should -BeExactly '#Requires -Version 7.4' -Because $file.Name
        }
    }

    It 'provides a user-level sessionStart configuration' {
        $configPath = Join-Path $script:RepoRoot 'hooks\the-agent-guild-core.json'
        Test-Path -LiteralPath $configPath -PathType Leaf | Should -BeTrue
    }

    It 'AC-401 registers one TAG startup hook and one matched post-tool hook with resolvable paths' {
        $configPath = Join-Path $script:RepoRoot 'hooks\the-agent-guild-core.json'
        Test-Path -LiteralPath $configPath -PathType Leaf | Should -BeTrue
        $config = Get-Content -LiteralPath $configPath -Raw | ConvertFrom-Json -AsHashtable

        $config.version | Should -Be 1
        $activeRegistrations = @(Get-ChildItem -LiteralPath (Join-Path $script:RepoRoot 'hooks') `
                -File -Filter '*.json' | Sort-Object Name)
        @($activeRegistrations.Name) | Should -Be @('the-agent-guild-core.json', 'the-agent-guild-data.json', 'the-agent-guild-guards.json',
            'the-agent-guild-observe.json', 'the-agent-guild-safety.json', 'the-agent-guild-subagents.json')
        @($config.hooks.Keys | Sort-Object) | Should -Be @('postToolUse', 'sessionStart')
        @($config.hooks.sessionStart).Count | Should -Be 1
        @($config.hooks.postToolUse).Count | Should -Be 1
        $config.hooks.sessionStart[0].timeoutSec | Should -Be 5
        $config.hooks.postToolUse[0].matcher | Should -BeExactly '^(?:create|edit|apply_patch)$'
        $config.hooks.postToolUse[0].timeoutSec | Should -Be 5
        $config.hooks.sessionStart[0].powershell | Should -Match 'the-agent-guild-core.*session-start\.ps1'
        $config.hooks.postToolUse[0].powershell | Should -Match 'the-agent-guild-core.*file-advisors\.ps1'
        foreach ($scriptName in @('session-start.ps1', 'file-advisors.ps1')) {
            Test-Path -LiteralPath (Join-Path $script:RepoRoot "hooks\the-agent-guild-core\$scriptName") |
                Should -BeTrue
        }
    }

    It 'AC-DB-4 registers one data guard for database tools, which fails closed only in privacy mode' {
        $configPath = Join-Path $script:RepoRoot 'hooks\the-agent-guild-data.json'
        $config = Get-Content -LiteralPath $configPath -Raw | ConvertFrom-Json -AsHashtable
        $config['version'] | Should -Be 1
        @($config['hooks'].Keys) | Should -Be @('preToolUse')
        @($config['hooks']['preToolUse']).Count | Should -Be 1
        $entry = $config['hooks']['preToolUse'][0]
        @($entry.Keys | Sort-Object) | Should -Be @('matcher', 'powershell', 'timeoutSec', 'type')
        $entry['type'] | Should -BeExactly 'command'
        $entry['timeoutSec'] | Should -Be 5
        foreach ($name in @('mssql_run_query', 'mssql-query', 'mcp_mssql_query', 'postgres-query', 'mcp_postgres_query', 'my-postgres-query',
                'postgres-mcp-run_sql', 'sqlite-read_query', 'snowflake-execute', 'azure-sql-list_tables', 'mongodb-find', 'supabase-execute_sql')) {
            $name -cmatch ('^(?:' + $entry['matcher'] + ')$') | Should -BeTrue -Because $name
        }
        foreach ($name in @('powershell', 'create', 'edit', 'view', 'mssql_connect', 'mssql_run_query_x', 'postgres', 'tag-data-privacy-list_tables', 'github-search_code', 'sqlitex-query')) {
            $name -cmatch ('^(?:' + $entry['matcher'] + ')$') | Should -BeFalse -Because $name
        }
        $entry['powershell'] | Should -Match 'the-agent-guild-data.*db-call-guard\.ps1.*block-mssql-tool.*; exit 0$'
        Test-Path -LiteralPath (Join-Path $script:RepoRoot 'hooks\the-agent-guild-data\db-call-guard.ps1') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $script:RepoRoot 'hooks\the-agent-guild-ai') -PathType Container | Should -BeTrue
        # The file advisors load this library, so the category needs no registration and no process of its own.
        @(Get-ChildItem -LiteralPath (Join-Path $script:RepoRoot 'hooks\the-agent-guild-ai') -File -Filter '*.ps1').Name |
            Should -Be @('skill-contract.ps1')
        Test-Path -LiteralPath (Join-Path $script:RepoRoot 'hooks\the-agent-guild-ai.json') | Should -BeFalse
    }

    It 'the data launcher denies only when <Case>' -ForEach @(
        @{ Case = 'privacy mode is on and the guard is missing'; Flag = $true; Script = $null; Expected = 'deny' }
        @{ Case = 'privacy mode is on and the guard is broken'; Flag = $true; Script = 'param( {'; Expected = 'deny' }
        @{ Case = 'the guard denies, not when privacy mode is off'; Flag = $false; Script = $null; Expected = 'none' }
        @{ Case = 'the guard denies, not when it is broken without privacy mode'; Flag = $false; Script = 'param( {'; Expected = 'none' }
    ) {
        $config = Get-Content -LiteralPath (Join-Path $script:RepoRoot 'hooks\the-agent-guild-data.json') -Raw | ConvertFrom-Json -AsHashtable
        $target = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path (Join-Path $target 'tag-data-privacy'), (Join-Path $target 'hooks\the-agent-guild-data') -Force | Out-Null
        if ($Flag) { Set-Content -LiteralPath (Join-Path $target 'tag-data-privacy\block-mssql-tool') -Value '' }
        if ($Script) { Set-Content -LiteralPath (Join-Path $target 'hooks\the-agent-guild-data\db-call-guard.ps1') -Value $Script }
        $result = Invoke-TestHook -Mode '-Command' -Target $config['hooks']['preToolUse'][0]['powershell'] -Payload '' `
            -WorkingDirectory $TestDrive -Environment @{ COPILOT_HOME = $target }
        $result.ExitCode | Should -Be 0
        $parsed = $result.Stdout.Trim() | ConvertFrom-Json -AsHashtable
        if ($Expected -eq 'deny') { $parsed['permissionDecision'] | Should -BeExactly 'deny' } else { $parsed.Count | Should -Be 0 }
    }

    It 'registers <File> with exactly the expected fail-open hooks' -ForEach @(
        @{ File = 'the-agent-guild-guards.json'; Expected = @(
                @{ Event = 'preToolUse'; Script = 'the-agent-guild-safety.*pre-tool-guards'; Matcher = '^(?:powershell|create|edit|apply_patch|(?:.+[-_])?(?:merge_pull_request|delete_repository))$'; Timeout = 5 }) }
        @{ File = 'the-agent-guild-safety.json'; Expected = @(
                @{ Event = 'postToolUse'; Script = 'the-agent-guild-safety.*secret-redactor'; Matcher = '^(?:view|grep|rg|powershell|read_powershell)$'; Timeout = 5 }
                @{ Event = 'agentStop'; Script = 'the-agent-guild-safety.*stop-gate'; Matcher = $null; Timeout = 600 }) }
        @{ File = 'the-agent-guild-observe.json'; Expected = @(
                @{ Event = 'errorOccurred'; Script = 'the-agent-guild-observe.*host-error'; Matcher = $null; Timeout = 5 }) }
        @{ File = 'the-agent-guild-subagents.json'; Expected = @(
                @{ Event = 'subagentStart'; Script = 'the-agent-guild-core.*subagent-start'; Matcher = $null; Timeout = 5 }) }
        # Copilot CLI ignored the matcher on postToolUseFailure, so only postToolUse has one.
        @{ File = 'the-agent-guild-observe\usage-registration.json.template'; Expected = @(
                @{ Event = 'postToolUse'; Script = 'the-agent-guild-observe.*usage-recorder'; Matcher = '^(?:skill|view|tag-data-privacy-.+)$'; Timeout = 5 }
                @{ Event = 'postToolUseFailure'; Script = 'the-agent-guild-observe.*usage-recorder'; Matcher = $null; Timeout = 5 }
                @{ Event = 'subagentStart'; Script = 'the-agent-guild-observe.*usage-recorder'; Matcher = $null; Timeout = 5 }) }
        @{ File = 'the-agent-guild-evolve\evolve-registration.json.template'; Expected = @(
                @{ Event = 'postToolUseFailure'; Script = 'the-agent-guild-evolve.*evolve-recorder'; Matcher = $null; Timeout = 5 }) }
    ) {
        $config = Get-Content -LiteralPath (Join-Path $script:RepoRoot 'hooks' $File) -Raw | ConvertFrom-Json -AsHashtable
        $config['version'] | Should -Be 1
        @($config['hooks'].Keys | Sort-Object) | Should -Be @($Expected | ForEach-Object { $_.Event } | Sort-Object)
        foreach ($item in $Expected) {
            @($config['hooks'][$item.Event]).Count | Should -Be 1
            $entry = $config['hooks'][$item.Event][0]
            $keys = if ($item.Matcher) { @('matcher', 'powershell', 'timeoutSec', 'type') } else { @('powershell', 'timeoutSec', 'type') }
            @($entry.Keys | Sort-Object) | Should -Be $keys
            $entry['type'] | Should -BeExactly 'command'
            $entry['timeoutSec'] | Should -Be $item.Timeout
            $entry['matcher'] | Should -BeExactly $item.Matcher
            $entry['powershell'] | Should -Match ('^try \{ .*' + $item.Script + '\.ps1.*\} catch \{ ''\{\}'' \}; exit 0$')
        }
    }

    It 'keeps every .json file at the top of hooks, because VS Code loads those in subfolders too' {
        @(Get-ChildItem -LiteralPath (Join-Path $script:RepoRoot 'hooks') -Directory |
                Get-ChildItem -Recurse -File -Filter '*.json' |
                ForEach-Object FullName) | Should -BeNullOrEmpty
    }

    It 'a missing or broken script behind <_> leaves the host unblocked' -ForEach @(
        'the-agent-guild-safety.json', 'the-agent-guild-guards.json', 'the-agent-guild-observe.json', 'the-agent-guild-subagents.json'
    ) {
        $config = Get-Content -LiteralPath (Join-Path $script:RepoRoot 'hooks' $_) -Raw | ConvertFrom-Json -AsHashtable
        $emptyProfile = Join-Path $TestDrive 'profile without hooks'
        $brokenProfile = Join-Path $TestDrive 'profile with broken hooks'
        New-Item -ItemType Directory -Path $emptyProfile -Force | Out-Null
        foreach ($script in Get-ChildItem -LiteralPath (Join-Path $script:RepoRoot 'hooks') -Recurse -File -Filter '*.ps1') {
            $folder = New-Item -ItemType Directory -Path (Join-Path $brokenProfile 'hooks' $script.Directory.Name) -Force
            Set-Content -LiteralPath (Join-Path $folder.FullName $script.Name) -Value 'param( {'
        }
        foreach ($eventName in $config['hooks'].Keys) {
            foreach ($hookProfile in $emptyProfile, $brokenProfile) {
                # No payload: the launcher exits without reading stdin here, so a write could hit a closed pipe.
                $result = Invoke-TestHook -Mode '-Command' -Target $config['hooks'][$eventName][0]['powershell'] -Payload '' `
                    -WorkingDirectory $TestDrive -Environment @{ COPILOT_HOME = $hookProfile }
                $because = "$eventName in the $(Split-Path -Path $hookProfile -Leaf)"
                $result.ExitCode | Should -Be 0 -Because $because
                $result.Stdout.Trim() | Should -BeExactly '{}' -Because $because
            }
        }
    }

    It 'AC-DB-4 has no duplicate command registrations across categories' {
        $commands = foreach ($file in Get-ChildItem -LiteralPath (Join-Path $script:RepoRoot 'hooks') -File -Filter '*.json') {
            $config = Get-Content -LiteralPath $file.FullName -Raw | ConvertFrom-Json -AsHashtable
            foreach ($eventName in $config['hooks'].Keys) {
                foreach ($entry in $config['hooks'][$eventName]) { "$eventName|$($entry['powershell'])" }
            }
        }
        @($commands).Count | Should -Be 8
        @($commands | Sort-Object -Unique).Count | Should -Be @($commands).Count
    }

    It 'AC-206 refreshes the managed hook tree and runs installed facts from a profile with spaces' {
        $target = Join-Path $TestDrive 'profile with spaces'
        $targetHooks = Join-Path $target 'hooks'
        $installer = Join-Path $script:RepoRoot 'install.ps1'
        $firstInstall = Invoke-TestHook -Mode '-File' -Target $installer -WorkingDirectory $TestDrive `
            -Environment @{ INSTALL_TARGET_ROOT = $target; COPILOT_HOME = $target; APPDATA = $target }
        $firstInstall.ExitCode | Should -Be 0 -Because ($firstInstall.Stdout + $firstInstall.Stderr)

        # Without the install record, the refresh cannot tell old TAG files from yours and replaces the folder.
        Remove-Item -LiteralPath (Join-Path $target 'tag\install-manifest.json')
        New-Item -ItemType Directory -Path $targetHooks, (Join-Path $targetHooks 'stale-category') -Force |
            Out-Null
        Set-Content -LiteralPath (Join-Path $targetHooks 'stale-registration.json') -Value '{}'
        Set-Content -LiteralPath (Join-Path $targetHooks 'session-start.ps1') -Value 'throw "Stale flat-layout hook ran."'
        $refresh = Invoke-TestHook -Mode '-File' -Target $installer -WorkingDirectory $TestDrive `
            -Environment @{ INSTALL_TARGET_ROOT = $target; COPILOT_HOME = $target; APPDATA = $target }
        $refresh.ExitCode | Should -Be 0 -Because ($refresh.Stdout + $refresh.Stderr)

        @(Get-ChildItem -LiteralPath $targetHooks -File -Filter '*.json' | Sort-Object Name).Name |
            Should -Be @('the-agent-guild-core.json', 'the-agent-guild-data.json', 'the-agent-guild-guards.json',
            'the-agent-guild-observe.json', 'the-agent-guild-safety.json', 'the-agent-guild-subagents.json')
        $installedGuard = Join-Path $targetHooks 'the-agent-guild-data\db-call-guard.ps1'
        (Get-FileHash -LiteralPath $installedGuard).Hash |
            Should -Be (Get-FileHash -LiteralPath (Join-Path $script:RepoRoot 'hooks\the-agent-guild-data\db-call-guard.ps1')).Hash
        $dataConfig = Get-Content -LiteralPath (Join-Path $targetHooks 'the-agent-guild-data.json') -Raw | ConvertFrom-Json
        $guardPayload = '{"toolName":"mssql_run_query","toolArgs":{"query":"DELETE FROM dbo.T","queryTypes":["DELETE"]},"cwd":"C:\\"}'
        $guard = Invoke-TestHook -Mode '-Command' -Target $dataConfig.hooks.preToolUse[0].powershell -Payload $guardPayload `
            -WorkingDirectory $TestDrive -Environment @{ COPILOT_HOME = $target }
        $guard.ExitCode | Should -Be 0
        ($guard.Stdout | ConvertFrom-Json).permissionDecision | Should -BeExactly 'deny'
        $guards = Get-Content -LiteralPath (Join-Path $targetHooks 'the-agent-guild-guards.json') -Raw | ConvertFrom-Json
        foreach ($command in 'sqlcmd -Q "DROP TABLE dbo.T"', 'git push --force', "Remove-Item '$targetHooks' -Recurse") {
            $payload = @{ toolName = 'powershell'; cwd = $TestDrive; toolArgs = @{ command = $command } } | ConvertTo-Json -Compress
            $guard = Invoke-TestHook -Mode '-Command' -Target $guards.hooks.preToolUse[0].powershell -Payload $payload `
                -WorkingDirectory $TestDrive -Environment @{ COPILOT_HOME = $target }
            $guard.ExitCode | Should -Be 0
            ($guard.Stdout | ConvertFrom-Json).permissionDecision | Should -BeExactly 'deny' -Because $command
        }
        Test-Path -LiteralPath (Join-Path $targetHooks 'session-start.ps1') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $targetHooks 'stale-category') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $targetHooks 'stale-registration.json') | Should -BeFalse
        $configPath = Join-Path $targetHooks 'the-agent-guild-core.json'
        $config = Get-Content -LiteralPath $configPath -Raw | ConvertFrom-Json
        $config.version | Should -Be 1
        @($config.hooks.sessionStart).Count | Should -Be 1

        $workspace = Join-Path $TestDrive ('installed workspace [literal] ' + [char]0x03BB)
        New-Item -ItemType Directory -Path (Join-Path $workspace '.copilot\context'),
            (Join-Path $workspace '.copilot\state') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $workspace '.git'),
            (Join-Path $workspace '.copilot\context\PROJECT_CONTEXT.md'),
            (Join-Path $workspace '.copilot\state\SESSION_STATE.md') -Value 'synthetic-private-marker'
        $payload = @{ sessionId = 'x'; timestamp = 1; cwd = $workspace; source = 'new' } | ConvertTo-Json -Compress
        $result = Invoke-TestHook -Mode '-Command' -Target $config.hooks.sessionStart[0].powershell `
            -Payload $payload -WorkingDirectory $TestDrive -Environment @{ COPILOT_HOME = $target }

        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stderr | Should -BeNullOrEmpty
        ($result.Stdout | ConvertFrom-Json).additionalContext | Should -BeExactly (@(
            'The Agent Guild diagnostic hook is active.'
            'Workspace facts (presence only; no validity, freshness, or resume status inferred):'
            '- Git metadata entry at workspace root: present.'
            '- Project context file: present.'
            '- Session checkpoint file: present.'
        ) -join "`n")
        $result.Stdout.Contains('synthetic-private-marker') | Should -BeFalse
    }

    It 'AC-309 runs one installed post-tool advisor from a disposable Unicode profile' {
        $target = Join-Path $TestDrive ('advisor profile [literal] ' + [char]0x03BB)
        $install = Invoke-TestHook -Mode '-File' -Target (Join-Path $script:RepoRoot 'install.ps1') `
            -WorkingDirectory $TestDrive -Environment @{ INSTALL_TARGET_ROOT = $target; COPILOT_HOME = $target }
        $install.ExitCode | Should -Be 0 -Because ($install.Stdout + $install.Stderr)
        $config = Get-Content -LiteralPath (Join-Path $target 'hooks\the-agent-guild-core.json') -Raw |
            ConvertFrom-Json -AsHashtable
        @($config['hooks'].Keys | Sort-Object) | Should -Be @('postToolUse', 'sessionStart')
        @($config['hooks']['postToolUse']).Count | Should -Be 1
        $entry = $config['hooks']['postToolUse'][0]
        $entry['matcher'] | Should -BeExactly '^(?:create|edit|apply_patch)$'
        $entry['timeoutSec'] | Should -Be 5
        foreach ($name in @('create', 'edit', 'apply_patch')) { $name -cmatch ('^(?:' + $entry['matcher'] + ')$') | Should -BeTrue }
        foreach ($name in @('powershell', 'edited', 'view')) {
            $name -cmatch ('^(?:' + $entry['matcher'] + ')$') | Should -BeFalse
        }
        $workspace = Join-Path $TestDrive ('edited workspace [literal] ' + [char]0x03BB)
        New-Item -ItemType Directory -Path $workspace -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $workspace 'broken.json') -Value '{'
        $payload = @{
            sessionId = 'synthetic'; timestamp = 1; cwd = $workspace; toolName = 'edit'
            toolArgs = @{ path = 'broken.json' }; toolResult = @{ resultType = 'success' }
        } | ConvertTo-Json -Depth 5 -Compress
        $result = Invoke-TestHook -Mode '-Command' -Target $entry['powershell'] -Payload $payload `
            -WorkingDirectory $TestDrive -Environment @{ COPILOT_HOME = $target }
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stderr | Should -BeNullOrEmpty
        ($result.Stdout | ConvertFrom-Json -AsHashtable)['additionalContext'] | Should -BeExactly (
            'core.changed-file-syntax: JSON syntax errors detected in the edited file; review editor diagnostics.'
        )
        Test-Path -LiteralPath (Join-Path $target 'tests') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $target 'templates') | Should -BeFalse
    }
}
