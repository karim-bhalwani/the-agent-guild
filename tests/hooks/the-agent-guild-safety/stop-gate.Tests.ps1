BeforeAll {
    . (Join-Path $PSScriptRoot '..\HookTestHelpers.ps1')
    $script:RepoRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..\..')).Path
    $script:HookScript = Join-Path $script:RepoRoot 'hooks\the-agent-guild-safety\stop-gate.ps1'
    $script:CliScript = Join-Path $script:RepoRoot 'hooks\the-agent-guild-safety\tag-gate.ps1'
    $script:SavedEnvironment = @{}
    foreach ($name in 'COPILOT_HOME', 'TAG_OBSERVE', 'GIT_CONFIG_GLOBAL', 'GIT_CONFIG_NOSYSTEM') {
        $script:SavedEnvironment[$name] = [Environment]::GetEnvironmentVariable($name)
    }
    $env:TAG_OBSERVE = 'off'
    $env:GIT_CONFIG_NOSYSTEM = '1'
    $env:GIT_CONFIG_GLOBAL = Join-Path $TestDrive 'gitconfig'
    [System.IO.File]::WriteAllText($env:GIT_CONFIG_GLOBAL, '')
    $env:COPILOT_HOME = Join-Path $TestDrive 'profile-initial'
    . $script:HookScript -LibraryOnly

    function New-Workspace {
        param([string]$Name = 'repo', [switch]$NoGit)
        $path = Join-Path $script:Case $Name
        $null = New-Item -ItemType Directory -Path $path -Force
        if (-not $NoGit) {
            git -C $path init --quiet
            [System.IO.File]::WriteAllText((Join-Path $path 'tracked.txt'), 'one')
            git -C $path add tracked.txt
            git -C $path -c user.email=t@example.invalid -c user.name=t commit --quiet -m init
        }
        $path
    }

    function Set-Gate {
        param([Parameter(Mandatory)][hashtable[]]$Gates)
        $directory = Join-Path $env:COPILOT_HOME 'tag'
        $null = New-Item -ItemType Directory -Path $directory -Force
        @{ version = 1; gates = @($Gates) } | ConvertTo-Json -Depth 4 |
            Set-Content -LiteralPath (Join-Path $directory 'gates.json')
    }

    function New-Gate {
        param([string]$Root, [string]$Command, [int]$TimeoutSec = 30)
        @{ root = $Root; command = $Command; timeoutSec = $TimeoutSec }
    }

    function Get-EventText {
        param([string]$Cwd, [string]$SessionId = 's1')
        @{ sessionId = $SessionId; timestamp = 1; cwd = $Cwd; transcriptPath = 'Z:\never-read'
            stopReason = 'end_turn'; stop_hook_active = $false } | ConvertTo-Json -Compress
    }

    function Invoke-Gate {
        param([string]$Cwd, [string]$SessionId = 's1')
        Get-StopGateResult -EventText (Get-EventText -Cwd $Cwd -SessionId $SessionId)
    }

    function Get-CountingCommand {
        param([string]$Tail = 'exit 0')
        "Add-Content -LiteralPath '$($script:Counter)' -Value x; $Tail"
    }

    function Get-RunCount {
        if (Test-Path -LiteralPath $script:Counter) { @(Get-Content -LiteralPath $script:Counter).Count } else { 0 }
    }

    function Invoke-Cli {
        param([string]$Arguments, [string]$WorkingDirectory = $script:Case)
        $command = "& '$($script:CliScript)' $Arguments; exit `$LASTEXITCODE"
        Invoke-TestHook -Mode '-Command' -Target $command -WorkingDirectory $WorkingDirectory -TimeoutSeconds 30
    }
}

AfterAll {
    foreach ($name in $script:SavedEnvironment.Keys) {
        [Environment]::SetEnvironmentVariable($name, $script:SavedEnvironment[$name])
    }
}

Describe 'stop-gate' {
BeforeEach {
    $script:Case = Join-Path $TestDrive ([guid]::NewGuid().ToString('N').Substring(0, 8))
    $null = New-Item -ItemType Directory -Path $script:Case
    $env:COPILOT_HOME = Join-Path $script:Case 'profile'
    $script:Counter = Join-Path $script:Case 'count.txt'
}

Context 'selection' {
    It 'returns nothing when there is no config' {
        $result = Invoke-Gate -Cwd (New-Workspace -NoGit)
        $result.Output | Should -BeExactly '{}'
        $result.ErrorText | Should -BeNullOrEmpty
    }

    It 'ignores another folder and a sibling with the same prefix' {
        $repo = New-Workspace -Name 'repo' -NoGit
        $sibling = New-Workspace -Name 'repo2' -NoGit
        $other = New-Workspace -Name 'other' -NoGit
        Set-Gate (New-Gate $repo (Get-CountingCommand 'exit 3'))
        (Invoke-Gate -Cwd $sibling).Output | Should -BeExactly '{}'
        (Invoke-Gate -Cwd $other).Output | Should -BeExactly '{}'
        Get-RunCount | Should -Be 0
    }

    It 'matches a nested cwd case-insensitively and prefers the longest root' {
        $repo = New-Workspace -NoGit
        $inner = Join-Path $repo 'inner'
        $deep = Join-Path $inner 'deep'
        $null = New-Item -ItemType Directory -Path $deep
        Set-Gate (New-Gate $repo 'Write-Output OUTER; exit 3'), (New-Gate $inner 'Write-Output INNER; exit 3')
        (Invoke-Gate -Cwd $deep.ToUpperInvariant()).Output | Should -Match 'INNER'
        (Invoke-Gate -Cwd $repo).Output | Should -Match 'OUTER'
    }

    It 'ignores gate definitions that live in the workspace' {
        $repo = New-Workspace -NoGit
        $body = @{ version = 1; gates = @(New-Gate $repo (Get-CountingCommand 'exit 3')) } | ConvertTo-Json -Depth 4
        foreach ($relative in 'gates.json', 'tag\gates.json', '.copilot\tag\gates.json', '.github\gates.json') {
            $path = Join-Path $repo $relative
            $null = New-Item -ItemType Directory -Path (Split-Path $path) -Force
            Set-Content -LiteralPath $path -Value $body
        }
        (Invoke-Gate -Cwd $repo).Output | Should -BeExactly '{}'
        Get-RunCount | Should -Be 0
    }

    It 'ignores a relative profile location' {
        $repo = New-Workspace -NoGit
        $env:COPILOT_HOME = '.'
        Push-Location -LiteralPath $repo
        try {
            Set-Gate (New-Gate $repo (Get-CountingCommand 'exit 3'))
            (Invoke-Gate -Cwd $repo).Output | Should -BeExactly '{}'
        }
        finally { Pop-Location }
        Get-RunCount | Should -Be 0
    }

    It 'fails open on a malformed config without echoing it' {
        $repo = New-Workspace -NoGit
        $directory = Join-Path $env:COPILOT_HOME 'tag'
        $null = New-Item -ItemType Directory -Path $directory -Force
        foreach ($body in '{ SECRETMARK', '[1]', '{"version":2,"gates":[]}') {
            Set-Content -LiteralPath (Join-Path $directory 'gates.json') -Value $body
            $result = Invoke-Gate -Cwd $repo
            $result.Output | Should -BeExactly '{}'
            $result.ErrorText | Should -Not -BeNullOrEmpty
            $result.ErrorText | Should -Not -Match 'SECRETMARK'
        }
    }

    It 'returns nothing for a malformed event' {
        $repo = New-Workspace -NoGit
        Set-Gate (New-Gate $repo (Get-CountingCommand 'exit 3'))
        foreach ($text in '', 'nope', '[]', '{"sessionId":"s"}', '{"sessionId":"s","cwd":"relative"}') {
            (Get-StopGateResult -EventText $text).Output | Should -BeExactly '{}'
        }
        Get-RunCount | Should -Be 0
    }

    It 'refuses a reparse point as the profile tag folder' {
        $repo = New-Workspace -NoGit
        Set-Gate (New-Gate $repo (Get-CountingCommand 'exit 3'))
        $tag = Join-Path $env:COPILOT_HOME 'tag'
        $target = Join-Path $script:Case 'elsewhere'
        Move-Item -LiteralPath $tag -Destination $target
        $null = New-Item -ItemType Junction -Path $tag -Target $target
        (Invoke-Gate -Cwd $repo).Output | Should -BeExactly '{}'
        Get-RunCount | Should -Be 0
    }
}

Context 'check result' {
    It 'passes with exit code 0' {
        $repo = New-Workspace
        Set-Gate (New-Gate $repo (Get-CountingCommand))
        $result = Invoke-Gate -Cwd $repo
        $result.Output | Should -BeExactly '{}'
        $result.Outcome | Should -BeExactly 'CLEAN'
        Get-RunCount | Should -Be 1
    }

    It 'treats <command> as failed' -ForEach @(
        @{ Command = 'cmd /c exit 3' }
        @{ Command = 'cmd /c exit 3; Write-Output after' }
        @{ Command = 'Get-Item -LiteralPath Z:\missing-tag; Write-Output after' }
        @{ Command = 'throw "boom"' }
        @{ Command = 'no-such-command-tag' }
    ) {
        $repo = New-Workspace -NoGit
        Set-Gate (New-Gate $repo $command)
        ((Invoke-Gate -Cwd $repo).Output | ConvertFrom-Json).decision | Should -BeExactly 'block'
    }

    It 'blocks with the fixed intro and the output tail, without ANSI codes' {
        $repo = New-Workspace -NoGit
        Set-Gate (New-Gate $repo 'Write-Output "$([char]27)[31mRED-MARK$([char]27)[0m"; [Console]::Error.WriteLine("ERR-MARK"); exit 3')
        $result = Invoke-Gate -Cwd $repo
        $output = $result.Output | ConvertFrom-Json
        $output.decision | Should -BeExactly 'block'
        $output.reason | Should -Match 'check the user registered'
        $output.reason | Should -Match 'Do not weaken, skip or delete tests'
        $output.reason | Should -Match 'the fix needs a change the user ruled out, stop and tell the user'
        $output.reason | Should -Match 'RED-MARK'
        $output.reason | Should -Match 'ERR-MARK'
        $output.reason.Contains([char]27) | Should -BeFalse
        $result.Outcome | Should -BeExactly 'FINDING'
        $result.Decision | Should -BeExactly 'block'
    }

    It 'masks a known secret in the check output' {
        $value = 'zzgate' + [guid]::NewGuid().ToString('N')
        $env:TAG_DP_TESTONLY_CONNECTION = "Server=s;Uid=u;Pwd=$value"
        try {
            foreach ($text in "login failed for Pwd=$value", ("$value " * 400)) {
                $tail = Get-StopGateOutputTail -Stdout $text -Stderr "err $value" -Root "$TestDrive"
                $tail.Contains($value) | Should -BeFalse
                $tail.Contains($value.Substring(8)) | Should -BeFalse
                $tail | Should -BeLike '*REDACTED-BY-TAG*'
            }
        }
        finally { Remove-Item Env:TAG_DP_TESTONLY_CONNECTION }
    }

    It 'keeps only the end of huge output' {
        $repo = New-Workspace -NoGit
        Set-Gate (New-Gate $repo '[Console]::Out.Write("HEAD-MARK"); $l = "x" * 65536; foreach ($i in 1..300) { [Console]::Out.WriteLine($l); [Console]::Error.WriteLine($l) }; Write-Output TAIL-MARK; exit 1')
        $reason = ((Invoke-Gate -Cwd $repo).Output | ConvertFrom-Json).reason
        $reason | Should -Match 'TAIL-MARK'
        $reason | Should -Not -Match 'HEAD-MARK'
        $reason.Length | Should -BeLessThan 5000
    }

    It 'does not wait for input' {
        $repo = New-Workspace -NoGit
        Set-Gate (New-Gate $repo '$null = [Console]::In.ReadToEnd(); exit 0' 20)
        (Invoke-Gate -Cwd $repo).Outcome | Should -BeExactly 'CLEAN'
    }

    It 'blocks three times, then releases and starts fresh' {
        $repo = New-Workspace -NoGit
        Set-Gate (New-Gate $repo 'exit 3')
        foreach ($i in 1..3) { (Invoke-Gate -Cwd $repo).Output | Should -Match '"block"' }
        $released = Invoke-Gate -Cwd $repo
        $released.Output | Should -BeExactly '{}'
        $released.ErrorText | Should -Match 'still fails'
        (Invoke-Gate -Cwd $repo).Output | Should -Match '"block"'
    }

    It 'counts attempts per session' {
        $repo = New-Workspace -NoGit
        Set-Gate (New-Gate $repo 'exit 3')
        foreach ($i in 1..3) { $null = Invoke-Gate -Cwd $repo }
        (Invoke-Gate -Cwd $repo -SessionId 's2').Output | Should -Match '"block"'
        (Invoke-Gate -Cwd $repo -SessionId 's1').Output | Should -BeExactly '{}'
    }

    It 'fails open when state cannot be written' {
        $repo = New-Workspace -NoGit
        Set-Gate (New-Gate $repo 'exit 3')
        Set-Content -LiteralPath (Join-Path $env:COPILOT_HOME 'tag\gate-state') -Value 'a file, not a folder'
        $result = Invoke-Gate -Cwd $repo
        $result.Output | Should -BeExactly '{}'
        $result.ErrorText | Should -Not -BeNullOrEmpty
    }

    It 'kills a hanging check and its child, then fails open' {
        $repo = New-Workspace -NoGit
        $pidFile = Join-Path $script:Case 'child.pid'
        Set-Gate (New-Gate $repo "`$p = Start-Process pwsh -ArgumentList '-NoProfile','-Command','Start-Sleep 60' -NoNewWindow -PassThru; Set-Content -LiteralPath '$pidFile' -Value `$p.Id; Start-Sleep 60" 5)
        $clock = [System.Diagnostics.Stopwatch]::StartNew()
        $result = Invoke-Gate -Cwd $repo
        $clock.Elapsed.TotalSeconds | Should -BeLessThan 30
        $result.Output | Should -BeExactly '{}'
        $result.ErrorText | Should -Match 'time limit'
        $childId = [int](Get-Content -LiteralPath $pidFile)
        $child = Get-Process -Id $childId -ErrorAction Ignore
        if ($child) { $null = $child.WaitForExit(5000) }
        (-not $child -or $child.HasExited) | Should -BeTrue
    }

    It 'handles spaces and Unicode in paths and output' {
        $repo = New-Workspace -Name "my repo $([char]0x00E9)$([char]0x4E2D)"
        Set-Gate (New-Gate $repo "Write-Output (Get-Location).Path; exit 3")
        $reason = ((Invoke-Gate -Cwd $repo).Output | ConvertFrom-Json).reason
        $reason | Should -Match ([regex]::Escape((Split-Path $repo -Leaf)))
    }
}

Context 'unchanged tree' {
    BeforeEach {
        $script:Repo = New-Workspace
        Set-Gate (New-Gate $script:Repo (Get-CountingCommand))
    }

    It 'skips an unchanged tree and reruns for edits, untracked files and commits' {
        $null = Invoke-Gate -Cwd $script:Repo
        (Invoke-Gate -Cwd $script:Repo).Outcome | Should -BeExactly 'SKIPPED'
        Get-RunCount | Should -Be 1

        Set-Content -LiteralPath (Join-Path $script:Repo 'tracked.txt') -Value 'two two'
        $null = Invoke-Gate -Cwd $script:Repo
        Get-RunCount | Should -Be 2

        $null = New-Item -ItemType Directory -Path (Join-Path $script:Repo 'new dir')
        Set-Content -LiteralPath (Join-Path $script:Repo 'new dir\u.txt') -Value 'a'
        $null = Invoke-Gate -Cwd $script:Repo
        Set-Content -LiteralPath (Join-Path $script:Repo 'new dir\u.txt') -Value 'ab'
        $null = Invoke-Gate -Cwd $script:Repo
        $null = Invoke-Gate -Cwd $script:Repo
        Get-RunCount | Should -Be 4

        git -C $script:Repo add -A
        git -C $script:Repo -c user.email=t@example.invalid -c user.name=t commit --quiet -m two
        $null = Invoke-Gate -Cwd $script:Repo
        Get-RunCount | Should -Be 5
    }

    It 'reruns when the registered command changes' {
        $null = Invoke-Gate -Cwd $script:Repo
        Set-Gate (New-Gate $script:Repo (Get-CountingCommand 'exit 3'))
        (Invoke-Gate -Cwd $script:Repo).Output | Should -Match '"block"'
    }

    It 'never skips when a nested repository hides changes' {
        $nested = Join-Path $script:Repo 'nested'
        git init --quiet $nested
        Set-Content -LiteralPath (Join-Path $nested 'n.txt') -Value 'a'
        $null = Invoke-Gate -Cwd $script:Repo
        $null = Invoke-Gate -Cwd $script:Repo
        Get-RunCount | Should -Be 2
    }

    It 'never skips a gate root that its parent repository ignores' {
        $sub = Join-Path $script:Repo 'ignored'
        $null = New-Item -ItemType Directory -Path $sub
        Set-Content -LiteralPath (Join-Path $script:Repo '.gitignore') -Value 'ignored/'
        Set-Gate (New-Gate $sub (Get-CountingCommand))
        $null = Invoke-Gate -Cwd $sub
        $null = Invoke-Gate -Cwd $sub
        Get-RunCount | Should -Be 2
    }

    It 'runs every time outside Git' {
        $plain = New-Workspace -Name 'plain' -NoGit
        Set-Gate (New-Gate $plain (Get-CountingCommand))
        $null = Invoke-Gate -Cwd $plain
        $null = Invoke-Gate -Cwd $plain
        Get-RunCount | Should -Be 2
    }
}

Context 'process contract' {
    It 'writes <label> as JSON with exit 0' -ForEach @(
        @{ Label = 'no decision'; Command = 'exit 0'; Expected = '^\{\}\s*$' }
        @{ Label = 'a block'; Command = 'exit 3'; Expected = '"decision":"block"' }
    ) {
        $repo = New-Workspace -Name "r $([char]0x00E9)$([char]0x4E2D)" -NoGit
        Set-Gate (New-Gate $repo $command)
        $result = Invoke-TestHook -Mode '-File' -Target $script:HookScript -Payload (Get-EventText $repo) `
            -WorkingDirectory $repo -TimeoutSeconds 30
        $result.ExitCode | Should -Be 0
        $result.Stdout | Should -Match $expected
        $result.Stderr | Should -BeNullOrEmpty
    }
}

Context 'tag-gate CLI' {
    It 'enables, lists and disables a gate' {
        $repo = New-Workspace -Name 'my repo' -NoGit
        $config = Join-Path $env:COPILOT_HOME 'tag\gates.json'
        $enabled = Invoke-Cli "enable -Command 'exit 0'" -WorkingDirectory $repo
        $enabled.ExitCode | Should -Be 0
        $enabled.Stdout | Should -Match 'exit 0'
        $enabled.Stdout | Should -Match ([regex]::Escape($repo))
        $gate = (Get-Content -LiteralPath $config -Raw | ConvertFrom-Json).gates
        $gate.root | Should -BeExactly $repo
        $gate.timeoutSec | Should -Be 300

        (Invoke-Cli "enable -Command 'exit 1' -Root '$repo\' -TimeoutSec 20").ExitCode | Should -Be 0
        @((Get-Content -LiteralPath $config -Raw | ConvertFrom-Json).gates).Count | Should -Be 1
        (Invoke-Cli 'list').Stdout | Should -Match 'exit 1'

        (Invoke-Cli "disable -Root '$repo'").ExitCode | Should -Be 0
        @((Get-Content -LiteralPath $config -Raw | ConvertFrom-Json).gates).Count | Should -Be 0
        (Invoke-Cli "disable -Root '$repo'").ExitCode | Should -Not -Be 0
    }

    It 'runs the check once and says that it passes' {
        $repo = New-Workspace -NoGit
        $result = Invoke-Cli "enable -Command '$((Get-CountingCommand) -replace "'", "''")' -Root '$repo'"
        $result.ExitCode | Should -Be 0
        $result.Stdout | Should -Match 'The check passes now'
        $result.Stdout | Should -Not -Match 'WARNING'
        Get-RunCount | Should -Be 1
    }

    It 'saves the gate and warns when <label>' -ForEach @(
        @{ Label = 'the check already fails'; Command = 'Write-Output BROKEN-TEST; exit 3'; Timeout = 20; Expected = 'already fails \(exit code 3\)[\s\S]*BROKEN-TEST' }
        @{ Label = 'the check runs out of time'; Command = 'Start-Sleep 60'; Timeout = 10; Expected = 'did not finish within 10 s' }
    ) {
        $repo = New-Workspace -NoGit
        $result = Invoke-Cli "enable -Command '$command' -Root '$repo' -TimeoutSec $timeout"
        $result.ExitCode | Should -Be 0
        $result.Stdout | Should -Match "WARNING: The check $expected"
        $gates = @((Get-Content -LiteralPath (Join-Path $env:COPILOT_HOME 'tag\gates.json') -Raw | ConvertFrom-Json).gates)
        $gates.Count | Should -Be 1
        $gates[0].command | Should -BeExactly $command
    }

    It 'does not count the first run as an attempt or a pass' {
        $repo = New-Workspace
        $null = Invoke-Cli "enable -Command 'exit 3' -Root '$repo' -TimeoutSec 20"
        foreach ($i in 1..3) { (Invoke-Gate -Cwd $repo).Output | Should -Match '"block"' }
    }

    It 'changes nothing with -WhatIf' {
        $repo = New-Workspace -NoGit
        (Invoke-Cli "enable -Command '$((Get-CountingCommand) -replace "'", "''")' -Root '$repo' -WhatIf").ExitCode | Should -Be 0
        Get-RunCount | Should -Be 0
        Test-Path -LiteralPath (Join-Path $env:COPILOT_HOME 'tag') | Should -BeFalse
    }

    It 'rejects <label>' -ForEach @(
        @{ Label = 'a missing command'; Arguments = "enable -Root '{0}'" }
        @{ Label = 'a blank command'; Arguments = "enable -Command '  ' -Root '{0}'" }
        @{ Label = 'a missing root'; Arguments = "enable -Command 'exit 0' -Root '{0}\nope'" }
        @{ Label = 'a relative root'; Arguments = "enable -Command 'exit 0' -Root '.'" }
        @{ Label = 'a drive root'; Arguments = "enable -Command 'exit 0' -Root 'C:\'" }
        @{ Label = 'a UNC root'; Arguments = "enable -Command 'exit 0' -Root '\\localhost\c$\Windows'" }
        @{ Label = 'a short timeout'; Arguments = "enable -Command 'exit 0' -Root '{0}' -TimeoutSec 9" }
        @{ Label = 'a long timeout'; Arguments = "enable -Command 'exit 0' -Root '{0}' -TimeoutSec 541" }
        @{ Label = 'an unknown action'; Arguments = 'remove' }
    ) {
        $repo = New-Workspace -NoGit
        $result = Invoke-Cli ($arguments -f $repo)
        $result.ExitCode | Should -Not -Be 0
        ($result.Stdout + $result.Stderr) | Should -Not -BeNullOrEmpty
        Test-Path -LiteralPath (Join-Path $env:COPILOT_HOME 'tag\gates.json') | Should -BeFalse
    }

    It 'does not overwrite a malformed config' {
        $repo = New-Workspace -NoGit
        $directory = Join-Path $env:COPILOT_HOME 'tag'
        $null = New-Item -ItemType Directory -Path $directory -Force
        Set-Content -LiteralPath (Join-Path $directory 'gates.json') -Value '{ broken'
        (Invoke-Cli "enable -Command 'exit 0' -Root '$repo'").ExitCode | Should -Not -Be 0
        Get-Content -LiteralPath (Join-Path $directory 'gates.json') | Should -BeExactly '{ broken'
    }
}
}
