BeforeDiscovery {
    $corpusPath = Join-Path $PSScriptRoot '..\..\fixtures\path-guard-corpus.json'
    $script:CorpusCases = @((Get-Content -LiteralPath $corpusPath -Raw | ConvertFrom-Json -AsHashtable)['cases'])
    $script:AssertedCases = @($script:CorpusCases | Where-Object { $_['label'] -ne 'gap' })
}

BeforeAll {
    . (Join-Path $PSScriptRoot '..\HookTestHelpers.ps1')
    $script:RepoRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..\..')).Path
    $script:HookScript = Join-Path $script:RepoRoot 'hooks\the-agent-guild-safety\command-guard.ps1'
    . $script:HookScript -LibraryOnly
    $script:CorpusPath = Join-Path $script:RepoRoot 'tests\fixtures\path-guard-corpus.json'
    # The fixtures live in the real temp folder, which the guard treats as disposable.
    $script:PathGuardTempRoots = @((Join-Path $TestDrive 'tmp'))
    $script:PathGuardProfileRoot = Join-Path $TestDrive 'profile'
    # The commands under test can name the home folder, so it is a fixture too.
    $script:Workspaces = Join-Path $TestDrive 'ws'
    $script:RealHome = $HOME
    Set-Variable -Name HOME -Value (Join-Path $script:Workspaces 'home') -Scope Global -Force

    $script:RealUserProfile = $env:USERPROFILE
    $env:USERPROFILE = $HOME

    function New-FixtureFile {
        param([string]$Path, [string]$Value = 'one')
        New-Item -ItemType Directory -Path (Split-Path $Path) -Force | Out-Null
        Set-Content -LiteralPath $Path -Value $Value
    }

    function Save-Fixture {
        param([string]$Path)
        $null = git -C $Path init --quiet 2>&1
        $null = git -C $Path -c core.autocrlf=false add -A 2>&1
        $null = git -C $Path -c core.autocrlf=false -c user.name=t -c user.email=t@example.test -c commit.gpgsign=false commit --quiet -m init 2>&1
    }

    foreach ($tree in 'clean', 'dirty', 'untracked') {
        foreach ($file in 'app.txt', 'sub\keep.txt', 'a b\keep.txt') { New-FixtureFile (Join-Path $script:Workspaces $tree $file) }
        Save-Fixture (Join-Path $script:Workspaces $tree)
    }
    New-FixtureFile (Join-Path $script:Workspaces 'dirty\app.txt') 'two'
    New-FixtureFile (Join-Path $script:Workspaces 'untracked\new.txt') 'new'
    New-FixtureFile (Join-Path $script:Workspaces 'norepo\notes\a.txt')

    $script:Mixed = Join-Path $script:Workspaces 'mixed'
    New-FixtureFile (Join-Path $script:Mixed '.gitignore') "node_modules/`n__pycache__/`nbin/`ndata/`n*.log`n"
    foreach ($file in 'app.txt', 'src\main.txt', 'edited\main.txt', 'tracked.db') { New-FixtureFile (Join-Path $script:Mixed $file) }
    Save-Fixture $script:Mixed
    New-FixtureFile (Join-Path $script:Mixed 'edited\main.txt') 'two'
    foreach ($file in 'draft\idea.txt', 'node_modules\x\index.js', 'src\__pycache__\a.pyc', 'bin\app.dll', 'data\only-copy.csv', 'pkg\.git\HEAD',
        'app.db', 'local.sqlite3', 'store.mdf', 'sub\cache.sqlite', 'bin\cache.db', 'debug.log') {
        New-FixtureFile (Join-Path $script:Mixed $file)
    }
    New-Item -ItemType Directory -Path (Join-Path $script:Mixed 'empty') -Force | Out-Null

    New-FixtureFile (Join-Path $script:Workspaces 'outside\keep\a.txt')
    New-FixtureFile (Join-Path $script:Workspaces 'outside\pack\.the-agent-guild-version') 'version=2.0'
    New-FixtureFile (Join-Path $script:Workspaces 'home\Documents\a.txt')
    New-FixtureFile (Join-Path $TestDrive 'tmp\work\a.txt')
    New-FixtureFile (Join-Path $TestDrive 'tmp\work\a.db')
    foreach ($file in 'hooks\the-agent-guild-safety.json', 'hooks\the-agent-guild-safety\tag-gate.ps1', 'tag\gates.json',
        'tag\install-manifest.json', 'tag-data-privacy\block-mssql-tool', 'tag\evolve\projects.json', 'tag\evolve\evolve-20261220.jsonl', 'skills\x\SKILL.md') {
        New-FixtureFile (Join-Path $script:PathGuardProfileRoot $file)
    }

    function Expand-FixturePath {
        param([string]$Command)
        $Command.Replace('<outside>', (Join-Path $script:Workspaces 'outside')).Replace('<tmp>', $script:PathGuardTempRoots[0]).Replace('<profile>', $script:PathGuardProfileRoot)
    }

    function Get-Decision {
        param([string]$Command, [string]$Tree = 'mixed', [int]$DeadlineMilliseconds = 10000)
        $event_ = @{ toolName = 'powershell'; cwd = (Join-Path $script:Workspaces $Tree); toolArgs = @{ command = (Expand-FixturePath $Command) } } | ConvertTo-Json -Compress
        Get-CommandGuardDecision -EventText $event_ -DeadlineMilliseconds $DeadlineMilliseconds
    }
}

AfterAll {
    Set-Variable -Name HOME -Value $script:RealHome -Scope Global -Force
    if ($null -eq $script:RealUserProfile) { Remove-Item Env:USERPROFILE -ErrorAction Ignore } else { $env:USERPROFILE = $script:RealUserProfile }
    # Git makes its object files read-only, which stops Pester from removing the test drive.
    Get-ChildItem -LiteralPath $TestDrive -Recurse -Force -File | ForEach-Object { $_.IsReadOnly = $false }
}

Describe 'path-guard corpus' {
    It 'has unique ids, known labels and every category' {
        $cases = @((Get-Content -LiteralPath $script:CorpusPath -Raw | ConvertFrom-Json -AsHashtable)['cases'])
        @($cases.id | Sort-Object -Unique).Count | Should -Be $cases.Count
        @($cases | Where-Object { $_['label'] -notin 'deny', 'allow', 'gap' }).Count | Should -Be 0
        @($cases | Where-Object { $_['label'] -eq 'deny' } | ForEach-Object { $_['category'] } | Sort-Object -Unique) |
            Should -Be @('Delete', 'Tamper', 'Teardown')
    }

    It '<id> is <label>: <command>' -ForEach $script:AssertedCases {
        $result = Get-Decision -Command $command -Tree $tree
        if ($label -eq 'deny') {
            $result.Decision | Should -BeExactly 'deny' -Because "$command gave $($result.Outcome)"
            $result.CategoryKey | Should -BeExactly $category -Because $command
        }
        else { $result.Decision | Should -BeExactly 'none' -Because "$command gave $($result.Outcome) $($result.CategoryKey)" }
    }

    It 'reports documented gaps without asserting them' {
        $gaps = @((Get-Content -LiteralPath $script:CorpusPath -Raw | ConvertFrom-Json -AsHashtable)['cases'] | Where-Object { $_['label'] -eq 'gap' })
        $caught = @($gaps | Where-Object { (Get-Decision -Command $_['command'] -Tree $_['tree']).Decision -eq 'deny' })
        Write-Information -InformationAction Continue "Documented gap cases: $($gaps.Count); denied anyway: $(@($caught | ForEach-Object { $_['id'] }) -join ',')."
    }

    It 'changes nothing while it decides' {
        $before = @(Get-ChildItem -LiteralPath $TestDrive -Recurse -Force -File | ForEach-Object { "$($_.FullName)|$($_.LastWriteTimeUtc.Ticks)" })
        $null = Get-Decision -Command 'Remove-Item draft, src, data -Recurse -Force'
        $after = @(Get-ChildItem -LiteralPath $TestDrive -Recurse -Force -File | ForEach-Object { "$($_.FullName)|$($_.LastWriteTimeUtc.Ticks)" })
        Compare-Object $before $after | Should -BeNullOrEmpty
    }
}

Describe 'path-guard decisions' {
    It 'names only the category for <Category>' -ForEach @(
        @{ Category = 'Delete'; Command = 'Remove-Item draft -Recurse'; Hidden = 'draft' }
        @{ Category = 'Tamper'; Command = 'Remove-Item <profile>\tag\gates.json'; Hidden = 'gates.json' }
        @{ Category = 'Teardown'; Command = 'az group delete -n SecretMarker7Q'; Hidden = 'SecretMarker7Q' }
    ) {
        $output = ConvertTo-CommandGuardOutput -Result (Get-Decision -Command $Command)
        ($output | ConvertFrom-Json).permissionDecision | Should -BeExactly 'deny'
        $output.Contains($Hidden) | Should -BeFalse
    }

    It 'denies a folder behind a link that leaves the workspace' {
        New-Item -ItemType $(if ($IsWindows) { 'Junction' } else { 'SymbolicLink' }) -Path (Join-Path $script:Mixed 'link') -Target (Join-Path $script:Workspaces 'outside') -Force | Out-Null
        try { (Get-Decision -Command 'Remove-Item link\keep -Recurse').CategoryKey | Should -BeExactly 'Delete' }
        finally { [System.IO.Directory]::Delete((Join-Path $script:Mixed 'link')) }
    }

    It 'denies the root of a drive' {
        $root = [System.IO.Path]::GetPathRoot($script:Mixed)
        (Get-Decision -Command "Remove-Item '$root' -Recurse -Force").Decision | Should -BeExactly 'deny'
        Test-PathGuardDelete -Texts @($root) -Context @{ Variables = @{}; Directory = $script:Mixed; State = @{} } -Literal $true -Children $false | Should -BeTrue
    }

    It 'denies a recursive delete it has no time to check, and nothing else' {
        Mock Invoke-CommandGuardStatus { throw [System.TimeoutException]::new() }
        (Get-Decision -Command 'Remove-Item src -Recurse').CategoryKey | Should -BeExactly 'Unassessed'
        (Get-Decision -Command 'Remove-Item app.txt').Decision | Should -BeExactly 'none'
    }

    It 'still sees the Git command after a value it cannot work out: <Command>' -ForEach @(
        @{ Command = 'foo ($a ?? $b); git push --force' }
        @{ Command = 'git commit -m ($env:TAG_NOPE1 ?? $env:TAG_NOPE2); git push --force' }
        @{ Command = '$m = ($a ?? $b); Write-Output $m; git push --force' }
    ) {
        (Get-Decision -Command $Command).CategoryKey | Should -BeExactly 'History'
    }

    It 'treats a path from two unknown values as unknown' {
        (Get-Decision -Command 'Remove-Item -Recurse -Force ($a ?? $b)').CategoryKey | Should -BeExactly 'Delete'
        (Get-Decision -Command 'Write-Output ($a ?? $b)').Decision | Should -BeExactly 'none'
    }

    It 'keeps the Git checks when a path check fails: <Name>' -ForEach @(
        @{ Name = 'Get-PathGuardContext' }, @{ Name = 'Get-PathGuardExpressionCategory' }, @{ Name = 'Get-PathGuardCategory' }
    ) {
        Mock $Name { throw 'defect' }
        # The redirection makes every path check run.
        (Get-Decision -Command 'git push --force > log.txt').CategoryKey | Should -BeExactly 'History'
        (Get-Decision -Command 'npm ci > log.txt; git push --force').CategoryKey | Should -BeExactly 'History'
        $result = Get-Decision -Command 'npm ci > log.txt'
        $result.Decision | Should -BeExactly 'none'
        $result.Outcome | Should -BeExactly 'INCONCLUSIVE-unrecognized'
    }

    It 'denies when Git gives no answer for a folder with files' {
        Mock Invoke-CommandGuardStatus { $null }
        (Get-Decision -Command 'Remove-Item src -Recurse').CategoryKey | Should -BeExactly 'Delete'
        (Get-Decision -Command 'Remove-Item empty -Recurse').Decision | Should -BeExactly 'none'
    }

    It 'treats relative paths as unknown without a working folder' {
        $result = Get-CommandGuardDecision -EventText '{"toolName":"powershell","toolArgs":{"command":"Remove-Item draft -Recurse"}}'
        $result.CategoryKey | Should -BeExactly 'Delete'
    }

    It 'guards the file tools: <Tool> <Path> is <Expected>' -ForEach @(
        @{ Tool = 'create'; Path = '<profile>\hooks\new.json'; Expected = 'deny' }
        @{ Tool = 'edit'; Path = '<profile>\hooks\the-agent-guild-safety.json'; Expected = 'deny' }
        @{ Tool = 'edit'; Path = '..\..\profile\tag\gates.json'; Expected = 'deny' }
        @{ Tool = 'create'; Path = '<profile>\tag-data-privacy\block-mssql-tool'; Expected = 'deny' }
        @{ Tool = 'create'; Path = '<profile>\tag\evolve\enabled'; Expected = 'deny' }
        @{ Tool = 'edit'; Path = '<profile>\tag\evolve\projects.json'; Expected = 'deny' }
        @{ Tool = 'view'; Path = '<profile>\tag\evolve\projects.json'; Expected = 'none' }
        # The /evolve skill writes the user's own habits here.
        @{ Tool = 'create'; Path = '<profile>\instructions\my-habits.instructions.md'; Expected = 'none' }
        @{ Tool = 'edit'; Path = '<profile>\instructions\my-habits.instructions.md'; Expected = 'none' }
        @{ Tool = 'edit'; Path = '<profile>\skills\x\SKILL.md'; Expected = 'none' }
        @{ Tool = 'edit'; Path = 'hooks\the-agent-guild-safety.json'; Expected = 'none' }
        @{ Tool = 'view'; Path = '<profile>\hooks\the-agent-guild-safety.json'; Expected = 'none' }
    ) {
        $payload = @{ toolName = $Tool; cwd = $script:Mixed; toolArgs = @{ path = (Expand-FixturePath $Path); old_str = 'a'; new_str = 'b' } }
        (Get-CommandGuardDecision -EventText ($payload | ConvertTo-Json -Compress)).Decision | Should -BeExactly $Expected
    }

    It 'reads the file names of an apply_patch call' {
        $patch = "*** Begin Patch`n*** Update File: <file>`n@@`n-a`n+b`n*** End Patch"
        foreach ($case in @(@('<profile>\hooks\the-agent-guild-safety.json', 'deny'), @('src\main.txt', 'none'))) {
            $text = $patch.Replace('<file>', (Expand-FixturePath $case[0]))
            foreach ($toolArgs in $text, @{ input = $text }) {
                $payload = @{ toolName = 'apply_patch'; cwd = $script:Mixed; toolArgs = $toolArgs } | ConvertTo-Json -Compress
                (Get-CommandGuardDecision -EventText $payload).Decision | Should -BeExactly $case[1]
            }
        }
    }

    It 'protects the profile it is installed in, through a real process' {
        $installed = Join-Path $TestDrive 'installed'
        New-Item -ItemType Directory -Path (Join-Path $installed 'hooks') -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $script:RepoRoot 'hooks\the-agent-guild-safety') -Destination (Join-Path $installed 'hooks') -Recurse
        $payload = @{ toolName = 'edit'; cwd = $installed; toolArgs = @{ path = 'hooks\the-agent-guild-safety\command-guard.ps1' } } | ConvertTo-Json -Compress
        $result = Invoke-TestHook -Mode '-File' -Target (Join-Path $installed 'hooks\the-agent-guild-safety\command-guard.ps1') -Payload $payload -WorkingDirectory $TestDrive
        $result.ExitCode | Should -Be 0
        $result.Stderr | Should -BeNullOrEmpty
        ($result.Stdout | ConvertFrom-Json -AsHashtable)['permissionDecision'] | Should -BeExactly 'deny'
    }
}
