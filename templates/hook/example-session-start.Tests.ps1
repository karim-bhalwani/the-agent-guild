BeforeAll {
    . (Join-Path $PSScriptRoot '..\..\tests\hooks\HookTestHelpers.ps1')
    $script:ExampleHook = Join-Path $PSScriptRoot 'example-session-start.ps1'
}

Describe 'Hook template sessionStart example' {
    It 'returns only fixed context without exposing input or writing files: <Source>' -TestCases @(
        @{ Source = 'startup' }
        @{ Source = 'resume' }
        @{ Source = 'new' }
    ) {
        param($Source)
        $directory = Join-Path $TestDrive $Source
        New-Item -ItemType Directory -Path $directory -Force | Out-Null
        $payload = @{
            sessionId = 'synthetic-session'
            timestamp = 1700000000000
            cwd = $directory
            source = $Source
            initialPrompt = 'synthetic-private-marker'
        } | ConvertTo-Json -Compress

        $result = Invoke-TestHook -Mode '-File' -Target $script:ExampleHook `
            -Payload $payload -WorkingDirectory $directory

        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stderr | Should -BeNullOrEmpty
        $data = $result.Stdout | ConvertFrom-Json -AsHashtable
        @($data.Keys).Count | Should -Be 1
        $data.additionalContext | Should -BeExactly 'Example session-start hook is active.'
        $result.Stdout.Contains('synthetic-private-marker') | Should -BeFalse
        $result.Stdout.Contains('synthetic-session') | Should -BeFalse
        @(Get-ChildItem -LiteralPath $directory -Force).Count | Should -Be 0
    }

    It 'reports invalid or unsupported events without exposing input: <Case>' -TestCases @(
        @{ Case = 'malformed JSON'; Payload = '{"initialPrompt":"synthetic-private-marker"' }
        @{ Case = 'empty input'; Payload = '' }
        @{ Case = 'null'; Payload = 'null' }
        @{ Case = 'array'; Payload = '[]' }
        @{ Case = 'array-wrapped event'; Payload = '[{"sessionId":"x","timestamp":1,"cwd":"fixture","source":"startup"}]' }
        @{ Case = 'missing fields'; Payload = '{"initialPrompt":"synthetic-private-marker"}' }
        @{ Case = 'wrong types'; Payload = '{"sessionId":3,"timestamp":"now","cwd":"fixture","source":"startup"}' }
        @{ Case = 'unknown source'; Payload = '{"sessionId":"x","timestamp":1,"cwd":"fixture","source":"future"}' }
    ) {
        param($Payload)
        $result = Invoke-TestHook -Mode '-File' -Target $script:ExampleHook `
            -Payload $Payload -WorkingDirectory $TestDrive

        $result.ExitCode | Should -Be 1
        $result.Stdout | Should -BeNullOrEmpty
        $result.Stderr.TrimEnd() | Should -BeExactly 'Example hook: invalid or unsupported sessionStart input.'
        $result.Stderr.Contains('synthetic-private-marker') | Should -BeFalse
    }

    It 'runs its configured command only against a disposable profile with spaces' {
        $configPath = Join-Path $PSScriptRoot 'example-session-start.json'
        Test-Path -LiteralPath $configPath -PathType Leaf | Should -BeTrue
        $config = Get-Content -LiteralPath $configPath -Raw | ConvertFrom-Json -AsHashtable
        $config.version | Should -Be 1
        @($config.hooks.Keys) | Should -Be @('sessionStart')
        @($config.hooks.sessionStart).Count | Should -Be 1

        $profileRoot = Join-Path $TestDrive 'example profile'
        $hookDirectory = Join-Path $profileRoot 'hooks'
        $categoryDirectory = Join-Path $hookDirectory 'the-agent-guild-core'
        New-Item -ItemType Directory -Path $categoryDirectory -Force | Out-Null
        Copy-Item -LiteralPath $script:ExampleHook -Destination $categoryDirectory
        Copy-Item -LiteralPath $configPath -Destination $hookDirectory
        $payload = '{"sessionId":"synthetic","timestamp":1,"cwd":"fixture","source":"new"}'
        $result = Invoke-TestHook -Mode '-Command' -Target $config.hooks.sessionStart[0].powershell `
            -Payload $payload -WorkingDirectory $TestDrive -Environment @{ COPILOT_HOME = $profileRoot }

        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stderr | Should -BeNullOrEmpty
        ($result.Stdout | ConvertFrom-Json).additionalContext |
            Should -BeExactly 'Example session-start hook is active.'
    }
}
