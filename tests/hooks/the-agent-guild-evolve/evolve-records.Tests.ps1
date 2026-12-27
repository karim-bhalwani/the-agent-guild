BeforeAll {
    . (Join-Path $PSScriptRoot '..\HookTestHelpers.ps1')
    $script:RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path
    $script:TestRoot = [System.IO.Path]::GetFullPath($TestDrive)
    $script:Marker = 'private-marker-7c2d'
    . (Join-Path $script:RepoRoot 'hooks\the-agent-guild-observe\observe.ps1')
    . (Join-Path $script:RepoRoot 'hooks\the-agent-guild-evolve\evolve.ps1')
    $script:Saved = @{ Home = $env:COPILOT_HOME; Observe = $env:TAG_OBSERVE }
    $env:TAG_OBSERVE = ''

    $script:Work = Join-Path $script:TestRoot "work\$script:Marker"
    $null = New-Item -ItemType Directory -Path $script:Work -Force
    [System.IO.File]::WriteAllText((Join-Path $script:Work 'there.txt'), 'one')

    function Get-EvolveLine {
        foreach ($file in Get-ChildItem -LiteralPath $script:Root -Filter 'evolve-*.jsonl' -File -ErrorAction Ignore) { [System.IO.File]::ReadAllLines($file.FullName) }
    }

    function Get-EvolveCode { @(Get-EvolveLine | ForEach-Object { ($_ | ConvertFrom-Json).code }) }

    function Get-FailureText {
        param([string]$Tool, [object]$Arguments, [object]$ErrorText = $script:Marker)
        @{ sessionId = $script:Marker; timestamp = 1; cwd = $script:Work; toolName = $Tool; toolArgs = $Arguments; error = $ErrorText } | ConvertTo-Json -Depth 5 -Compress
    }

    function Initialize-EvolveProfile {
        param([switch]$Copy, [switch]$Off)
        $script:Profile = Join-Path $script:TestRoot ([guid]::NewGuid().ToString('N'))
        $script:Root = Join-Path $script:Profile 'tag\evolve'
        $null = New-Item -ItemType Directory -Path $(if ($Off) { $script:Profile } else { $script:Root }) -Force
        if (-not $Off) { [System.IO.File]::WriteAllText((Join-Path $script:Root 'enabled'), '2026-12-01T00:00:00Z') }
        if ($Copy) { Copy-Item -LiteralPath (Join-Path $script:RepoRoot 'hooks') -Destination $script:Profile -Recurse }
        $env:COPILOT_HOME = $script:Profile
    }

    function Invoke-ProfileHook {
        param([string]$Script, [string]$Payload, [hashtable]$Environment = @{})
        $values = @{ COPILOT_HOME = $script:Profile; TAG_OBSERVE = $null } + $Environment
        Invoke-TestHook -Mode '-File' -Target (Join-Path $script:Profile "hooks\$Script") -Payload $Payload -WorkingDirectory $script:TestRoot -Environment $values -TimeoutSeconds 30
    }

    function Get-EditText {
        param([string]$File)
        @{ sessionId = 's1'; timestamp = 1; cwd = $script:Work; toolName = 'edit'; toolArgs = @{ path = $File }; toolResult = @{ resultType = 'success' } } | ConvertTo-Json -Depth 4 -Compress
    }
}

AfterAll {
    $env:COPILOT_HOME = $script:Saved.Home
    $env:TAG_OBSERVE = $script:Saved.Observe
}

Describe 'TAG Evolve records of failed tool calls' {
    BeforeEach { Initialize-EvolveProfile }

    It 'AC-EVO-4 <Tool> with <Case> gives <Code>' -ForEach @(
        @{ Tool = 'view'; Case = 'a missing folder'; File = 'no\x.txt'; Code = 'view/parent-missing' }
        @{ Tool = 'edit'; Case = 'a missing folder'; File = 'no\x.txt'; Code = 'edit/parent-missing' }
        @{ Tool = 'create'; Case = 'a missing folder'; File = 'no\x.txt'; Code = 'create/parent-missing' }
        @{ Tool = 'view'; Case = 'a missing file'; File = 'x.txt'; Code = 'view/file-missing' }
        @{ Tool = 'edit'; Case = 'a missing file'; File = 'x.txt'; Code = 'edit/file-missing' }
        @{ Tool = 'create'; Case = 'a free name'; File = 'x.txt'; Code = 'create/other' }
        @{ Tool = 'view'; Case = 'a range'; File = 'there.txt'; Code = 'view/range-on-existing-file' }
        @{ Tool = 'view'; Case = 'an existing file'; File = 'there.txt'; Code = 'view/file-present' }
        @{ Tool = 'view'; Case = 'an existing folder'; File = '.'; Code = 'view/file-present' }
        @{ Tool = 'edit'; Case = 'an existing file'; File = 'there.txt'; Code = 'edit/file-present' }
        @{ Tool = 'create'; Case = 'an existing file'; File = 'there.txt'; Code = 'create/file-present' }
        @{ Tool = 'apply_patch'; Case = 'any arguments'; File = 'there.txt'; Code = 'apply_patch/failed' }
        @{ Tool = 'powershell'; Case = 'any arguments'; File = 'there.txt'; Code = 'powershell/failed' }
        @{ Tool = 'skill'; Case = 'any arguments'; File = 'there.txt'; Code = 'skill/failed' }
        @{ Tool = 'tag-data-privacy-check_query'; Case = 'any arguments'; File = 'there.txt'; Code = 'mcp/failed' }
        @{ Tool = 'private-marker-7c2d'; Case = 'any arguments'; File = 'there.txt'; Code = 'other/failed' }
        @{ Tool = 'VIEW'; Case = 'another case'; File = 'there.txt'; Code = 'other/failed' }
    ) {
        $arguments = @{ path = (Join-Path $script:Work $File); note = $script:Marker }
        if ($Case -eq 'a range') { $arguments['view_range'] = @(900, 950) }
        Add-TagEvolveFailure -EventText (Get-FailureText $Tool $arguments)
        # Copilot CLI sends the arguments as JSON text.
        Add-TagEvolveFailure -EventText (Get-FailureText $Tool ($arguments | ConvertTo-Json -Compress))
        $lines = @(Get-EvolveLine)
        $lines.Count | Should -Be 2
        foreach ($line in $lines) {
            $line | Should -Match ('^\{"v":1,"ts":"\d{4}-\d\d-\d\dT[\d:.]+Z","tag":"[\w.]+","source":"tool","code":"' + $Code + '","project":"unnamed"\}$')
        }
    }

    It 'AC-EVO-5 gives the same code for any error text' {
        foreach ($text in 'File already exists', 'Path does not exist', '', $null, @{ message = 'parent directory' }) {
            Add-TagEvolveFailure -EventText (Get-FailureText 'view' @{ path = (Join-Path $script:Work 'x.txt') } $text)
        }
        $codes = Get-EvolveCode
        $codes.Count | Should -Be 5
        $codes | Select-Object -Unique | Should -Be 'view/file-missing'
    }

    It 'AC-EVO-7 does not look at the path <Path>' -ForEach @(
        @{ Path = 'there.txt' }, @{ Path = '\\server\share\x.txt' }, @{ Path = '//server/share/x.txt' }, @{ Path = '\\?\C:\Windows\win.ini' }
        @{ Path = '\Windows\win.ini' }, @{ Path = 'C:win.ini' }, @{ Path = 'C:\Windows\win.ini:stream' }, @{ Path = '1:\x.txt' }
        @{ Path = 'C:\' + ('a' * 1100) }, @{ Path = '' }, @{ Path = 5 }, @{ Path = $null }, @{ Path = @('C:\Windows') }
    ) {
        foreach ($tool in 'view', 'edit', 'create') { Get-TagEvolveToolCode -Tool $tool -Arguments @{ path = $Path } | Should -BeExactly "$tool/other" }
    }

    It 'AC-EVO-7 does not look at a path with a NUL character' {
        # Not a -ForEach row: the character would be in the test name, and the XML test report cannot hold it.
        foreach ($tool in 'view', 'edit', 'create') { Get-TagEvolveToolCode -Tool $tool -Arguments @{ path = "C:\a`0b" } | Should -BeExactly "$tool/other" }
    }

    It 'AC-EVO-7 accepts missing and malformed arguments' {
        foreach ($arguments in $null, 'text', '{', '[]', 5) { Get-TagEvolveToolCode -Tool 'view' -Arguments $arguments | Should -BeExactly 'view/other' }
    }

    It 'AC-EVO-6 writes no private text, and uses the name the user chose' {
        [System.IO.File]::WriteAllText((Join-Path $script:Root 'projects.json'), (@{ version = 1; projects = @(@{ root = $script:Work; name = 'web-app' }) } | ConvertTo-Json -Depth 3))
        foreach ($tool in 'view', 'edit', 'create', 'powershell', 'apply_patch', $script:Marker, "tag-data-privacy-$script:Marker") {
            Add-TagEvolveFailure -EventText (Get-FailureText $tool @{ path = (Join-Path $script:Work "$script:Marker.txt"); command = $script:Marker })
        }
        Add-TagEvolveRecord -Source 'tool' -Code "view/$script:Marker", $script:Marker -Directory $script:Work
        Add-TagEvolveRecord -Source $script:Marker -Code 'view/other' -Directory $script:Work
        $lines = @(Get-EvolveLine)
        $lines.Count | Should -Be 7
        $lines -join '' | Should -Not -Match $script:Marker
        @($lines | ForEach-Object { ($_ | ConvertFrom-Json).project } | Select-Object -Unique) | Should -Be 'web-app'
    }

    It 'AC-EVO-10 <Verb> the Ruff code "<Rule>"' -ForEach @(
        @{ Rule = 'F401'; Verb = 'accepts' }, @{ Rule = 'PLR0913'; Verb = 'accepts' }, @{ Rule = 'invalid-syntax'; Verb = 'accepts' }
        @{ Rule = 'f401'; Verb = 'refuses' }, @{ Rule = 'F'; Verb = 'refuses' }, @{ Rule = '401'; Verb = 'refuses' }, @{ Rule = 'F401A'; Verb = 'refuses' }
        @{ Rule = 'ABCDEFG1234'; Verb = 'refuses' }, @{ Rule = '../F401'; Verb = 'refuses' }, @{ Rule = "F401`n"; Verb = 'refuses' }, @{ Rule = ''; Verb = 'refuses' }
        @{ Rule = "F$([char]0x0661)"; Verb = 'refuses' }
    ) {
        Test-TagEvolveCode -Source 'check' -Code "ruff/$Rule" | Should -Be ($Verb -eq 'accepts')
    }

    It 'AC-EVO-10 reads Ruff statistics, a null code and more than 20 rules included' {
        Get-TagEvolveRuffCode -Statistics '[{"code":"F401"},{"code":null}]' | Should -Be @('ruff/F401', 'ruff/invalid-syntax')
        $many = '[' + ((100..130 | ForEach-Object { "{`"code`":`"E$_`"}" }) -join ',') + ']'
        @(Get-TagEvolveRuffCode -Statistics $many).Count | Should -Be 20
    }

    It 'AC-EVO-16 writes nothing while Evolve or Observe is off' {
        $text = Get-FailureText 'powershell' @{}
        $env:TAG_OBSERVE = 'off'
        try { Add-TagEvolveFailure -EventText $text } finally { $env:TAG_OBSERVE = '' }
        $null = New-Item -ItemType Directory -Path (Join-Path $script:Profile 'tag\observe') -Force
        [System.IO.File]::WriteAllText((Join-Path $script:Profile 'tag\observe\disabled'), '')
        Add-TagEvolveFailure -EventText $text
        [System.IO.File]::Delete((Join-Path $script:Profile 'tag\observe\disabled'))
        [System.IO.File]::Delete((Join-Path $script:Root 'enabled'))
        Add-TagEvolveFailure -EventText $text
        @(Get-EvolveLine).Count | Should -Be 0
    }

    It 'does not write through a linked folder' {
        $target = Join-Path $script:TestRoot ([guid]::NewGuid().ToString('N'))
        Move-Item -LiteralPath $script:Root -Destination $target
        $null = New-Item -ItemType Junction -Path $script:Root -Target $target
        try {
            Add-TagEvolveFailure -EventText (Get-FailureText 'powershell' @{})
            @(Get-ChildItem -LiteralPath $target).Name | Should -Be 'enabled'
        }
        finally { [System.IO.Directory]::Delete($script:Root) }
    }
}

Describe 'TAG Evolve recorder process' {
    BeforeEach { Initialize-EvolveProfile -Copy }

    It 'AC-EVO-8 prints {} and exits 0 for <Case>' -ForEach @(
        @{ Case = 'a valid event'; Expected = 1 }, @{ Case = 'malformed input'; Expected = 0 }, @{ Case = 'empty input'; Expected = 0 }
        @{ Case = 'oversized input'; Expected = 0 }, @{ Case = 'a missing library'; Expected = 0 }, @{ Case = 'a missing recorder'; Expected = 0 }
    ) {
        $payload = Get-FailureText 'powershell' @{ command = $script:Marker }
        $folder = Join-Path $script:Profile 'hooks\the-agent-guild-evolve'
        switch ($Case) {
            'malformed input' { $payload = '{ broken' }
            'empty input' { $payload = '' }
            'oversized input' { $payload = $payload.Replace('"error":"', '"error":"' + ('a' * 1100000)) }
            'a missing library' { Remove-Item -LiteralPath (Join-Path $folder 'evolve.ps1') }
            'a missing recorder' { Remove-Item -LiteralPath (Join-Path $folder 'evolve-recorder.ps1') }
        }
        # The command that the host runs.
        $config = Get-Content -LiteralPath (Join-Path $folder 'evolve-registration.json.template') -Raw | ConvertFrom-Json -AsHashtable
        $result = Invoke-TestHook -Mode '-Command' -Target $config['hooks']['postToolUseFailure'][0]['powershell'] -Payload $payload `
            -WorkingDirectory $script:TestRoot -Environment @{ COPILOT_HOME = $script:Profile; TAG_OBSERVE = $null }
        $result.ExitCode | Should -Be 0
        $result.Stdout.Trim() | Should -BeExactly '{}'
        $result.Stderr | Should -BeExactly ''
        @(Get-EvolveLine).Count | Should -Be $Expected
    }
}

Describe 'TAG Evolve codes from other hooks' {
    BeforeAll {
        $script:Advisors = 'the-agent-guild-core\file-advisors.ps1'
        # Built from parts, so that this file does not look like it holds a key.
        $files = @{
            'bad.ps1' = 'if ('; 'bad.json' = '{'; 'links.md' = '[x](missing.md) [y](gone.md)'; 'key.txt' = '-----BEGIN ' + 'PRIVATE KEY-----'
            'lint.py' = "import os`nimport sys`n"; 'broken.py' = "def f(:`n"; 'clean.md' = 'text'; 'skills\demo\SKILL.md' = 'no frontmatter'
            'skills\demo\README.md' = 'text'
        }
        foreach ($name in $files.Keys) {
            $path = Join-Path $script:Work $name
            $null = [System.IO.Directory]::CreateDirectory((Split-Path $path))
            [System.IO.File]::WriteAllText($path, $files[$name])
        }
    }

    It 'AC-EVO-9 records <Codes> for <File>' -ForEach @(
        @{ File = 'bad.ps1'; Codes = @('check/syntax') }, @{ File = 'bad.json'; Codes = @('check/syntax') }
        @{ File = 'links.md'; Codes = @('check/local-links') }, @{ File = 'key.txt'; Codes = @('check/secret') }
        @{ File = 'lint.py'; Codes = @('ruff/F401') }, @{ File = 'broken.py'; Codes = @('ruff/invalid-syntax') }
        @{ File = 'skills\demo\SKILL.md'; Codes = @('check/skill-contract') }, @{ File = 'clean.md'; Codes = @() }
    ) {
        Initialize-EvolveProfile -Copy
        $result = Invoke-ProfileHook $script:Advisors (Get-EditText $File)
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        Get-EvolveCode | Should -Be $Codes -Because $result.Stdout
    }

    It 'AC-EVO-9 records a code once when a patch changes several files' {
        Initialize-EvolveProfile -Copy
        $patch = "*** Begin Patch`n*** Update File: bad.ps1`n*** Update File: bad.json`n*** Update File: lint.py`n*** End Patch"
        $payload = @{ sessionId = 's1'; timestamp = 1; cwd = $script:Work; toolName = 'apply_patch'; toolArgs = $patch; toolResult = @{ resultType = 'success' } } | ConvertTo-Json -Compress
        $null = Invoke-ProfileHook $script:Advisors $payload
        Get-EvolveCode | Should -Be @('check/syntax', 'ruff/F401')
    }

    It 'AC-EVO-11 <Script> behaves the same with Evolve on, off, missing, or broken' -ForEach @(
        @{ Script = 'the-agent-guild-core\file-advisors.ps1'; Code = 'check/syntax' }
        @{ Script = 'the-agent-guild-core\session-start.ps1'; Code = 'session/start' }
        @{ Script = 'the-agent-guild-safety\stop-gate.ps1'; Code = 'gate/check-failed' }
    ) {
        $payload = switch -Wildcard ($Script) {
            '*advisors*' { Get-EditText 'bad.ps1' }
            '*session*' { @{ sessionId = 's1'; timestamp = 1; cwd = $script:Work; source = 'new' } | ConvertTo-Json -Compress }
            default { @{ sessionId = 's1'; timestamp = 1; cwd = $script:Work; stopReason = 'end_turn' } | ConvertTo-Json -Compress }
        }
        $seen = foreach ($state in 'off', 'on', 'missing', 'broken') {
            Initialize-EvolveProfile -Copy -Off:($state -eq 'off')
            $gates = @{ version = 1; gates = @(@{ root = $script:Work; command = 'exit 3'; timeoutSec = 30 }) } | ConvertTo-Json -Depth 4
            $null = [System.IO.Directory]::CreateDirectory((Join-Path $script:Profile 'tag'))
            [System.IO.File]::WriteAllText((Join-Path $script:Profile 'tag\gates.json'), $gates)
            if ($state -eq 'missing') { Remove-Item -LiteralPath (Join-Path $script:Profile 'hooks\the-agent-guild-evolve') -Recurse }
            if ($state -eq 'broken') { [System.IO.File]::WriteAllText((Join-Path $script:Profile 'hooks\the-agent-guild-evolve\evolve.ps1'), 'if (') }
            $result = Invoke-ProfileHook $Script $payload
            Get-EvolveCode | Should -Be $(if ($state -eq 'on') { $Code } else { @() }) -Because "Evolve is $state"
            if ($state -eq 'off') { Test-Path -LiteralPath $script:Root | Should -BeFalse }
            $events = Get-ChildItem -LiteralPath (Join-Path $script:Profile 'tag\observe') -Filter 'events-*.jsonl' | ForEach-Object { [System.IO.File]::ReadAllLines($_.FullName) }
            $records = $events | ForEach-Object { $_ | ConvertFrom-Json } | Select-Object -ExcludeProperty ts, ms
            [ordered]@{ Exit = $result.ExitCode; Out = $result.Stdout; Error = $result.Stderr; Records = @($records) } | ConvertTo-Json -Depth 4
        }
        @($seen | Select-Object -Unique).Count | Should -Be 1 -Because ($seen -join "`n")
        $seen[0] | Should -Match '"hook"'
    }
}
