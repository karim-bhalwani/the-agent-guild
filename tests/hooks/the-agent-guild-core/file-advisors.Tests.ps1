BeforeDiscovery {
    $corpus = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\..\fixtures\hooks-core-evaluation.json') -Raw |
        ConvertFrom-Json -AsHashtable
    $script:EvaluationCases = @($corpus['cases'] | ForEach-Object { @{ Case = $_ } })
    $script:SecretSubstringCases = @(
        foreach ($marker in @('fake', 'test', 'example', 'sample', 'dummy', 'placeholder')) {
            @{
                Name = "AWS containing $marker"
                Text = 'AKIA' + $marker.ToUpperInvariant() + ('Z' * (16 - $marker.Length))
            }
            @{
                Name = "GitHub classic containing $marker"
                Text = 'ghp_' + $marker + ('G' * (36 - $marker.Length))
            }
            @{
                Name = "GitHub fine-grained containing $marker"
                Text = 'github_pat_' + $marker + ('G' * (36 - $marker.Length))
            }
            @{
                Name = "private key containing $marker"
                Text = "-----BEGIN PRIVATE KEY-----`nSYNTHETIC${marker}DATA`n-----END PRIVATE KEY-----"
            }
        }
        @{
            Name = 'GitHub token containing a partial run of zeros'
            Text = 'ghp_' + ('0' * 20) + ('G' * 16)
        }
        @{
            Name = 'private key containing placeholder and other material'
            Text = "-----BEGIN PRIVATE KEY-----`n<redacted example>`nSYNTHETICDATA`n-----END PRIVATE KEY-----"
        }
        @{
            Name = 'private key with material beyond placeholder inspection limit'
            Text = "-----BEGIN PRIVATE KEY-----`n<redacted example>" + (' ' * 512) + "SYNTHETICDATA`n-----END PRIVATE KEY-----"
        }
    )
}

BeforeAll {
    . (Join-Path $PSScriptRoot '..\HookTestHelpers.ps1')
    $script:Advisor = Join-Path $PSScriptRoot '..\..\..\hooks\the-agent-guild-core\file-advisors.ps1'
    $script:QualityMessage = (
        'core.changed-file-quality: Python lint issues detected in edited file. ' +
        'Review Ruff findings before committing.'
    )

    function Invoke-AdvisorInProcess {
        # The hook's own entry point, without starting a process for each case. The cases that call
        # Invoke-TestHook cover what only a process can show: encoding, exit codes, and parallel runs.
        [CmdletBinding()]
        param([Parameter(Mandatory)][string]$Payload)
        $original = @{ In = [Console]::In; Out = [Console]::Out; Error = [Console]::Error; Observe = $env:TAG_OBSERVE }
        $stdout = [System.IO.StringWriter]::new()
        $stderr = [System.IO.StringWriter]::new()
        Push-Location -LiteralPath $TestDrive
        try {
            $env:TAG_OBSERVE = 'off'
            [Console]::SetIn([System.IO.StringReader]::new($Payload))
            [Console]::SetOut($stdout)
            [Console]::SetError($stderr)
            $exitCode = & {
                . $script:Advisor -LibraryOnly
                Invoke-FileAdvisorEvent
            }
        }
        finally {
            [Console]::SetIn($original.In)
            [Console]::SetOut($original.Out)
            [Console]::SetError($original.Error)
            if ($null -eq $original.Observe) { Remove-Item Env:TAG_OBSERVE -ErrorAction Ignore } else { $env:TAG_OBSERVE = $original.Observe }
            Pop-Location
        }
        @{ ExitCode = $exitCode; Stdout = $stdout.ToString(); Stderr = $stderr.ToString() }
    }

    function Invoke-AdvisorEvent {
        [CmdletBinding()]
        param(
            [Parameter(Mandatory)][string]$Workspace,
            [string]$Path = 'example.ps1',
            [string]$Tool = 'edit',
            [switch]$StringArguments
        )
        $arguments = @{ path = $Path }
        if ($StringArguments) { $arguments = $arguments | ConvertTo-Json -Compress }
        $payload = @{
            sessionId = 'synthetic-private-marker'; timestamp = 1; cwd = $Workspace
            toolName = $Tool; toolArgs = $arguments
            toolResult = @{ resultType = 'success'; textResultForLlm = 'synthetic-private-marker' }
        } | ConvertTo-Json -Depth 10 -Compress
        Invoke-AdvisorInProcess -Payload $payload
    }
}

Describe 'Core file advisors' {
    Context 'Exact demonstration exclusions' -Tag 'ExactDemoExclusions' {
        It 'AC-312 warns for <Name>' -ForEach $script:SecretSubstringCases {
            $path = Join-Path $TestDrive 'substring.txt'
            [System.IO.File]::WriteAllText($path, $Text, [System.Text.UTF8Encoding]::new($false))
            $before = Get-FileHash -LiteralPath $path
            $result = Invoke-AdvisorEvent -Workspace $TestDrive -Path 'substring.txt'
            $result.ExitCode | Should -Be 0 -Because $result.Stderr
            $result.Stderr | Should -BeNullOrEmpty
            $output = $result.Stdout | ConvertFrom-Json -AsHashtable
            $output['additionalContext'] | Should -BeExactly (
                'core.changed-file-secrets: Potential credential detected in edited file. Review the change before committing.'
            )
            @($output.Keys) | Should -Be @('additionalContext')
            $result.Stdout | Should -Not -Match 'AKIA|ghp_|github_pat_|PRIVATE KEY|permissionDecision'
            (Get-FileHash -LiteralPath $path).Hash | Should -Be $before.Hash
        }

        It 'AC-312 classifies <Name> independently' -ForEach @(
            @{ Name = 'AWS control'; Text = ('AKIA' + ('Z' * 16)); Finding = $true }
            @{ Name = 'AWS with unrelated comment'; Text = ("# example`nAKIA" + ('Z' * 16)); Finding = $true }
            @{ Name = 'AWS documented demo'; Text = 'AKIAIOSFODNN7EXAMPLE'; Finding = $false }
            @{ Name = 'AWS demo followed by candidate'; Text = ("AKIAIOSFODNN7EXAMPLE`nAKIA" + ('Z' * 16)); Finding = $true }
            @{ Name = 'GitHub control'; Text = ('github_pat_' + ('G' * 36)); Finding = $true }
            @{ Name = 'GitHub with unrelated comment'; Text = ("# example`ngithub_pat_" + ('G' * 36)); Finding = $true }
            @{ Name = 'GitHub documented demo'; Text = ('github_pat_' + ('0' * 64)); Finding = $false }
            @{ Name = 'GitHub demo followed by candidate'; Text = ('github_pat_' + ('0' * 64) + "`ngithub_pat_" + ('G' * 36)); Finding = $true }
            @{ Name = 'private key control'; Text = "-----BEGIN PRIVATE KEY-----`nSYNTHETICDATA`n-----END PRIVATE KEY-----"; Finding = $true }
            @{ Name = 'private key with unrelated comment'; Text = "-----BEGIN PRIVATE KEY-----`nSYNTHETICDATA`n-----END PRIVATE KEY-----`n# example"; Finding = $true }
            @{ Name = 'private key documented demo'; Text = "-----BEGIN PRIVATE KEY-----`n<redacted example>`n-----END PRIVATE KEY-----"; Finding = $false }
            @{ Name = 'private key demo followed by candidate'; Text = "-----BEGIN PRIVATE KEY-----`n<redacted example>`n-----END PRIVATE KEY-----`n-----BEGIN PRIVATE KEY-----`nSYNTHETICDATA`n-----END PRIVATE KEY-----"; Finding = $true }
        ) {
            $path = Join-Path $TestDrive 'exact-demo.txt'
            [System.IO.File]::WriteAllText($path, $Text, [System.Text.UTF8Encoding]::new($false))
            $result = Invoke-AdvisorEvent -Workspace $TestDrive -Path 'exact-demo.txt'
            $result.ExitCode | Should -Be 0 -Because $result.Stderr
            $result.Stderr | Should -BeNullOrEmpty
            $output = $result.Stdout | ConvertFrom-Json -AsHashtable
            if ($Finding) {
                $output['additionalContext'] | Should -BeExactly (
                    'core.changed-file-secrets: Potential credential detected in edited file. Review the change before committing.'
                )
                @($output.Keys) | Should -Be @('additionalContext')
            }
            else {
                $result.Stdout.Trim() | Should -BeExactly '{}'
            }
            $result.Stdout | Should -Not -Match 'AKIA|ghp_|github_pat_|PRIVATE KEY|permissionDecision'
        }
    }

    Context 'Targeted secret candidate isolation' -Tag 'TargetedSecretsCorrection' {
        It 'AC-312 classifies <Name> without suppressing independent candidates' -ForEach @(
            @{
                Name = 'private key alone'
                Text = "-----BEGIN PRIVATE KEY-----`nSYNTHETICKEYDATA`n-----END PRIVATE KEY-----"
                Finding = $true
            }
            @{
                Name = 'private key followed by unrelated example comment'
                Text = "-----BEGIN PRIVATE KEY-----`nSYNTHETICKEYDATA`n-----END PRIVATE KEY-----`n# example comment"
                Finding = $true
            }
            @{
                Name = 'private key followed by unrelated placeholder comment'
                Text = "-----BEGIN PRIVATE KEY-----`nSYNTHETICKEYDATA`n-----END PRIVATE KEY-----`n# placeholder test"
                Finding = $true
            }
            @{
                Name = 'private key preceded by unrelated placeholder'
                Text = "# placeholder`n-----BEGIN PRIVATE KEY-----`nSYNTHETICKEYDATA`n-----END PRIVATE KEY-----"
                Finding = $true
            }
            @{
                Name = 'private key header followed by unrelated comment'
                Text = "-----BEGIN PRIVATE KEY-----`n# example comment"
                Finding = $true
            }
            @{
                Name = 'harmless private key documentation example'
                Text = "-----BEGIN PRIVATE KEY-----`n<redacted example>`n-----END PRIVATE KEY-----"
                Finding = $false
            }
            @{
                Name = 'AWS candidate with unrelated example comment'
                Text = ('AWS_KEY=AKIA' + ('Z' * 16) + "`n# example comment")
                Finding = $true
            }
            @{
                Name = 'GitHub candidate with unrelated placeholder'
                Text = ("# placeholder`ntoken=github_pat_" + ('G' * 82))
                Finding = $true
            }
            @{
                Name = 'mixed private key example and genuine candidate'
                Text = "-----BEGIN PRIVATE KEY-----`n<redacted example>`n-----END PRIVATE KEY-----`n-----BEGIN PRIVATE KEY-----`nSYNTHETICKEYDATA`n-----END PRIVATE KEY-----"
                Finding = $true
            }
        ) {
            $path = Join-Path $TestDrive 'candidate-isolation.txt'
            [System.IO.File]::WriteAllText($path, $Text, [System.Text.UTF8Encoding]::new($false))
            $before = Get-FileHash -LiteralPath $path
            $result = Invoke-AdvisorEvent -Workspace $TestDrive -Path 'candidate-isolation.txt'
            $result.ExitCode | Should -Be 0 -Because $result.Stderr
            $result.Stderr | Should -BeNullOrEmpty
            $output = $result.Stdout | ConvertFrom-Json -AsHashtable
            if ($Finding) {
                $output['additionalContext'] | Should -BeExactly (
                    'core.changed-file-secrets: Potential credential detected in edited file. Review the change before committing.'
                )
                @($output.Keys) | Should -Be @('additionalContext')
            }
            else {
                $result.Stdout.Trim() | Should -BeExactly '{}'
            }
            $result.Stdout | Should -Not -Match 'SYNTHETICKEYDATA|AKIAZ{16}|github_pat_|permissionDecision'
            (Get-FileHash -LiteralPath $path).Hash | Should -Be $before.Hash
        }
    }

    Context 'Internal secret scan outcomes' -Tag 'TargetedSecretsCorrection' {
        BeforeAll {
            $tokens = $null
            $errors = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseFile(
                $script:Advisor, [ref]$tokens, [ref]$errors
            )
            foreach ($name in @('Get-LocalEntryState', 'Resolve-AdvisorPath', 'Get-AdvisorTarget', 'Get-FileAdvice', 'Invoke-FileAdvisor', 'Test-HookRegistration')) {
                $definition = $ast.Find({
                    param($node)
                    $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name
                }, $true)
                . ([scriptblock]::Create($definition.Extent.Text))
            }
        }

        It 'AC-314 records <Name> as <Expected> without exposing status' -ForEach @(
            @{ Name = 'clean text'; Path = 'state.txt'; Text = 'ordinary text'; Bytes = $null; Expected = 'CLEAN' }
            @{ Name = 'credential'; Path = 'state.txt'; Text = ('AKIA' + ('Z' * 16)); Bytes = $null; Expected = 'FINDING' }
            @{ Name = 'unsupported extension'; Path = 'state.bin'; Text = 'ordinary text'; Bytes = $null; Expected = 'SKIPPED' }
            @{ Name = 'NUL text'; Path = 'state.txt'; Text = "text`0binary"; Bytes = $null; Expected = 'SKIPPED' }
            @{ Name = 'invalid UTF-8'; Path = 'state.txt'; Text = $null; Bytes = [byte[]]@(255, 254); Expected = 'SKIPPED' }
            @{ Name = 'oversized text'; Path = 'state.txt'; Text = ('x' * 131073); Bytes = $null; Expected = 'SKIPPED' }
            @{ Name = 'missing supported file'; Path = 'missing.txt'; Text = $null; Bytes = $null; Expected = 'INCONCLUSIVE' }
        ) {
            $path = Join-Path $TestDrive $Path
            if ($null -ne $Bytes) {
                [System.IO.File]::WriteAllBytes($path, $Bytes)
            }
            elseif ($null -ne $Text) {
                [System.IO.File]::WriteAllText($path, $Text, [System.Text.UTF8Encoding]::new($false))
            }
            $payload = @{
                sessionId = 'synthetic'; timestamp = 1; cwd = $TestDrive
                toolName = 'edit'; toolArgs = @{ path = $Path }
                toolResult = @{ resultType = 'success' }
            } | ConvertTo-Json -Compress -Depth 5
            $scan = @{ Status = 'NOT_SET' }
            $originalInput = [Console]::In
            try {
                [Console]::SetIn([System.IO.StringReader]::new($payload))
                $response = Invoke-FileAdvisor -SecretScan $scan
            }
            finally {
                [Console]::SetIn($originalInput)
            }
            $scan.Status | Should -BeExactly $Expected
            @($response.Keys | Where-Object { $_ -ne 'additionalContext' }).Count | Should -Be 0
        }

        It 'AC-314 records a recoverable read failure as INCONCLUSIVE' {
            $path = Join-Path $TestDrive 'locked.txt'
            [System.IO.File]::WriteAllText($path, 'ordinary text')
            $payload = @{
                sessionId = 'synthetic'; timestamp = 1; cwd = $TestDrive
                toolName = 'edit'; toolArgs = @{ path = 'locked.txt' }
                toolResult = @{ resultType = 'success' }
            } | ConvertTo-Json -Compress -Depth 5
            $scan = @{ Status = 'NOT_SET' }
            $originalInput = [Console]::In
            $lock = [System.IO.File]::Open($path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite,
                [System.IO.FileShare]::None)
            try {
                [Console]::SetIn([System.IO.StringReader]::new($payload))
                { Invoke-FileAdvisor -SecretScan $scan } | Should -Throw
                $result = Invoke-AdvisorEvent -Workspace $TestDrive -Path 'locked.txt'
                $result.ExitCode | Should -Be 0
                $result.Stdout.Trim() | Should -BeExactly '{}'
                $result.Stderr.Trim() | Should -BeExactly 'The Agent Guild file advisors: unable to inspect a local workspace entry.'
            }
            finally {
                [Console]::SetIn($originalInput)
                $lock.Dispose()
            }
            $scan.Status | Should -BeExactly 'INCONCLUSIVE'
        }
    }

    It 'AC-312 placeholder before AWS candidate does not suppress the candidate: <Placeholder>' -ForEach @(
        @{ Placeholder = 'example'; Candidate = 'AKIA' + ('Z' * 16) }
        @{ Placeholder = 'redacted'; Candidate = 'ASIA' + ('Y' * 16) }
    ) {
        $path = Join-Path $TestDrive 'mixed.txt'
        Set-Content -LiteralPath $path -Value ("documentation $Placeholder`nAWS_KEY=$Candidate")
        $result = Invoke-AdvisorEvent -Workspace $TestDrive -Path 'mixed.txt'
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        ($result.Stdout | ConvertFrom-Json -AsHashtable)['additionalContext'] | Should -BeExactly (
            'core.changed-file-secrets: Potential credential detected in edited file. Review the change before committing.'
        )
    }

    It 'AC-312 placeholder before GitHub candidate does not suppress the candidate' {
        $path = Join-Path $TestDrive 'mixed.txt'
        Set-Content -LiteralPath $path -Value ("github_pat_0000000000000000000000000000000000000000000000000000000000000000`ntoken=github_pat_" + ('G' * 82))
        $result = Invoke-AdvisorEvent -Workspace $TestDrive -Path 'mixed.txt'
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        ($result.Stdout | ConvertFrom-Json -AsHashtable)['additionalContext'] | Should -BeExactly (
            'core.changed-file-secrets: Potential credential detected in edited file. Review the change before committing.'
        )
    }

    It 'AC-312 placeholder before private-key header does not suppress the header' {
        $path = Join-Path $TestDrive 'mixed.txt'
        Set-Content -LiteralPath $path -Value ("<redacted example>`n-----BEGIN PRIVATE KEY-----`nsynthetic-secret-value")
        $result = Invoke-AdvisorEvent -Workspace $TestDrive -Path 'mixed.txt'
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        ($result.Stdout | ConvertFrom-Json -AsHashtable)['additionalContext'] | Should -BeExactly (
            'core.changed-file-secrets: Potential credential detected in edited file. Review the change before committing.'
        )
    }

    It 'AC-312 inspects mixed AWS candidates and emits at most one warning' -ForEach @(
        @{ Text = 'AKIAIOSFODNN7EXAMPLE'; Expected = $false }
        @{ Text = ("AKIAIOSFODNN7EXAMPLE`nAKIA" + ('Z' * 16)); Expected = $true }
        @{ Text = ("AKIA" + ('Z' * 16) + "`nAKIAIOSFODNN7EXAMPLE"); Expected = $true }
    ) {
        $path = Join-Path $TestDrive 'mixed.txt'
        Set-Content -LiteralPath $path -Value $Text
        $result = Invoke-AdvisorEvent -Workspace $TestDrive -Path 'mixed.txt'
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $output = $result.Stdout | ConvertFrom-Json -AsHashtable
        $expected = if ($Expected) {
            'core.changed-file-secrets: Potential credential detected in edited file. Review the change before committing.'
        } else { $null }
        $output['additionalContext'] | Should -Be $expected
        if ($expected) { @($output['additionalContext'].Split("`n")).Count | Should -Be 1 }
    }

    It 'AC-312 multiple harmless examples remain CLEAN' -ForEach @(
        @{ Text = "placeholder=changeme`n<your-token-here>`ngithub_pat_0000000000000000000000000000000000000000000000000000000000000000" }
        @{ Text = "AKIAIOSFODNN7EXAMPLE`nASIAIOSFODNN7EXAMPLE`n-----BEGIN PRIVATE KEY-----`n<redacted example>" }
    ) {
        $path = Join-Path $TestDrive 'examples.txt'
        Set-Content -LiteralPath $path -Value $Text
        $result = Invoke-AdvisorEvent -Workspace $TestDrive -Path 'examples.txt'
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stdout.Trim() | Should -BeExactly '{}'
    }

    It 'AC-312 credential before and after placeholder is detected as one warning' {
        $path = Join-Path $TestDrive 'mixed.txt'
        Set-Content -LiteralPath $path -Value ("AKIA" + ('Z' * 16) + "`nchangeme`ngithub_pat_" + ('G' * 82))
        $result = Invoke-AdvisorEvent -Workspace $TestDrive -Path 'mixed.txt'
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $output = $result.Stdout | ConvertFrom-Json -AsHashtable
        $output['additionalContext'] | Should -BeExactly (
            'core.changed-file-secrets: Potential credential detected in edited file. Review the change before committing.'
        )
        @($output['additionalContext'].Split("`n")).Count | Should -Be 1
    }

    It 'AC-313 rejects NUL-containing input with a supported text extension' {
        $path = Join-Path $TestDrive 'binary.txt'
        $bytes = [System.Text.UTF8Encoding]::new($false).GetBytes(
            ("header`0`nAWS_KEY=AKIA" + ('Z' * 16))
        )
        [System.IO.File]::WriteAllBytes($path, $bytes)
        $before = Get-FileHash -LiteralPath $path
        $result = Invoke-AdvisorEvent -Workspace $TestDrive -Path 'binary.txt'
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stdout.Trim() | Should -BeExactly '{}'
        $result.Stderr | Should -BeNullOrEmpty
        (Get-FileHash -LiteralPath $path).Hash | Should -Be $before.Hash
    }

    It 'AC-314 does not scan an existing outside-workspace target containing a credential' {
        $workspace = Join-Path $TestDrive 'workspace'
        $outside = Join-Path $TestDrive 'outside.txt'
        New-Item -ItemType Directory -Path $workspace -Force | Out-Null
        Set-Content -LiteralPath $outside -Value ('github_pat_' + ('G' * 82))
        $result = Invoke-AdvisorEvent -Workspace $workspace -Path $outside
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stdout.Trim() | Should -BeExactly '{}'
        $result.Stderr | Should -BeNullOrEmpty
        $result.Stdout | Should -Not -Match 'github_pat_|permissionDecision'
    }

    It 'AC-314 does not follow a reparse point for secret scanning' {
        $workspace = Join-Path $TestDrive 'workspace'
        $outside = Join-Path $TestDrive 'outside'
        New-Item -ItemType Directory -Path $workspace, $outside -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $outside 'secret.txt') -Value ('AWS_KEY=AKIA' + ('Z' * 16))
        $junction = Join-Path $workspace 'linked'
        New-Item -ItemType Junction -Path $junction -Target $outside | Out-Null
        try {
            $result = Invoke-AdvisorEvent -Workspace $workspace -Path 'linked\secret.txt'
            $result.ExitCode | Should -Be 0 -Because $result.Stderr
            $result.Stdout.Trim() | Should -BeExactly '{}'
            $result.Stderr | Should -BeNullOrEmpty
        }
        finally {
            Remove-Item -LiteralPath $junction -Force -ErrorAction SilentlyContinue
        }
    }

    It 'AC-314 skips oversized supported text files containing credentials' {
        $path = Join-Path $TestDrive 'oversized.txt'
        [System.IO.File]::WriteAllText(
            $path,
            (('x' * 131044) + "`nAWS_KEY=AKIA" + ('Z' * 16)),
            [System.Text.UTF8Encoding]::new($false)
        )
        $before = Get-FileHash -LiteralPath $path
        $result = Invoke-AdvisorEvent -Workspace $TestDrive -Path 'oversized.txt'
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stdout.Trim() | Should -BeExactly '{}'
        $result.Stderr | Should -BeNullOrEmpty
        (Get-FileHash -LiteralPath $path).Hash | Should -Be $before.Hash
    }

    It 'AC-314 skips invalid UTF-8 supported text files containing credential bytes' {
        $path = Join-Path $TestDrive 'invalid.txt'
        [System.IO.File]::WriteAllBytes($path, [byte[]]@(255,254,103,105,116,104,117,98,95,112,97,116,95))
        $before = Get-FileHash -LiteralPath $path
        $result = Invoke-AdvisorEvent -Workspace $TestDrive -Path 'invalid.txt'
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stdout.Trim() | Should -BeExactly '{}'
        $result.Stderr | Should -BeNullOrEmpty
        (Get-FileHash -LiteralPath $path).Hash | Should -Be $before.Hash
    }

    It 'AC-311 detects synthetic private-key headers without leaking source content' {
        $path = Join-Path $TestDrive 'private.pem'
        Set-Content -LiteralPath $path -Value @'
-----BEGIN PRIVATE KEY-----
synthetic-secret-value
-----END PRIVATE KEY-----
'@
        $before = Get-FileHash -LiteralPath $path
        $result = Invoke-AdvisorEvent -Workspace $TestDrive -Path 'private.pem'

        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stderr | Should -BeNullOrEmpty
        ($result.Stdout | ConvertFrom-Json -AsHashtable)['additionalContext'] | Should -BeExactly (
            'core.changed-file-secrets: Potential credential detected in edited file. Review the change before committing.'
        )
        $result.Stdout.Contains('synthetic-secret-value') | Should -BeFalse
        (Get-FileHash -LiteralPath $path).Hash | Should -Be $before.Hash
    }

    It 'AC-311 detects synthetic AWS-style and GitHub token values' -ForEach @(
        @{ Name = 'AWS'; File = 'aws.txt'; Text = 'AWS_KEY=AKIA' + ('Z' * 16) }
        @{ Name = 'GitHub fine-grained'; File = 'github.txt'; Text = 'token=github_pat_' + ('A' * 82) }
        @{ Name = 'GitHub classic'; File = 'github.txt'; Text = 'token=ghp_' + ('A' * 36) }
    ) {
        $path = Join-Path $TestDrive $File
        Set-Content -LiteralPath $path -Value $Text
        $result = Invoke-AdvisorEvent -Workspace $TestDrive -Path $File

        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stderr | Should -BeNullOrEmpty
        ($result.Stdout | ConvertFrom-Json -AsHashtable)['additionalContext'] | Should -BeExactly (
            'core.changed-file-secrets: Potential credential detected in edited file. Review the change before committing.'
        )
        $result.Stdout | Should -Not -Match 'AKIA[A-Z0-9]{16}|github_pat_|ghp_'
    }

    It 'AC-311 ignores ordinary source, placeholders, and documentation examples' -ForEach @(
        @{ File = 'clean.ps1'; Text = 'Write-Output "hello"' }
        @{ File = 'clean.json'; Text = '{"token":"<your-token-here>","key":"changeme"}' }
        @{ File = 'example.md'; Text = 'Example AWS key: AKIAIOSFODNN7EXAMPLE (not a credential)' }
        @{ File = 'example.md'; Text = 'Documentation example: github_pat_0000000000000000000000000000000000000000000000000000' }
        @{ File = 'example.txt'; Text = '-----BEGIN PRIVATE KEY-----`n<redacted private-key example>`n-----END PRIVATE KEY-----' }
    ) {
        $path = Join-Path $TestDrive $File
        Set-Content -LiteralPath $path -Value $Text
        $result = Invoke-AdvisorEvent -Workspace $TestDrive -Path $File

        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stderr | Should -BeNullOrEmpty
        $result.Stdout.Trim() | Should -BeExactly '{}'
    }

    It 'AC-311 skips binary, invalid UTF-8, oversized, and unsupported event inputs' -ForEach @(
        @{ Name = 'binary'; Bytes = [byte[]]@(0,1,2,3,255); Path = 'binary.bin'; Size = $null }
        @{ Name = 'invalid UTF-8'; Bytes = [byte[]]@(255,254,123,0); Path = 'invalid.txt'; Size = $null }
        @{ Name = 'oversized'; Bytes = $null; Path = 'oversized.txt'; Size = 131073 }
    ) {
        $path = Join-Path $TestDrive $Path
        if ($null -ne $Bytes) {
            [System.IO.File]::WriteAllBytes($path, $Bytes)
        }
        else {
            [System.IO.File]::WriteAllText($path, ('x' * $Size), [System.Text.UTF8Encoding]::new($false))
        }
        $before = Get-FileHash -LiteralPath $path
        $result = Invoke-AdvisorEvent -Workspace $TestDrive -Path $Path

        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stdout.Trim() | Should -BeExactly '{}'
        $result.Stderr | Should -BeNullOrEmpty
        (Get-FileHash -LiteralPath $path).Hash | Should -Be $before.Hash
    }

    It 'AC-311 does not scan outside the workspace or make permission decisions' {
        $outside = Join-Path $TestDrive 'outside.txt'
        Set-Content -LiteralPath $outside -Value ('github_pat_' + ('A' * 82))
        $result = Invoke-AdvisorEvent -Workspace (Join-Path $TestDrive 'workspace') -Path '..\outside.txt'

        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stdout.Trim() | Should -BeExactly '{}'
        $result.Stderr | Should -BeNullOrEmpty
        $result.Stdout | Should -Not -Match 'permissionDecision|deny|allow|github_pat_|A{82}'
    }

    It 'AC-311 preserves existing findings and emits the secret warning once' {
        $path = Join-Path $TestDrive 'ordered.ps1'
        Set-Content -LiteralPath $path -Value ("if (`nAWS_KEY=AKIA" + ('Z' * 16))
        $before = Get-FileHash -LiteralPath $path
        $result = Invoke-AdvisorEvent -Workspace $TestDrive -Path 'ordered.ps1'
        $output = $result.Stdout | ConvertFrom-Json -AsHashtable

        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $output['additionalContext'] | Should -BeExactly (@(
            'core.changed-file-syntax: PowerShell syntax errors detected in the edited file; review editor diagnostics.'
            'core.changed-file-secrets: Potential credential detected in edited file. Review the change before committing.'
        ) -join "`n")
        @($output.Keys) | Should -Be @('additionalContext')
        $result.Stdout | Should -Not -Match 'AKIA[A-Z0-9]{16}'
        (Get-FileHash -LiteralPath $path).Hash | Should -Be $before.Hash
    }

    It 'AC-310 evaluates frozen <Case.classification> case <Case.id>' -ForEach $script:EvaluationCases {
        $workspace = Join-Path $TestDrive $Case['id']
        $path = Join-Path $workspace $Case['path']
        New-Item -ItemType Directory -Path (Split-Path $path) -Force | Out-Null
        [System.IO.File]::WriteAllText($path, $Case['content'], [System.Text.UTF8Encoding]::new($false))
        $hash = (Get-FileHash -LiteralPath $path).Hash
        $result = Invoke-AdvisorEvent -Workspace $workspace -Path $path -Tool $Case['tool']
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stderr | Should -BeNullOrEmpty
        $actual = $result.Stdout | ConvertFrom-Json -AsHashtable
        $actualContext = $actual['additionalContext']
        $qualityLines = @()
        $legacyLines = @()
        if ($null -ne $actualContext) {
            $lines = @($actualContext -split "`n")
            $qualityLines = @($lines | Where-Object { $_ -ceq $script:QualityMessage })
            $legacyLines = @($lines | Where-Object { $_ -cne $script:QualityMessage })
        }
        $legacyContext = if ($legacyLines.Count -gt 0) { $legacyLines -join "`n" } else { $null }
        $legacyContext | Should -BeExactly $Case['expectedContext']
        $qualityLines.Count | Should -BeLessOrEqual 1
        $actual.Count | Should -Be ([int]($null -ne $actualContext))
        (Get-FileHash -LiteralPath $path).Hash | Should -Be $hash
    }

    It 'AC-308 keeps concurrent invocations independent' {
        $path = Join-Path $TestDrive 'concurrent.json'
        Set-Content -LiteralPath $path -Value '{'
        $raw = @{
            sessionId = 'x'; timestamp = 1; cwd = $TestDrive; toolName = 'edit'
            toolArgs = @{ path = $path }; toolResult = @{ resultType = 'success' }
        } | ConvertTo-Json -Depth 5 -Compress
        $helper = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\HookTestHelpers.ps1')).Path
        $target = $script:Advisor
        $working = $TestDrive
        $responses = @(1..3 | ForEach-Object -Parallel {
            . $using:helper
            Invoke-TestHook -Mode '-File' -Target $using:target -Payload $using:raw -WorkingDirectory $using:working
        } -ThrottleLimit 3)
        $responses.Count | Should -Be 3
        foreach ($result in $responses) {
            $result.ExitCode | Should -Be 0 -Because $result.Stderr
            $result.Stderr | Should -BeNullOrEmpty
            ($result.Stdout | ConvertFrom-Json -AsHashtable)['additionalContext'] | Should -BeExactly (
                'core.changed-file-syntax: JSON syntax errors detected in the edited file; review editor diagnostics.'
            )
        }
    }

    Context 'apply_patch, the edit tool some models use in VS Code' {
        BeforeAll {
            $script:SyntaxMessage = 'core.changed-file-syntax: JSON syntax errors detected in the edited file; review editor diagnostics.'
            $script:SecretMessage = 'core.changed-file-secrets: Potential credential detected in edited file. Review the change before committing.'

            function Invoke-PatchEvent {
                param([Parameter(Mandatory)][string]$Workspace, [Parameter(Mandatory)][object]$Arguments, [string]$ResultType = 'success')
                Invoke-AdvisorInProcess -Payload (@{
                        sessionId = 'x'; timestamp = 1; cwd = $Workspace; toolName = 'apply_patch'; toolArgs = $Arguments
                        toolResult = @{ resultType = $ResultType; textResultForLlm = '' }
                    } | ConvertTo-Json -Depth 5 -Compress)
            }

            function Initialize-PatchWorkspace {
                param([string]$Name, [hashtable]$Files)
                $workspace = Join-Path $TestDrive $Name
                New-Item -ItemType Directory -Path $workspace -Force | Out-Null
                foreach ($file in $Files.Keys) { [System.IO.File]::WriteAllText((Join-Path $workspace $file), $Files[$file]) }
                $workspace
            }
        }

        It 'checks the file named by <Name>' -ForEach @(
            @{ Name = 'an update'; Patch = "*** Begin Patch`n*** Update File: bad.json`n@@`n-a`n+{`n*** End Patch`n" }
            @{ Name = 'an added file'; Patch = "*** Begin Patch`n*** Add File: bad.json`n+{`n*** End Patch`n" }
            @{ Name = 'CRLF line ends'; Patch = "*** Begin Patch`r`n*** Update File: bad.json`r`n@@`r`n+{`r`n*** End Patch`r`n" }
            @{ Name = 'the new name of a moved file'; Patch = "*** Begin Patch`n*** Update File: old.json`n*** Move to: bad.json`n@@`n+{`n*** End Patch`n" }
        ) {
            $workspace = Initialize-PatchWorkspace -Name 'patch-one' -Files @{ 'bad.json' = '{' }
            foreach ($arguments in $Patch, @{ input = $Patch }, (@{ input = $Patch } | ConvertTo-Json -Compress)) {
                $result = Invoke-PatchEvent -Workspace $workspace -Arguments $arguments
                $result.ExitCode | Should -Be 0 -Because $result.Stderr
                $result.Stderr | Should -BeNullOrEmpty
                ($result.Stdout | ConvertFrom-Json -AsHashtable)['additionalContext'] | Should -BeExactly $script:SyntaxMessage
            }
        }

        It 'accepts an absolute path, as VS Code sends it' {
            $workspace = Initialize-PatchWorkspace -Name 'patch-absolute' -Files @{ 'bad.json' = '{' }
            $result = Invoke-PatchEvent -Workspace $workspace -Arguments "*** Begin Patch`n*** Update File: $workspace\bad.json`n@@`n+{`n*** End Patch`n"
            ($result.Stdout | ConvertFrom-Json -AsHashtable)['additionalContext'] | Should -BeExactly $script:SyntaxMessage
        }

        It 'reports each kind of finding once for a patch with several files, and says so' {
            $workspace = Initialize-PatchWorkspace -Name 'patch-many' -Files @{
                'a.json' = '{'; 'b.json' = '{'; 'c.txt' = 'AKIA' + ('Z' * 16); 'd.txt' = 'ordinary'
            }
            $patch = "*** Begin Patch`n" + (('a.json', 'b.json', 'c.txt', 'd.txt' | ForEach-Object { "*** Update File: $_`n@@`n+x`n" }) -join '') + '*** End Patch'
            $result = Invoke-PatchEvent -Workspace $workspace -Arguments $patch
            @(($result.Stdout | ConvertFrom-Json -AsHashtable)['additionalContext'] -split "`n") | Should -Be @(
                'This patch changed 4 files; each message below is about one or more of them.', $script:SyntaxMessage, $script:SecretMessage)
        }

        It 'still reports the other files when one cannot be read' {
            $workspace = Initialize-PatchWorkspace -Name 'patch-locked' -Files @{ 'locked.json' = '{}'; 'bad.json' = '{' }
            $lock = [System.IO.File]::Open((Join-Path $workspace 'locked.json'), 'Open', 'ReadWrite', 'None')
            try {
                $result = Invoke-PatchEvent -Workspace $workspace -Arguments "*** Begin Patch`n*** Update File: locked.json`n@@`n+x`n*** Update File: bad.json`n@@`n+x`n*** End Patch"
            }
            finally { $lock.Dispose() }
            $result.ExitCode | Should -Be 0
            $result.Stdout | Should -Match 'core\.changed-file-syntax'
            $result.Stderr.Trim() | Should -BeExactly 'The Agent Guild file advisors: unable to inspect a local workspace entry.'
        }

        It 'checks eight files and reports that more were left out' {
            $workspace = Initialize-PatchWorkspace -Name 'patch-limit' -Files @{ 'bad.json' = '{' }
            $names = @(1..8 | ForEach-Object { "$_.txt" }) + 'bad.json'
            $patch = "*** Begin Patch`n" + (($names | ForEach-Object { "*** Add File: $_`n+x`n" }) -join '') + '*** End Patch'
            $result = Invoke-PatchEvent -Workspace $workspace -Arguments $patch
            $result.Stdout.Trim() | Should -BeExactly '{}'
            $result.Stderr.Trim() | Should -BeExactly 'The Agent Guild file advisors: inspection limit reached; some checks were not run.'
        }

        It 'returns nothing for <Name>' -ForEach @(
            @{ Name = 'a deleted file'; Patch = "*** Begin Patch`n*** Delete File: bad.json`n*** End Patch"; ResultType = 'success' }
            @{ Name = 'a failed patch'; Patch = "*** Begin Patch`n*** Update File: bad.json`n*** End Patch"; ResultType = 'failure' }
            @{ Name = 'a header inside the content'; Patch = "*** Begin Patch`n*** Add File: ok.txt`n+*** Update File: bad.json`n*** End Patch"; ResultType = 'success' }
            @{ Name = 'a path outside the workspace'; Patch = "*** Begin Patch`n*** Update File: ..\outside.json`n*** End Patch"; ResultType = 'success' }
            @{ Name = 'text that is not a patch'; Patch = 'bad.json'; ResultType = 'success' }
            @{ Name = 'an empty patch'; Patch = ''; ResultType = 'success' }
            @{ Name = 'a number'; Patch = 7; ResultType = 'success' }
        ) {
            $workspace = Initialize-PatchWorkspace -Name 'patch-none' -Files @{ 'bad.json' = '{'; 'ok.txt' = 'ok' }
            [System.IO.File]::WriteAllText((Join-Path $TestDrive 'outside.json'), '{')
            $result = Invoke-PatchEvent -Workspace $workspace -Arguments $Patch -ResultType $ResultType
            $result.ExitCode | Should -Be 0 -Because $result.Stderr
            $result.Stdout.Trim() | Should -BeExactly '{}'
            $result.Stderr | Should -BeNullOrEmpty
        }
    }

    It 'AC-302 leaves unsupported argument shapes and failed edits unchanged: <Arguments>' -ForEach @(
        @{ Arguments = '[]'; ResultType = 'success' }
        @{ Arguments = '[{"path":"broken.ps1"}]'; ResultType = 'success' }
        @{ Arguments = '{"file_path":"broken.ps1"}'; ResultType = 'success' }
        @{ Arguments = '{"path":null}'; ResultType = 'success' }
        @{ Arguments = '{"path":7}'; ResultType = 'success' }
        @{ Arguments = '"not-json"'; ResultType = 'success' }
        @{ Arguments = '{"path":"broken.ps1"}'; ResultType = 'failure' }
    ) {
        Set-Content -LiteralPath (Join-Path $TestDrive 'broken.ps1') -Value 'if ('
        $raw = '{"sessionId":"x","timestamp":1,"cwd":' + ($TestDrive | ConvertTo-Json -Compress) +
            ',"toolName":"edit","toolArgs":' + $Arguments + ',"toolResult":{"resultType":"' + $ResultType + '"}}'
        $result = Invoke-TestHook -Mode '-File' -Target $script:Advisor -Payload $raw -WorkingDirectory $TestDrive
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stdout.Trim() | Should -BeExactly '{}'
        $result.Stderr | Should -BeNullOrEmpty
    }

    It 'AC-307 supports only workspaces through exactly 64 components: <Depth>' -ForEach @(
        @{ Depth = 64; Expected = 'core.changed-file-syntax: JSON syntax errors detected in the edited file; review editor diagnostics.' }
        @{ Depth = 65; Expected = $null }
    ) {
        $root = [System.IO.Path]::GetPathRoot($TestDrive)
        $baseDepth = $TestDrive.Substring($root.Length).Split([char]'\',
            [System.StringSplitOptions]::RemoveEmptyEntries).Count
        $workspace = $TestDrive
        for ($i = $baseDepth; $i -lt $Depth; $i++) { $workspace = Join-Path $workspace 'd' }
        New-Item -ItemType Directory -Path $workspace -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $workspace 'depth.json') -Value '{'
        $result = Invoke-AdvisorEvent -Workspace $workspace -Path 'depth.json'
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stderr | Should -BeNullOrEmpty
        ($result.Stdout | ConvertFrom-Json -AsHashtable)['additionalContext'] | Should -BeExactly $Expected
    }

    It 'AC-307 sanitizes expected and unexpected metadata errors: <Kind>' -ForEach @(
        @{ Kind = 'denied'; Code = 0; Output = '{}'; Diagnostic = 'The Agent Guild file advisors: unable to inspect a local workspace entry.' }
        @{ Kind = 'unexpected'; Code = 1; Output = ''; Diagnostic = 'The Agent Guild file advisors: unexpected inspection failure.' }
    ) {
        $driver = Join-Path $TestDrive 'filesystem-driver.ps1'
        Set-Content -LiteralPath $driver -Value @'
function Get-Item {
    [CmdletBinding()]
    param([string]$LiteralPath, [switch]$Force)
    if ($LiteralPath -eq $env:MM_TEST_BLOCKED_PATH) {
        if ($env:MM_TEST_ERROR_KIND -eq 'denied') {
            throw [System.UnauthorizedAccessException]::new('synthetic-private-marker')
        }
        throw [System.InvalidOperationException]::new('synthetic-private-marker')
    }
    Microsoft.PowerShell.Management\Get-Item @PSBoundParameters
}
$LASTEXITCODE = 0
& $env:MM_TEST_HOOK_TARGET
exit $LASTEXITCODE
'@
        $path = Join-Path $TestDrive 'metadata.json'
        Set-Content -LiteralPath $path -Value '{'
        $raw = @{
            sessionId = 'x'; timestamp = 1; cwd = $TestDrive; toolName = 'edit'
            toolArgs = @{ path = $path }; toolResult = @{ resultType = 'success' }
        } | ConvertTo-Json -Depth 5 -Compress
        $result = Invoke-TestHook -Mode '-File' -Target $driver -Payload $raw -WorkingDirectory $TestDrive `
            -Environment @{ MM_TEST_HOOK_TARGET = $script:Advisor; MM_TEST_BLOCKED_PATH = $path; MM_TEST_ERROR_KIND = $Kind }
        $result.ExitCode | Should -Be $Code
        $result.Stdout.Trim() | Should -BeExactly $Output
        $result.Stderr.TrimEnd() | Should -BeExactly $Diagnostic
        $result.Stderr.Contains('synthetic-private-marker') | Should -BeFalse
    }

    It 'AC-303 accepts deep legal JSON rather than mistaking a parser default for a syntax error' {
        Set-Content -LiteralPath (Join-Path $TestDrive 'deep.json') -Value (('[' * 1100) + '0' + (']' * 1100))
        $result = Invoke-AdvisorEvent -Workspace $TestDrive -Path 'deep.json'
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stderr | Should -BeNullOrEmpty
        $result.Stdout.Trim() | Should -BeExactly '{}'
    }

    It 'AC-303 rejects strict JSON comments and trailing commas: <Json>' -ForEach @(
        @{ Json = '{"value":1,}' }, @{ Json = '{"value":/* example */1}' }
    ) {
        Set-Content -LiteralPath (Join-Path $TestDrive 'strict.json') -Value $Json
        $result = Invoke-AdvisorEvent -Workspace $TestDrive -Path 'strict.json'
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        ($result.Stdout | ConvertFrom-Json -AsHashtable)['additionalContext'] | Should -BeExactly (
            'core.changed-file-syntax: JSON syntax errors detected in the edited file; review editor diagnostics.'
        )
    }

    It 'AC-303 accepts comments and trailing commas in <Path>' -ForEach @(
        @{ Path = 'tsconfig.json' }, @{ Path = 'tsconfig.build.json' }, @{ Path = 'appsettings.Development.json' }, @{ Path = 'settings.jsonc' }
        @{ Path = '.vscode/settings.json' }, @{ Path = '.devcontainer/devcontainer.json' }
    ) {
        $file = Join-Path $TestDrive $Path
        $null = New-Item -ItemType Directory -Path (Split-Path $file) -Force
        Set-Content -LiteralPath $file -Value "{ // why`n  `"value`": /* one */ 1,`n}"
        (Invoke-AdvisorEvent -Workspace $TestDrive -Path $Path).Stdout.Trim() | Should -BeExactly '{}'
        Set-Content -LiteralPath $file -Value '{ "value": 1'
        (Invoke-AdvisorEvent -Workspace $TestDrive -Path $Path).Stdout | Should -BeLike '*JSON syntax errors detected*'
    }

    It 'AC-311 scans <Path> for credentials' -ForEach @(
        @{ Path = '.env.local' }, @{ Path = '.envrc' }, @{ Path = 'Startup.cs' }, @{ Path = 'seed.sql' }, @{ Path = 'web.config' }, @{ Path = 'deploy.sh' }
        @{ Path = 'main.tf' }, @{ Path = 'config.toml' }, @{ Path = 'notes.ipynb' }
    ) {
        Set-Content -LiteralPath (Join-Path $TestDrive $Path) -Value ('x = AKIA' + ('Z' * 16))
        (Invoke-AdvisorEvent -Workspace $TestDrive -Path $Path).Stdout | Should -BeLike '*core.changed-file-secrets*'
    }

    It 'AC-311 finds <Name>' -ForEach @(
        @{ Name = 'a SQL Server password'; Text = 'var c = "Server=s;Database=d;User Id=u;Password=zz-Synthetic-1;Encrypt=true";' }
        @{ Name = 'an ODBC password'; Text = 'Driver={ODBC Driver 18 for SQL Server};Server=s;Uid=u;Pwd=zz-Synthetic-1' }
        @{ Name = 'an Azure storage key'; Text = 'DefaultEndpointsProtocol=https;AccountName=a;AccountKey=' + ('Zz1+' * 21) + 'Zz==' }
    ) {
        Set-Content -LiteralPath (Join-Path $TestDrive 'found.cs') -Value $Text
        $result = Invoke-AdvisorEvent -Workspace $TestDrive -Path 'found.cs'
        $result.Stdout | Should -BeLike '*core.changed-file-secrets*'
        $result.Stdout | Should -Not -Match 'Synthetic|Zz1'
    }

    It 'AC-311 leaves <Text> alone' -ForEach @(
        @{ Text = 'Server=s;Database=d;Trusted_Connection=yes' }, @{ Text = 'Server=s;Database=d;User Id=u;Password=<password>;' }
        @{ Text = '$"Server={s};User Id={u};Password={password};"' }, @{ Text = '"Server=s;User Id=u;Password=" + password' }
        @{ Text = 'Server=s;Uid=u;Pwd=${DB_PASSWORD}' }, @{ Text = 'Server=s;User Id=u;Password=********;' }
        @{ Text = 'Server=s;User Id=u;Password=your-password-here' }, @{ Text = 'if (password == null) return; // Password=required' }
        # The public key of the local storage emulator.
        @{ Text = 'AccountKey=Eby8vdM02xNOcqFlqUwJPLlmEtlCDXJ1OUzFT50uSRZ6IFsuFq2UVErCz4I6tq/K1SZFPTOtr/KBHBeksoGMGw==' }
    ) {
        Set-Content -LiteralPath (Join-Path $TestDrive 'quiet.cs') -Value $Text
        (Invoke-AdvisorEvent -Workspace $TestDrive -Path 'quiet.cs').Stdout.Trim() | Should -BeExactly '{}'
    }

    It 'AC-304 maps reverse hook tests and skill documentation: <Relative>' -ForEach @(
        @{ Relative = 'tests\hooks\reverse\sample.Tests.ps1'; Companion = 'hooks\reverse\sample.ps1'; Content = '' }
        @{ Relative = 'skills\sample\SKILL.md'; Companion = 'skills\sample\README.md'; Content = "---`nname: sample`ndescription: Sample.`n---" }
    ) {
        $path = Join-Path $TestDrive $Relative
        $companionPath = Join-Path $TestDrive $Companion
        New-Item -ItemType Directory -Path (Split-Path $path), (Split-Path $companionPath) -Force | Out-Null
        Set-Content -LiteralPath $path, $companionPath -Value $Content
        $result = Invoke-AdvisorEvent -Workspace $TestDrive -Path $Relative
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stderr | Should -BeNullOrEmpty
        ($result.Stdout | ConvertFrom-Json -AsHashtable)['additionalContext'] | Should -BeExactly (
            'core.related-files: An existing companion file may need review after this edit; update it only if behavior or documentation changed.'
        )
    }

    It 'AC-305 resolves literal Unicode paths and counts repeated link targets once' {
        $leaf = 'guide [literal] ' + [char]0x03BB + '.md'
        Set-Content -LiteralPath (Join-Path $TestDrive $leaf) -Value '# Existing'
        $url = [System.Uri]::EscapeDataString($leaf)
        Set-Content -LiteralPath (Join-Path $TestDrive 'unicode.md') -Value (("[guide]($url#missing)`n`n") * 12)
        $result = Invoke-AdvisorEvent -Workspace $TestDrive -Path 'unicode.md'
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stderr | Should -BeNullOrEmpty
        $result.Stdout.Trim() | Should -BeExactly '{}'
    }

    It 'AC-306 emits syntax only for malformed registration JSON' {
        New-Item -ItemType Directory -Path (Join-Path $TestDrive '.github\hooks') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $TestDrive '.github\hooks\malformed.json') -Value '{'
        $result = Invoke-AdvisorEvent -Workspace $TestDrive -Path '.github\hooks\malformed.json'
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stderr | Should -BeNullOrEmpty
        ($result.Stdout | ConvertFrom-Json -AsHashtable)['additionalContext'] | Should -BeExactly (
            'core.changed-file-syntax: JSON syntax errors detected in the edited file; review editor diagnostics.'
        )
    }

    It 'AC-307 enforces the exact decoded event ceiling: <Size>' -ForEach @(
        @{ Size = 1048576; ErrorText = '' }
        @{ Size = 1048577; ErrorText = 'The Agent Guild file advisors: invalid postToolUse event.' }
    ) {
        $prefix = '{"sessionId":"x","timestamp":1,"cwd":"fixture","toolName":"view","toolArgs":{},"toolResult":{"resultType":"success"},"padding":"'
        $raw = $prefix + ('x' * ($Size - $prefix.Length - 2)) + '"}'
        $raw.Length | Should -Be $Size
        $result = Invoke-TestHook -Mode '-File' -Target $script:Advisor -Payload $raw -WorkingDirectory $TestDrive
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stdout.Trim() | Should -BeExactly '{}'
        $result.Stderr.TrimEnd() | Should -BeExactly $ErrorText
    }

    It 'AC-307 inspects exactly the file byte ceiling and ignores larger files: <Size>' -ForEach @(
        @{ Size = 131072; Expected = 'core.changed-file-syntax: JSON syntax errors detected in the edited file; review editor diagnostics.' }
        @{ Size = 131073; Expected = $null }
    ) {
        [System.IO.File]::WriteAllText((Join-Path $TestDrive 'size.json'), (' ' * ($Size - 1)) + '{',
            [System.Text.UTF8Encoding]::new($false))
        $result = Invoke-AdvisorEvent -Workspace $TestDrive -Path 'size.json'
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stderr | Should -BeNullOrEmpty
        ($result.Stdout | ConvertFrom-Json -AsHashtable)['additionalContext'] | Should -BeExactly $Expected
    }

    It 'AC-307 reports truncation only above eight eligible distinct link targets: <Count>' -ForEach @(
        @{ Count = 8; ErrorText = '' }
        @{ Count = 9; ErrorText = 'The Agent Guild file advisors: inspection limit reached; some checks were not run.' }
    ) {
        $markdown = (1..$Count | ForEach-Object { "[link](missing$_.md)" }) -join "`n`n"
        Set-Content -LiteralPath (Join-Path $TestDrive 'limits.md') -Value $markdown
        $result = Invoke-AdvisorEvent -Workspace $TestDrive -Path 'limits.md'
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stderr.TrimEnd() | Should -BeExactly $ErrorText
        ($result.Stdout | ConvertFrom-Json -AsHashtable)['additionalContext'] |
            Should -BeExactly 'core.local-links: A local Markdown link target is missing; review links in the edited document.'
    }

    It 'AC-307 bounds Markdown content-node traversal: <Paragraphs> paragraphs' -ForEach @(
        @{ Paragraphs = 1365; ErrorText = '' }
        @{ Paragraphs = 1366; ErrorText = 'The Agent Guild file advisors: inspection limit reached; some checks were not run.' }
    ) {
        Set-Content -LiteralPath (Join-Path $TestDrive 'nodes.md') -Value ("word`n`n" * $Paragraphs)
        $result = Invoke-AdvisorEvent -Workspace $TestDrive -Path 'nodes.md'
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stdout.Trim() | Should -BeExactly '{}'
        $result.Stderr.TrimEnd() | Should -BeExactly $ErrorText
    }

    It 'AC-307 leaves unsupported path forms unassessed: <Path>' -ForEach @(
        @{ Path = '..\outside.ps1' }, @{ Path = '\\server\share\file.ps1' }
        @{ Path = '\\?\C:\file.ps1' }, @{ Path = '\\.\C:\file.ps1' }
        @{ Path = 'example.ps1:stream' }, @{ Path = 'C:example.ps1' }
        @{ Path = '\example.ps1' }, @{ Path = '.' }, @{ Path = 'missing.ps1' }
    ) {
        $result = Invoke-AdvisorEvent -Workspace $TestDrive -Path $Path
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stdout.Trim() | Should -BeExactly '{}'
        $result.Stderr | Should -BeNullOrEmpty
    }

    It 'AC-307 does not follow a linked file ancestor, companion, or Markdown target' {
        $workspace = Join-Path $TestDrive 'workspace'
        $outside = Join-Path $TestDrive 'outside'
        New-Item -ItemType Directory -Path $workspace, $outside -Force | Out-Null
        $linked = Join-Path $workspace 'linked'
        $hooksJunction = Join-Path $workspace 'tests\hooks'
        try {
            Set-Content -LiteralPath (Join-Path $outside 'broken.ps1') -Value 'if ('
            New-Item -ItemType Junction -Path $linked -Target $outside | Out-Null
            Set-Content -LiteralPath (Join-Path $workspace 'links.md') -Value '[linked](linked/absent.md)'
            $runtime = Join-Path $workspace 'hooks\linked-test\example.ps1'
            New-Item -ItemType Directory -Path (Split-Path $runtime), (Join-Path $workspace 'tests'),
                (Join-Path $outside 'linked-test') -Force | Out-Null
            Set-Content -LiteralPath $runtime -Value "'valid'"
            Set-Content -LiteralPath (Join-Path $outside 'linked-test\example.Tests.ps1') -Value "'sensitive companion'"
            New-Item -ItemType Junction -Path $hooksJunction -Target $outside | Out-Null
            $scriptResult = Invoke-AdvisorEvent -Workspace $workspace -Path 'linked\broken.ps1'
            $linkResult = Invoke-AdvisorEvent -Workspace $workspace -Path 'links.md'
            $companionResult = Invoke-AdvisorEvent -Workspace $workspace -Path $runtime
            $workspaceResult = Invoke-AdvisorEvent -Workspace $linked -Path 'broken.ps1'
            foreach ($result in @($scriptResult, $linkResult, $companionResult, $workspaceResult)) {
                $result.ExitCode | Should -Be 0 -Because $result.Stderr
                $result.Stdout.Trim() | Should -BeExactly '{}'
                $result.Stderr | Should -BeNullOrEmpty
            }
        }
        finally {
            Remove-Item -LiteralPath $hooksJunction -Force -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath $linked -Force -ErrorAction SilentlyContinue
        }
    }

    It 'AC-307 supports UTF-8 BOM but leaves invalid UTF-8 unassessed: <Encoding>' -ForEach @(
        @{ Encoding = 'BOM'; Bytes = [byte[]]@(239,187,191,123); Expected = 'core.changed-file-syntax: JSON syntax errors detected in the edited file; review editor diagnostics.' }
        @{ Encoding = 'invalid UTF-8'; Bytes = [byte[]]@(255,254,123,0); Expected = $null }
    ) {
        [System.IO.File]::WriteAllBytes((Join-Path $TestDrive 'encoding.json'), $Bytes)
        $result = Invoke-AdvisorEvent -Workspace $TestDrive -Path 'encoding.json'
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stderr | Should -BeNullOrEmpty
        ($result.Stdout | ConvertFrom-Json -AsHashtable)['additionalContext'] | Should -BeExactly $Expected
    }

    It 'AC-308 returns ordered unique findings without modifying or leaking fixture contents' {
        $runtime = Join-Path $TestDrive 'hooks\example\ordered.ps1'
        $companion = Join-Path $TestDrive 'tests\hooks\example\ordered.Tests.ps1'
        New-Item -ItemType Directory -Path (Split-Path $runtime), (Split-Path $companion) -Force | Out-Null
        Set-Content -LiteralPath $runtime -Value 'if ( # synthetic-private-marker'
        Set-Content -LiteralPath $companion -Value "'synthetic-private-marker'"
        $before = @(Get-FileHash -LiteralPath $runtime, $companion).Hash
        $result = Invoke-AdvisorEvent -Workspace $TestDrive -Path $runtime
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stderr | Should -BeNullOrEmpty
        $output = $result.Stdout | ConvertFrom-Json -AsHashtable
        @($output.Keys) | Should -Be @('additionalContext')
        $output['additionalContext'] | Should -BeExactly (@(
            'core.changed-file-syntax: PowerShell syntax errors detected in the edited file; review editor diagnostics.'
            'core.related-files: An existing companion file may need review after this edit; update it only if behavior or documentation changed.'
        ) -join "`n")
        $output['additionalContext'].Length | Should -BeLessOrEqual 2048
        $result.Stdout.Contains('synthetic-private-marker') | Should -BeFalse
        $result.Stdout.Contains($TestDrive) | Should -BeFalse
        @(Get-FileHash -LiteralPath $runtime, $companion).Hash | Should -Be $before
    }

    It 'AC-306 detects known registration constraint violations: <Name>' -ForEach @(
        @{ Name = 'root array'; Json = '[]' }
        @{ Name = 'missing version'; Json = '{"hooks":{}}' }
        @{ Name = 'wrong version'; Json = '{"version":2,"hooks":{}}' }
        @{ Name = 'string version'; Json = '{"version":"1","hooks":{}}' }
        @{ Name = 'wrong hooks shape'; Json = '{"version":1,"hooks":[]}' }
        @{ Name = 'wrong event shape'; Json = '{"version":1,"hooks":{"future":{}}}' }
        @{ Name = 'nonobject entry'; Json = '{"version":1,"hooks":{"future":[false]}}' }
        @{ Name = 'missing command'; Json = '{"version":1,"hooks":{"future":[{"type":"command"}]}}' }
        @{ Name = 'mixed exec'; Json = '{"version":1,"hooks":{"future":[{"exec":"pwsh","powershell":"example"}]}}' }
        @{ Name = 'invalid args'; Json = '{"version":1,"hooks":{"future":[{"exec":"pwsh","args":[1]}]}}' }
        @{ Name = 'invalid timeout'; Json = '{"version":1,"hooks":{"future":[{"exec":"pwsh","timeoutSec":0}]}}' }
    ) {
        New-Item -ItemType Directory -Path (Join-Path $TestDrive 'hooks') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $TestDrive 'hooks\example.json') -Value $Json
        $result = Invoke-AdvisorEvent -Workspace $TestDrive -Path 'hooks\example.json'
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stderr | Should -BeNullOrEmpty
        ($result.Stdout | ConvertFrom-Json -AsHashtable)['additionalContext'] | Should -BeExactly (
            'core.artifact-contracts: Hook registration structure needs review; expected version 1 and valid event command entries.'
        )
    }

    It 'AC-306 preserves future-compatible registrations and unrelated JSON' -ForEach @(
        @{ File = 'hooks\future.json'; Json = '{"version":1,"newField":true,"hooks":{"future":[{"exec":"pwsh","args":[],"timeoutSec":1},{"type":"future","other":1}]}}' }
        @{ File = 'hooks\numeric.json'; Json = '{"version":1.0,"hooks":{}}' }
        @{ File = 'hooks\exponent.json'; Json = '{"version":1e0,"hooks":{}}' }
        @{ File = '.github\hooks\future.json'; Json = '{"version":1,"hooks":{"future":[{"command":"example","futureField":true}]}}' }
        @{ File = 'arbitrary.json'; Json = '{"version":2,"hooks":[]}' }
        @{ File = 'hooks\nested\arbitrary.json'; Json = '{"version":2}' }
    ) {
        $path = Join-Path $TestDrive $File
        New-Item -ItemType Directory -Path (Split-Path $path) -Force | Out-Null
        Set-Content -LiteralPath $path -Value $Json
        $result = Invoke-AdvisorEvent -Workspace $TestDrive -Path $File
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stderr | Should -BeNullOrEmpty
        $result.Stdout.Trim() | Should -BeExactly '{}'
    }

    It 'AC-305 detects missing parsed local targets: <Name>' -ForEach @(
        @{ Name = 'inline'; Markdown = '[guide](missing.md)' }
        @{ Name = 'image'; Markdown = '![image](missing.png)' }
        @{ Name = 'reference'; Markdown = "[guide][ref]`n`n[ref]: missing.md" }
        @{ Name = 'nested list'; Markdown = '> - [guide](missing.md?mode=1#heading)' }
        @{ Name = 'encoded'; Markdown = '[guide](missing%20file.md)' }
    ) {
        Set-Content -LiteralPath (Join-Path $TestDrive 'guide.md') -Value $Markdown
        $result = Invoke-AdvisorEvent -Workspace $TestDrive -Path 'guide.md'
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stderr | Should -BeNullOrEmpty
        ($result.Stdout | ConvertFrom-Json -AsHashtable)['additionalContext'] |
            Should -BeExactly 'core.local-links: A local Markdown link target is missing; review links in the edited document.'
    }

    It 'AC-305 ignores harmless Markdown examples and nonlocal destinations' {
        $markdown = @'
```markdown
[example](missing.md)
```
`[example](missing.md)`
[web](https://example.invalid/missing.md)
[email](mailto:example@example.invalid)
[same file](#missing-anchor)
[query](?q=example)
[outside](../missing.md)
[root](/missing.md)
[network](//example.invalid/missing.md)
<a href="missing.md">HTML is outside scope</a>
[unresolved][not-defined]
[directory](existing/)
'@
        New-Item -ItemType Directory -Path (Join-Path $TestDrive 'existing') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $TestDrive 'examples.md') -Value $markdown
        $result = Invoke-AdvisorEvent -Workspace $TestDrive -Path 'examples.md'
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stderr | Should -BeNullOrEmpty
        $result.Stdout.Trim() | Should -BeExactly '{}'
    }

    It 'AC-304 advises only when the exact ordinary companion exists' {
        $runtime = Join-Path $TestDrive 'hooks\example\diagnostic.ps1'
        $companion = Join-Path $TestDrive 'tests\hooks\example\diagnostic.Tests.ps1'
        New-Item -ItemType Directory -Path (Split-Path $runtime), (Split-Path $companion) -Force | Out-Null
        Set-Content -LiteralPath $runtime -Value "'valid syntax'"
        $before = Invoke-AdvisorEvent -Workspace $TestDrive -Path $runtime
        $before.Stdout.Trim() | Should -BeExactly '{}'
        Set-Content -LiteralPath $companion -Value "'valid test syntax'"
        $after = Invoke-AdvisorEvent -Workspace $TestDrive -Path $runtime
        $after.ExitCode | Should -Be 0 -Because $after.Stderr
        $after.Stderr | Should -BeNullOrEmpty
        ($after.Stdout | ConvertFrom-Json -AsHashtable)['additionalContext'] | Should -BeExactly (
            'core.related-files: An existing companion file may need review after this edit; update it only if behavior or documentation changed.'
        )
    }

    It 'AC-303 detects <Name> syntax without executing edited content' -ForEach @(
        @{ Name = 'PowerShell'; File = 'broken.ps1'; Text = 'if ('; Language = 'PowerShell' }
        @{ Name = 'JSON'; File = 'broken.json'; Text = '{"synthetic-private-marker":'; Language = 'JSON' }
    ) {
        Set-Content -LiteralPath (Join-Path $TestDrive $File) -Value $Text
        $result = Invoke-AdvisorEvent -Workspace $TestDrive -Path $File
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stderr | Should -BeNullOrEmpty
        ($result.Stdout | ConvertFrom-Json -AsHashtable)['additionalContext'] |
            Should -BeExactly "core.changed-file-syntax: $Language syntax errors detected in the edited file; review editor diagnostics."
        $result.Stdout.Contains('synthetic-private-marker') | Should -BeFalse
    }

    It 'AC-302 AC-303 leaves supported valid syntax and unsupported events unchanged: <Name>' -ForEach @(
        @{ Name = 'script not executed'; File = 'safe.ps1'; Text = 'throw "synthetic-private-marker"'; Tool = 'edit' }
        @{ Name = 'JSON scalar'; File = 'scalar.json'; Text = 'false'; Tool = 'create' }
        @{ Name = 'JSON array'; File = 'array.json'; Text = '[1,2,null]'; Tool = 'edit' }
        @{ Name = 'Python syntax finding'; File = 'broken.py'; Text = 'if ('; Tool = 'edit' }
        @{ Name = 'shell command'; File = 'broken.ps1'; Text = 'if ('; Tool = 'powershell' }
        @{ Name = 'freeform patch'; File = 'broken.ps1'; Text = 'if ('; Tool = 'apply_patch' }
        @{ Name = 'read'; File = 'broken.ps1'; Text = 'if ('; Tool = 'view' }
    ) {
        Set-Content -LiteralPath (Join-Path $TestDrive $File) -Value $Text
        $result = Invoke-AdvisorEvent -Workspace $TestDrive -Path $File -Tool $Tool -StringArguments
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        if ($File -eq 'broken.py' -and $Tool -eq 'edit') {
            ($result.Stdout | ConvertFrom-Json -AsHashtable)['additionalContext'] |
                Should -BeExactly $script:QualityMessage
            $result.Stdout | Should -Not -Match 'broken\.py|if \('
        }
        else {
            $result.Stdout.Trim() | Should -BeExactly '{}'
        }
        $result.Stderr | Should -BeNullOrEmpty
    }

    It 'AC-302 reports malformed events without making a permission decision' -ForEach @(
        @{ Raw = '' }, @{ Raw = '{' }, @{ Raw = '[]' }, @{ Raw = '[{}]' }, @{ Raw = '{}' }
    ) {
        $result = Invoke-TestHook -Mode '-File' -Target $script:Advisor -Payload $Raw -WorkingDirectory $TestDrive
        $result.ExitCode | Should -Be 0
        $result.Stdout.Trim() | Should -BeExactly '{}'
        $result.Stderr.TrimEnd() | Should -BeExactly 'The Agent Guild file advisors: invalid postToolUse event.'
    }
}
