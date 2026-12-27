BeforeAll {
    . (Join-Path $PSScriptRoot '..\HookTestHelpers.ps1')
    $script:Hook = Join-Path $PSScriptRoot '..\..\..\hooks\the-agent-guild-core\session-start.ps1'
    $script:AbsentContext = @(
        'The Agent Guild diagnostic hook is active.'
        'Workspace facts (presence only; no validity, freshness, or resume status inferred):'
        '- Git metadata entry at workspace root: absent.'
        '- Project context file: absent.'
        '- Session checkpoint file: absent.'
    ) -join "`n"
    $script:PresentContext = @(
        'The Agent Guild diagnostic hook is active.'
        'Workspace facts (presence only; no validity, freshness, or resume status inferred):'
        '- Git metadata entry at workspace root: present.'
        '- Project context file: present.'
        '- Session checkpoint file: present.'
    ) -join "`n"
    $script:UnknownContext = @(
        'The Agent Guild diagnostic hook is active.'
        'Workspace facts (presence only; no validity, freshness, or resume status inferred):'
        '- Git metadata entry at workspace root: unknown.'
        '- Project context file: unknown.'
        '- Session checkpoint file: unknown.'
    ) -join "`n"
}

Describe 'Session start workspace facts' {
    It 'AC-201 AC-205 reports exact presence facts without reading or changing private contents' {
        $workspace = Join-Path $TestDrive 'workspace with spaces'
        $contextDirectory = Join-Path $workspace '.copilot\context'
        $stateDirectory = Join-Path $workspace '.copilot\state'
        New-Item -ItemType Directory -Path (Join-Path $workspace '.git'), $contextDirectory, $stateDirectory -Force | Out-Null
        $contextFile = Join-Path $contextDirectory 'PROJECT_CONTEXT.md'
        $stateFile = Join-Path $stateDirectory 'SESSION_STATE.md'
        Set-Content -LiteralPath $contextFile, $stateFile -Value 'secret-marker: not valid frontmatter or proof of anything'
        $before = @(Get-ChildItem -LiteralPath $workspace -Recurse -File -Force | Get-FileHash).Hash
        $payload = @{
            sessionId = 'synthetic'
            timestamp = 1700000000000
            cwd = $workspace
            source = 'startup'
            initialPrompt = 'secret-marker'
        } | ConvertTo-Json -Compress
        $result = Invoke-TestHook -Mode '-File' -Target $script:Hook -Payload $payload -WorkingDirectory $TestDrive

        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stderr | Should -BeNullOrEmpty
        $data = $result.Stdout | ConvertFrom-Json -AsHashtable
        @($data.Keys).Count | Should -Be 1
        $data.additionalContext | Should -BeExactly $script:PresentContext
        $result.Stdout.Contains('secret-marker') | Should -BeFalse
        $result.Stdout.Contains('synthetic') | Should -BeFalse
        $result.Stdout.Contains($workspace) | Should -BeFalse
        $result.Stdout.Length | Should -BeLessOrEqual 1024
        $after = @(Get-ChildItem -LiteralPath $workspace -Recurse -File -Force | Get-FileHash).Hash
        $after | Should -Be $before
    }

    It 'AC-204 reports malformed input without echoing the payload or claiming success' {
        $result = Invoke-TestHook -Mode '-File' -Target $script:Hook `
            -Payload '{"initialPrompt":"secret-marker"' -WorkingDirectory $TestDrive

        $result.ExitCode | Should -Not -Be 0
        $result.Stdout | Should -BeNullOrEmpty
        $result.Stderr | Should -Match 'invalid sessionStart event'
        $result.Stderr | Should -Not -Match 'secret-marker'
    }

    It 'AC-202 accepts a Git metadata file but not directories masquerading as context files' {
        $workspace = Join-Path $TestDrive 'ordinary-entry-types'
        New-Item -ItemType Directory -Path (Join-Path $workspace '.copilot\context\PROJECT_CONTEXT.md'),
            (Join-Path $workspace '.copilot\state\SESSION_STATE.md') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $workspace '.git') -Value 'not proof of a valid repository'
        Set-Content -LiteralPath (Join-Path $workspace 'PROJECT_CONTEXT.md') -Value 'unrelated'
        $payload = @{ sessionId = 'x'; timestamp = 1; cwd = $workspace; source = 'new' } | ConvertTo-Json -Compress

        $result = Invoke-TestHook -Mode '-File' -Target $script:Hook -Payload $payload -WorkingDirectory $TestDrive

        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stderr | Should -BeNullOrEmpty
        ($result.Stdout | ConvertFrom-Json).additionalContext |
            Should -BeExactly ($script:AbsentContext.Replace('root: absent.', 'root: present.'))
    }

    It 'AC-203 does not follow a junction at <Case>' -TestCases @(
        @{ Case = 'workspace-root'; Link = 'workspace'; Cwd = 'workspace'; States = @('unknown', 'unknown', 'unknown') }
        @{ Case = 'workspace-ancestor'; Link = 'ancestor'; Cwd = 'ancestor\workspace'; States = @('unknown', 'unknown', 'unknown') }
        @{ Case = 'git-entry'; Link = 'workspace\.git'; Cwd = 'workspace'; States = @('unknown', 'absent', 'absent') }
        @{ Case = 'copilot-parent'; Link = 'workspace\.copilot'; Cwd = 'workspace'; States = @('absent', 'unknown', 'unknown') }
        @{ Case = 'context-parent'; Link = 'workspace\.copilot\context'; Cwd = 'workspace'; States = @('absent', 'unknown', 'absent') }
        @{ Case = 'checkpoint-entry'; Link = 'workspace\.copilot\state\SESSION_STATE.md'; Cwd = 'workspace'; States = @('absent', 'absent', 'unknown') }
    ) {
        param($Case, $Link, $Cwd, $States)
        $fixture = Join-Path $TestDrive $Case
        $privateTarget = Join-Path $fixture 'private-target'
        New-Item -ItemType Directory -Path (Join-Path $privateTarget 'workspace'),
            (Join-Path $privateTarget 'context'), (Join-Path $privateTarget 'state') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $privateTarget 'context\PROJECT_CONTEXT.md'),
            (Join-Path $privateTarget 'state\SESSION_STATE.md') -Value 'private-junction-marker'
        $linkPath = Join-Path $fixture $Link
        New-Item -ItemType Directory -Path (Split-Path -Parent $linkPath) -Force | Out-Null
        New-Item -ItemType Junction -Path $linkPath -Target $privateTarget | Out-Null
        $payload = @{ sessionId = 'x'; timestamp = 1; cwd = (Join-Path $fixture $Cwd); source = 'new' } |
            ConvertTo-Json -Compress
        $expected = @(
            'The Agent Guild diagnostic hook is active.'
            'Workspace facts (presence only; no validity, freshness, or resume status inferred):'
            "- Git metadata entry at workspace root: $($States[0])."
            "- Project context file: $($States[1])."
            "- Session checkpoint file: $($States[2])."
        ) -join "`n"

        $result = Invoke-TestHook -Mode '-File' -Target $script:Hook -Payload $payload -WorkingDirectory $TestDrive

        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stderr | Should -BeNullOrEmpty
        ($result.Stdout | ConvertFrom-Json).additionalContext | Should -BeExactly $expected
        $result.Stdout.Contains('private-junction-marker') | Should -BeFalse
        $result.Stdout.Contains($privateTarget) | Should -BeFalse
    }

    It 'AC-204 enforces the event character ceiling without treating UTF-8 bytes as characters: <Extra>' -TestCases @(
        @{ Extra = 0 }
        @{ Extra = 1 }
    ) {
        param($Extra)
        $emptyEvent = '{"sessionId":"x","timestamp":1,"cwd":"x","source":"new","initialPrompt":""}'
        $padding = [string]::new([char]0x03BB, 1048576 + $Extra - $emptyEvent.Length)
        $payload = $emptyEvent.Insert($emptyEvent.Length - 2, $padding)

        $result = Invoke-TestHook -Mode '-File' -Target $script:Hook -Payload $payload -WorkingDirectory $TestDrive

        $result.ExitCode | Should -Be $Extra
        $expectedContext = @($script:UnknownContext, $null)[$Extra]
        $expectedError = @('', 'The Agent Guild diagnostic: invalid sessionStart event.')[$Extra]
        $result.Stderr.TrimEnd() | Should -BeExactly $expectedError
        $actualContext = $result.Stdout | ConvertFrom-Json | Select-Object -ExpandProperty additionalContext
        $actualContext | Should -Be $expectedContext
    }

    It 'AC-203 keeps unsupported workspace locations unknown: <Case>' -TestCases @(
        @{ Case = 'relative'; Cwd = 'private-relative-marker' }
        @{ Case = 'UNC'; Cwd = '\\never-contact.invalid\share\private-path-marker' }
        @{ Case = 'device'; Cwd = '\\.\C:\private-path-marker' }
        @{ Case = 'extended device'; Cwd = '\\?\C:\private-path-marker' }
    ) {
        param($Cwd)
        $payload = @{ sessionId = 'x'; timestamp = 1; cwd = $Cwd; source = 'new' } | ConvertTo-Json -Compress

        $result = Invoke-TestHook -Mode '-File' -Target $script:Hook -Payload $payload -WorkingDirectory $TestDrive

        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stderr | Should -BeNullOrEmpty
        ($result.Stdout | ConvertFrom-Json).additionalContext | Should -BeExactly $script:UnknownContext
    }

    It 'AC-203 treats missing and non-directory workspaces as unknown' {
        $workspace = Join-Path $TestDrive 'missing-then-file'
        $payload = @{ sessionId = 'x'; timestamp = 1; cwd = $workspace; source = 'new' } | ConvertTo-Json -Compress
        $missing = Invoke-TestHook -Mode '-File' -Target $script:Hook -Payload $payload -WorkingDirectory $TestDrive
        Set-Content -LiteralPath $workspace -Value 'not a directory'
        $file = Invoke-TestHook -Mode '-File' -Target $script:Hook -Payload $payload -WorkingDirectory $TestDrive

        $missing.ExitCode | Should -Be 0 -Because $missing.Stderr
        $file.ExitCode | Should -Be 0 -Because $file.Stderr
        $missing.Stderr | Should -BeNullOrEmpty
        $file.Stderr | Should -BeNullOrEmpty
        ($missing.Stdout | ConvertFrom-Json).additionalContext | Should -BeExactly $script:UnknownContext
        ($file.Stdout | ConvertFrom-Json).additionalContext | Should -BeExactly $script:UnknownContext
    }

    It 'AC-203 distinguishes the exact workspace depth boundary: <Extra>' -TestCases @(
        @{ Extra = 0 }
        @{ Extra = 1 }
    ) {
        param($Extra)
        $root = [System.IO.Path]::GetPathRoot($TestDrive)
        $baseDepth = @($TestDrive.Substring($root.Length).Split(
            [System.IO.Path]::DirectorySeparatorChar, [System.StringSplitOptions]::RemoveEmptyEntries
        )).Count
        $suffix = (@('d') * (64 + $Extra - $baseDepth)) -join '\'
        $workspace = Join-Path $TestDrive $suffix
        New-Item -ItemType Directory -Path $workspace -Force | Out-Null
        $payload = @{ sessionId = 'x'; timestamp = 1; cwd = $workspace; source = 'new' } | ConvertTo-Json -Compress

        $result = Invoke-TestHook -Mode '-File' -Target $script:Hook -Payload $payload -WorkingDirectory $TestDrive

        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stderr | Should -BeNullOrEmpty
        ($result.Stdout | ConvertFrom-Json).additionalContext |
            Should -BeExactly (@($script:AbsentContext, $script:UnknownContext)[$Extra])
    }

    It 'AC-202 AC-205 accepts literal brackets, command-like text and Unicode in a workspace name' {
        $workspace = Join-Path $TestDrive ('workspace [safe]; $() ' + [char]0x03BB)
        New-Item -ItemType Directory -Path $workspace -Force | Out-Null
        $payload = @{ sessionId = 'x'; timestamp = 1; cwd = $workspace; source = 'resume' } | ConvertTo-Json -Compress

        $result = Invoke-TestHook -Mode '-File' -Target $script:Hook -Payload $payload -WorkingDirectory $TestDrive

        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stderr | Should -BeNullOrEmpty
        ($result.Stdout | ConvertFrom-Json).additionalContext | Should -BeExactly $script:AbsentContext
        @(Get-ChildItem -LiteralPath $workspace -Force).Count | Should -Be 0
    }

    It 'AC-205 distinguishes a denied metadata probe from absence without leaking the exception' {
        $driver = @'
function Get-Item {
    [CmdletBinding()]
    param([string]$LiteralPath, [switch]$Force)
    throw [System.UnauthorizedAccessException]::new("private-filesystem-marker: $LiteralPath")
}
& $env:MM_TEST_HOOK_TARGET
'@
        $payload = @{ sessionId = 'x'; timestamp = 1; cwd = $TestDrive; source = 'new' } | ConvertTo-Json -Compress

        $result = Invoke-TestHook -Mode '-Command' -Target $driver -Payload $payload -WorkingDirectory $TestDrive `
            -Environment @{ MM_TEST_HOOK_TARGET = $script:Hook }

        $result.ExitCode | Should -Be 0
        ($result.Stdout | ConvertFrom-Json).additionalContext | Should -BeExactly $script:UnknownContext
        $result.Stderr.TrimEnd() | Should -BeExactly 'The Agent Guild workspace facts: unable to inspect a local workspace entry.'
        $result.Stderr.Contains('private-filesystem-marker') | Should -BeFalse
        $result.Stderr.Contains($TestDrive) | Should -BeFalse
    }

    It 'AC-204 reports unsupported or missing input separately without leaking details: <Case>' -TestCases @(
        @{ Case = 'empty'; Payload = '' }
        @{ Case = 'null'; Payload = 'null' }
        @{ Case = 'array'; Payload = '[]' }
        @{ Case = 'array-wrapped event'; Payload = '[{"sessionId":"x","timestamp":1,"cwd":"x","source":"startup"}]' }
        @{ Case = 'missing fields'; Payload = '{"initialPrompt":"secret-marker"}' }
        @{ Case = 'wrong types'; Payload = '{"sessionId":3,"timestamp":"now","cwd":"x","source":"new"}' }
        @{ Case = 'unknown source'; Payload = '{"sessionId":"x","timestamp":1,"cwd":"x","source":"future"}' }
    ) {
        param($Payload)
        $result = Invoke-TestHook -Mode '-File' -Target $script:Hook -Payload $Payload -WorkingDirectory $TestDrive

        $result.ExitCode | Should -Not -Be 0
        $result.Stdout | Should -BeNullOrEmpty
        $result.Stderr | Should -Match 'invalid sessionStart event'
        $result.Stderr | Should -Not -Match 'secret-marker'
    }

    It 'AC-201 accepts each documented start source without writing files' -TestCases @(
        @{ Source = 'startup' }
        @{ Source = 'resume' }
        @{ Source = 'new' }
    ) {
        param($Source)
        $directory = Join-Path $TestDrive "event-$Source"
        New-Item -ItemType Directory -Path $directory -Force | Out-Null
        $payload = @{ sessionId = 'x'; timestamp = 1; cwd = $directory; source = $Source } | ConvertTo-Json -Compress
        $result = Invoke-TestHook -Mode '-File' -Target $script:Hook -Payload $payload -WorkingDirectory $directory

        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stderr | Should -BeNullOrEmpty
        ($result.Stdout | ConvertFrom-Json).additionalContext | Should -BeExactly $script:AbsentContext
        @(Get-ChildItem -LiteralPath $directory -Force).Count | Should -Be 0
    }
}
