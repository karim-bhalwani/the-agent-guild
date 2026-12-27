BeforeAll {
    . (Join-Path $PSScriptRoot '..\HookTestHelpers.ps1')
    $script:RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path
    $script:TestRoot = [System.IO.Path]::GetFullPath($TestDrive)
    . (Join-Path $script:RepoRoot 'hooks\the-agent-guild-observe\observe.ps1')
    . (Join-Path $script:RepoRoot 'hooks\the-agent-guild-evolve\evolve.ps1')

    function Invoke-EvolveCli {
        param([string]$Arguments, [string]$Observe, [string]$WorkingDirectory = $script:TestRoot, [string]$Script = 'the-agent-guild-evolve\tag-evolve.ps1')
        $cli = Join-Path $script:Profile "hooks\$Script"
        Invoke-TestHook -Mode '-Command' -Target "& '$cli' $Arguments; exit `$LASTEXITCODE" -WorkingDirectory $WorkingDirectory `
            -Environment @{ COPILOT_HOME = $script:Profile; TAG_OBSERVE = $(if ($Observe) { $Observe }) } -TimeoutSeconds 30
    }

    function Invoke-EvolveOk {
        param([string]$Arguments, [string]$Observe, [string]$WorkingDirectory = $script:TestRoot)
        $result = Invoke-EvolveCli @PSBoundParameters
        $result.ExitCode | Should -Be 0 -Because ($result.Stdout + $result.Stderr)
        $result.Stdout
    }

    function Write-EvolveFile {
        param([string]$Name, [string]$Value = 'x')
        $null = [System.IO.Directory]::CreateDirectory($script:Root)
        [System.IO.File]::WriteAllText((Join-Path $script:Root $Name), $Value)
    }
}

Describe 'TAG Evolve commands' {
    BeforeEach {
        $script:Profile = Join-Path $script:TestRoot ([guid]::NewGuid().ToString('N'))
        $null = New-Item -ItemType Directory -Path (Join-Path $script:Profile 'hooks') -Force
        foreach ($category in 'the-agent-guild-observe', 'the-agent-guild-evolve') {
            Copy-Item -LiteralPath (Join-Path $script:RepoRoot "hooks\$category") -Destination (Join-Path $script:Profile 'hooks') -Recurse
        }
        $script:Root = Join-Path $script:Profile 'tag\evolve'
        $script:Registration = Join-Path $script:Profile 'hooks\the-agent-guild-evolve.json'
        $script:SavedHome = $env:COPILOT_HOME
        $env:COPILOT_HOME = $script:Profile
    }

    AfterEach { $env:COPILOT_HOME = $script:SavedHome }

    It 'AC-EVO-1 is off at first, and reading commands write nothing' {
        Invoke-EvolveOk 'status' | Should -Match 'Evolve: off; turn it on with enable'
        Invoke-EvolveOk 'project list' | Should -Match 'No named projects'
        Test-Path -LiteralPath $script:Root | Should -BeFalse
        Test-Path -LiteralPath $script:Registration | Should -BeFalse
    }

    It 'AC-EVO-2 turns on and off, keeps the first start time, and keeps records' {
        $text = Invoke-EvolveOk 'enable'
        $text | Should -Match 'TAG Evolve is on'
        $text | Should -Match 'project add -Name'
        $first = [System.IO.File]::ReadAllText((Join-Path $script:Root 'enabled'))
        [datetime]::Parse($first, [cultureinfo]::InvariantCulture, 'RoundtripKind').Kind | Should -Be 'Utc'
        Get-FileHash $script:Registration | ForEach-Object Hash |
            Should -Be (Get-FileHash (Join-Path $script:RepoRoot 'hooks\the-agent-guild-evolve\evolve-registration.json.template')).Hash
        $null = Invoke-EvolveOk 'enable'
        [System.IO.File]::ReadAllText((Join-Path $script:Root 'enabled')) | Should -BeExactly $first
        Invoke-EvolveOk 'status' | Should -Match 'Evolve: on since \d{4}-\d\d-\d\d \d\d:\d\d UTC'

        Write-EvolveFile 'evolve-20261220.jsonl'
        $null = Invoke-EvolveOk 'disable'
        $null = Invoke-EvolveOk 'disable'
        Test-Path -LiteralPath $script:Registration | Should -BeFalse
        @(Get-ChildItem -LiteralPath $script:Root).Name | Should -Be 'evolve-20261220.jsonl'
        Invoke-EvolveOk 'status' | Should -Match 'Record files: 1; size: 1 bytes'
    }

    It 'changes nothing with -WhatIf' {
        $null = Invoke-EvolveOk 'enable -WhatIf'
        $null = Invoke-EvolveOk 'project add -Name web-app -WhatIf'
        Test-Path -LiteralPath $script:Root | Should -BeFalse
        Test-Path -LiteralPath $script:Registration | Should -BeFalse
    }

    It 'AC-EVO-16 says paused while Observe is off' {
        $null = Invoke-EvolveOk 'enable'
        Invoke-EvolveOk 'status' -Observe 'off' | Should -Match 'Evolve: paused'
        $null = Invoke-EvolveCli 'disable' -Script 'the-agent-guild-observe\tag-observe.ps1'
        Invoke-EvolveOk 'status' | Should -Match 'Evolve: paused'
        Invoke-EvolveOk 'enable' | Should -Match 'Nothing is recorded yet'
    }

    It 'says when the hook is missing' {
        $null = Invoke-EvolveOk 'enable'
        Remove-Item -LiteralPath $script:Registration
        Invoke-EvolveOk 'status' | Should -Match 'not registered; run enable again'
    }

    It 'adds, renames, lists, and removes project names' {
        $app = Join-Path $script:Profile 'work\app'
        $copy = Join-Path $script:Profile 'work\app2'
        $null = New-Item -ItemType Directory -Path $app, $copy -Force
        Invoke-EvolveOk 'project add -Name web-app' -WorkingDirectory $app | Should -Match 'now say web-app'
        $null = Invoke-EvolveOk "project add -Name web-app -Root '$copy\'"
        $list = Invoke-EvolveOk 'project list'
        $list | Should -Match 'web-app: 2 folders'
        $list.Contains($app) | Should -BeFalse
        $null = Invoke-EvolveOk "project add -Name other -Root '$($copy.ToUpperInvariant())'"
        Invoke-EvolveOk 'project' | Should -Match '(?s)other: 1 folder\r?\n.*web-app: 1 folder\r?\n'
        $null = Invoke-EvolveOk 'project remove -Name other'
        Invoke-EvolveOk 'project' | Should -Not -Match 'other'
        $null = Invoke-EvolveOk 'project remove -Name web-app'
        Invoke-EvolveOk 'project' | Should -Match 'No named projects'
        $missing = Invoke-EvolveCli 'project remove -Name web-app'
        $missing.ExitCode | Should -Be 1
        $missing.Stderr | Should -Match 'There is no project named web-app'
    }

    It 'AC-EVO-13 refuses the name "<Name>"' -ForEach @(
        @{ Name = 'Web' }, @{ Name = 'web app' }, @{ Name = 'web_app' }, @{ Name = "w$([char]0xe9)b" }, @{ Name = 'a' * 33 }, @{ Name = '' }, @{ Name = '../x' }
    ) {
        $result = Invoke-EvolveCli "project add -Name '$Name'"
        $result.ExitCode | Should -Be 1
        $result.Stderr | Should -Match 'lower-case letters'
        Test-Path -LiteralPath $script:Root | Should -BeFalse
    }

    It 'refuses a folder that does not exist' {
        (Invoke-EvolveCli 'project add -Name web-app -Root no-such-folder').Stderr | Should -Match 'does not exist'
        Test-Path -LiteralPath $script:Root | Should -BeFalse
    }

    It 'AC-EVO-13 does not overwrite an unreadable projects.json: <Text>' -ForEach @(
        @{ Text = '{ broken' }, @{ Text = '{"version":2,"projects":[]}' }, @{ Text = '{"version":1,"projects":[{"root":"work","name":"a"}]}' }
        @{ Text = '{"version":1,"projects":[{"root":"C:\\work","name":"<b>"}]}' }
    ) {
        Write-EvolveFile 'projects.json' $Text
        foreach ($arguments in 'project add -Name web-app', 'project remove -Name web-app', 'project list') {
            $result = Invoke-EvolveCli $arguments
            $result.ExitCode | Should -Be 1
            $result.Stderr | Should -Match 'nothing was changed'
        }
        Invoke-EvolveOk 'status' | Should -Match 'projects.json is not valid'
        [System.IO.File]::ReadAllText((Join-Path $script:Root 'projects.json')) | Should -BeExactly $Text
        Get-TagEvolveProjectName -Directory 'C:\work' | Should -BeExactly 'unnamed'
    }

    It 'AC-EVO-12 gives <Expected> for <Directory>' -ForEach @(
        @{ Directory = 'C:\work\app'; Expected = 'web-app' }
        @{ Directory = 'c:\WORK\App\src\deep'; Expected = 'web-app' }
        @{ Directory = 'C:\work\app\'; Expected = 'web-app' }
        @{ Directory = 'C:/work/app/src'; Expected = 'web-app' }
        @{ Directory = 'C:\work\app\tools\x'; Expected = 'tools' }
        @{ Directory = 'C:\work\app2'; Expected = 'unnamed' }
        @{ Directory = 'C:\work\app\..\other'; Expected = 'unnamed' }
        @{ Directory = 'C:\work'; Expected = 'unnamed' }
        @{ Directory = 'D:\any\folder'; Expected = 'whole-drive' }
        @{ Directory = 'app'; Expected = 'unnamed' }
        @{ Directory = ''; Expected = 'unnamed' }
    ) {
        Write-EvolveFile 'projects.json' ('{"version":1,"projects":[{"root":"C:\\work\\app\\tools","name":"tools"},' +
            '{"root":"C:\\work\\app","name":"web-app"},{"root":"D:\\","name":"whole-drive"}]}')
        Get-TagEvolveProjectName -Directory $Directory | Should -BeExactly $Expected
    }

    It 'AC-EVO-19 clear deletes only record files, and asks first' {
        $null = Invoke-EvolveOk 'enable'
        Write-EvolveFile 'evolve-20261219.jsonl'
        Write-EvolveFile 'evolve-20261220.jsonl'
        foreach ($name in 'projects.json', 'decisions.json', 'notes.jsonl') { Write-EvolveFile $name '{"version":1,"projects":[]}' }
        $before = @(Get-ChildItem -LiteralPath $script:Root).Name
        $null = Invoke-EvolveOk 'clear -WhatIf'
        @(Get-ChildItem -LiteralPath $script:Root).Name | Should -Be $before
        # Without an answer nothing is deleted.
        $null = Invoke-EvolveCli 'clear'
        @(Get-ChildItem -LiteralPath $script:Root).Name | Should -Be $before
        Invoke-EvolveOk 'clear -Confirm:$false' | Should -Match 'Deleted 2 record files'
        @(Get-ChildItem -LiteralPath $script:Root).Name | Should -Be @('decisions.json', 'enabled', 'notes.jsonl', 'projects.json')
        Invoke-EvolveOk 'clear' | Should -Match 'There are no Evolve records'
    }

    It 'does not count its registration as a file that is not from TAG' {
        $installed = Join-Path $script:TestRoot 'installed'
        $install = Invoke-TestHook -Mode '-File' -Target (Join-Path $script:RepoRoot 'install.ps1') -TimeoutSeconds 60 `
            -WorkingDirectory $script:TestRoot -Environment @{ INSTALL_TARGET_ROOT = $installed; COPILOT_HOME = $installed }
        $install.ExitCode | Should -Be 0 -Because ($install.Stdout + $install.Stderr)
        $script:Profile = $installed
        Test-Path -LiteralPath (Join-Path $installed 'tag\evolve') | Should -BeFalse
        $null = Invoke-EvolveOk 'enable'
        (Invoke-EvolveCli 'report' -Script 'the-agent-guild-observe\tag-observe.ps1').Stdout | Should -Match 'Files not from TAG: 0'
    }
}

Describe 'TAG Evolve source' {
    It 'AC-EVO-18 <Name> uses no regular expressions' -ForEach @(
        Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot '..\..\..\hooks\the-agent-guild-evolve') -Filter '*.ps1' | ForEach-Object { @{ Name = $_.Name; Path = $_.FullName } }
    ) {
        $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$null, [ref]$errors)
        @($errors).Count | Should -Be 0
        $found = $ast.FindAll({
                param($node)
                switch ($node.GetType().Name) {
                    'BinaryExpressionAst' {
                        $operator = $node.Operator.ToString()
                        $operator.EndsWith('match') -or $operator.EndsWith('replace') -or $operator.EndsWith('split')
                    }
                    'UnaryExpressionAst' { $node.TokenKind.ToString().EndsWith('split') }
                    'SwitchStatementAst' { $node.Flags.HasFlag([System.Management.Automation.Language.SwitchFlags]::Regex) }
                    'CommandAst' { $node.GetCommandName() -in 'Select-String', 'sls' }
                    'TypeExpressionAst' { $node.TypeName.FullName -in 'regex', 'System.Text.RegularExpressions.Regex' }
                    'ConvertExpressionAst' { $node.Type.TypeName.FullName -in 'regex', 'System.Text.RegularExpressions.Regex' }
                    'CommandParameterAst' { $node.ParameterName -in 'match', 'cmatch', 'imatch', 'notmatch', 'Pattern' }
                    default { $false }
                }
            }, $true)
        @($found | ForEach-Object { $_.Extent.Text }) | Should -BeNullOrEmpty
    }
}
