BeforeAll {
    . (Join-Path $PSScriptRoot 'HookTestHelpers.ps1')
}

Describe 'Hook process test harness' {
    It 'AC-205 preserves UTF-8 Unicode across stdin, stdout and stderr' {
        $command = @'
[Console]::InputEncoding = [System.Text.UTF8Encoding]::new($false)
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
$text = [Console]::In.ReadToEnd()
[Console]::Out.Write($text)
[Console]::Error.Write($text)
'@
        $payload = "synthetic`n" + [char]0x03BB + [char]::ConvertFromUtf32(0x1F680)

        $result = Invoke-TestHook -Mode '-Command' -Target $command -Payload $payload -WorkingDirectory $TestDrive

        $result.ExitCode | Should -Be 0
        $result.Stdout | Should -BeExactly $payload
        $result.Stderr | Should -BeExactly $payload
    }

    It 'overrides the child environment without changing the parent' {
        $original = $env:COPILOT_HOME
        $result = Invoke-TestHook -Mode '-Command' -Target '[Console]::Out.Write($env:COPILOT_HOME)' `
            -WorkingDirectory $TestDrive -Environment @{ COPILOT_HOME = 'synthetic-child-profile' }

        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stdout | Should -Be 'synthetic-child-profile'
        $env:COPILOT_HOME | Should -Be $original
    }

    It 'captures large stdout and stderr independently and preserves nonzero exit codes' {
        $command = "[Console]::Out.Write(('o' * 131072)); [Console]::Error.Write(('e' * 131072)); exit 7"
        $result = Invoke-TestHook -Mode '-Command' -Target $command -WorkingDirectory $TestDrive

        $result.ExitCode | Should -Be 7
        $result.Stdout | Should -Be ('o' * 131072)
        $result.Stderr | Should -Be ('e' * 131072)
    }

    It 'delivers raw stdin including newlines in the isolated working directory' {
        $command = '@{ input = [Console]::In.ReadToEnd(); cwd = [Environment]::CurrentDirectory } | ConvertTo-Json -Compress'
        $payload = "not-json`nsecond line"
        $result = Invoke-TestHook -Mode '-Command' -Target $command -Payload $payload -WorkingDirectory $TestDrive

        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $data = $result.Stdout | ConvertFrom-Json
        $data.input | Should -BeExactly $payload
        $data.cwd | Should -Be $TestDrive
    }

    It 'reports the result of a hook that exits without reading its input' {
        # More than a pipe holds, so the write is still pending when the hook exits.
        $result = Invoke-TestHook -Mode '-Command' -Target "'{}'; exit 3" -Payload ('x' * 2000000) -WorkingDirectory $TestDrive

        $result.ExitCode | Should -Be 3
        $result.Stdout.Trim() | Should -BeExactly '{}'
    }

    It 'terminates and reports a hook that never completes' {
        $pidFile = Join-Path $TestDrive 'timed-out-process.txt'
        $command = '[IO.File]::WriteAllText($env:HOOK_TEST_PID_FILE, [string]$PID); [Threading.ManualResetEventSlim]::new($false).Wait()'

        {
            Invoke-TestHook -Mode '-Command' -Target $command -WorkingDirectory $TestDrive `
                -Environment @{ HOOK_TEST_PID_FILE = $pidFile } -TimeoutSeconds 3
        } | Should -Throw '*exceeded timeout of 3 seconds*'

        $childId = [int](Get-Content -LiteralPath $pidFile)
        Get-Process -Id $childId -ErrorAction SilentlyContinue | Should -BeNullOrEmpty
    }
}
