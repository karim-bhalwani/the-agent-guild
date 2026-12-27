#Requires -Version 7.2
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true

BeforeAll {
    . (Join-Path $PSScriptRoot '..\HookTestHelpers.ps1')
    $script:Advisor = Join-Path $PSScriptRoot '..\..\..\hooks\the-agent-guild-core\file-advisors.ps1'
    $script:Ruff = Get-Command ruff -CommandType Application -ErrorAction Stop |
        Where-Object { [System.IO.Path]::GetExtension($_.Source) -ieq '.exe' } |
        Select-Object -First 1
    if (-not $script:Ruff) { throw 'Tests require an approved ruff.exe on PATH.' }
    $script:RuffPath = (Split-Path -LiteralPath $script:Ruff.Source) + ';' + $env:PATH
    $script:FindingMessage = (
        'core.changed-file-quality: Python lint issues detected in edited file. ' +
        'Review Ruff findings before committing.'
    )
    $script:InconclusiveMessage = (
        'core.changed-file-quality: Ruff check could not complete; ' +
        'review the edited file manually.'
    )

    function Invoke-QualityEvent {
        [CmdletBinding()]
        param(
            [Parameter(Mandatory)][string]$Workspace,
            [string]$Path = 'sample.py',
            [hashtable]$Environment = @{},
            [ValidateRange(1, 120)][int]$TimeoutSeconds = 10
        )
        if (-not $Environment.ContainsKey('PATH')) { $Environment['PATH'] = $script:RuffPath }
        $payload = @{
            sessionId = 'synthetic'; timestamp = 1; cwd = $Workspace
            toolName = 'edit'; toolArgs = @{ path = $Path }
            toolResult = @{ resultType = 'success'; textResultForLlm = '' }
        } | ConvertTo-Json -Depth 5 -Compress
        Invoke-TestHook -Mode '-File' -Target $script:Advisor -Payload $payload `
            -WorkingDirectory $Workspace -Environment $Environment -TimeoutSeconds $TimeoutSeconds
    }

    function Initialize-QualityWorkspace {
        param([string]$Name)
        $workspace = Join-Path $TestDrive $Name
        $null = New-Item -ItemType Directory -Path $workspace -Force
        return $workspace
    }

    function Write-QualityText {
        param([string]$Workspace, [string]$Text, [string]$Name = 'sample.py')
        $path = Join-Path $Workspace $Name
        [System.IO.File]::WriteAllText($path, $Text, [System.Text.UTF8Encoding]::new($false))
        return $path
    }
}

Describe 'core.changed-file-quality' {
    It 'checks the Python files of one patch within the hook timeout' {
        $workspace = Initialize-QualityWorkspace -Name 'patch'
        $names = 1..8 | ForEach-Object { "f$_.py" }
        foreach ($name in $names) { $null = Write-QualityText -Workspace $workspace -Text "import os`n" -Name $name }
        $payload = @{
            sessionId = 'synthetic'; timestamp = 1; cwd = $workspace; toolName = 'apply_patch'
            toolArgs = "*** Begin Patch`n" + (($names | ForEach-Object { "*** Update File: $_`n@@`n+x`n" }) -join '') + '*** End Patch'
            toolResult = @{ resultType = 'success' }
        } | ConvertTo-Json -Compress
        $clock = [System.Diagnostics.Stopwatch]::StartNew()
        $result = Invoke-TestHook -Mode '-File' -Target $script:Advisor -Payload $payload -WorkingDirectory $workspace -Environment @{ PATH = $script:RuffPath }
        $clock.Elapsed.TotalSeconds | Should -BeLessThan 5
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        ($result.Stdout | ConvertFrom-Json).additionalContext | Should -Match ([regex]::Escape($script:FindingMessage))
    }

    BeforeAll {
        $tokens = $null
        $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile(
            $script:Advisor, [ref]$tokens, [ref]$errors
        )
        if ($errors.Count -gt 0) { throw 'Unable to parse the file advisor for focused unit tests.' }
        foreach ($name in @(
            'Get-RuffResultStatus', 'Invoke-RuffProcessCleanup', 'Invoke-RuffCheck'
        )) {
            $definition = $ast.Find({
                param($node)
                $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and
                    $node.Name -eq $name
            }, $true)
            . ([scriptblock]::Create($definition.Extent.Text))
        }
    }

    It 'AC-CQ-02 emits only the fixed warning for a confirmed Ruff finding' {
        $workspace = Initialize-QualityWorkspace -Name 'finding-workspace'
        $path = Write-QualityText -Workspace $workspace -Text 'import os # SYNTHETIC_QUALITY_SECRET' `
            -Name 'private-marker-sample.py'
        $before = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash

        $result = Invoke-QualityEvent -Workspace $workspace -Path 'private-marker-sample.py'

        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stderr | Should -BeNullOrEmpty
        $output = $result.Stdout | ConvertFrom-Json -AsHashtable
        $output['additionalContext'] | Should -BeExactly $script:FindingMessage
        $result.Stdout | Should -Not -Match 'F401|unused-import|private-marker|SYNTHETIC_QUALITY_SECRET|import os|permissionDecision'
        (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash | Should -Be $before
    }

    It 'AC-CQ-01 returns no advisor output for clean Python' {
        $workspace = Initialize-QualityWorkspace -Name 'clean-workspace'
        $null = Write-QualityText -Workspace $workspace -Text "value = 1`n"

        $result = Invoke-QualityEvent -Workspace $workspace

        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stderr | Should -BeNullOrEmpty
        $result.Stdout.Trim() | Should -BeExactly '{}'
    }

    It 'AC-CQ-03 warns for Python syntax errors without exposing Ruff output' {
        $workspace = Initialize-QualityWorkspace -Name 'syntax-workspace'
        $null = Write-QualityText -Workspace $workspace -Text "def broken(:`n    pass`n"

        $result = Invoke-QualityEvent -Workspace $workspace

        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stderr | Should -BeNullOrEmpty
        $output = $result.Stdout | ConvertFrom-Json -AsHashtable
        $output['additionalContext'] | Should -BeExactly $script:FindingMessage
        $result.Stdout | Should -Not -Match 'syntax|E999|broken|sample\.py'
    }

    It 'AC-CQ-04 skips unsupported extensions' {
        $workspace = Initialize-QualityWorkspace -Name 'unsupported-workspace'
        $null = Write-QualityText -Workspace $workspace -Text 'import os' -Name 'sample.txt'

        $result = Invoke-QualityEvent -Workspace $workspace -Path 'sample.txt'

        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stderr | Should -BeNullOrEmpty
        $result.Stdout.Trim() | Should -BeExactly '{}'
    }

    It 'AC-CQ-05 stays silent when Ruff is not installed' {
        $workspace = Initialize-QualityWorkspace -Name 'missing-ruff-workspace'
        $null = Write-QualityText -Workspace $workspace -Text 'import os'
        $emptyPath = Join-Path $workspace 'empty-path'
        $null = New-Item -ItemType Directory -Path $emptyPath

        $result = Invoke-QualityEvent -Workspace $workspace -Environment @{ PATH = $emptyPath }

        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stdout.Trim() | Should -BeExactly '{}'
    }

    It 'AC-CQ-05 does not execute a PATH wrapper instead of ruff.exe' {
        $workspace = Initialize-QualityWorkspace -Name 'wrapper-workspace'
        $null = Write-QualityText -Workspace $workspace -Text 'import os'
        $marker = Join-Path $workspace 'wrapper-ran'
        $wrapperPath = Join-Path $workspace 'untrusted-bin'
        $null = New-Item -ItemType Directory -Path $wrapperPath
        [System.IO.File]::WriteAllText(
            (Join-Path $wrapperPath 'ruff.cmd'), "echo ran > `"$marker`"",
            [System.Text.Encoding]::ASCII
        )

        $result = Invoke-QualityEvent -Workspace $workspace -Environment @{ PATH = $wrapperPath }

        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stdout.Trim() | Should -BeExactly '{}'
        Test-Path -LiteralPath $marker | Should -BeFalse
    }

    It 'AC-CQ-06 classifies a timed-out Ruff process as inconclusive after cleanup' {
        $workspace = Initialize-QualityWorkspace -Name 'timeout-workspace'
        $source = 'import os' + "`n" + ('#' * 131062)

        $result = Invoke-RuffCheck -Executable $script:Ruff.Source -Workspace $workspace `
            -Path (Join-Path $workspace 'sample.py') -Source $source -TimeoutMilliseconds 1

        $result['Status'] | Should -BeExactly 'INCONCLUSIVE'
        $result['CleanupFailed'] | Should -BeFalse
    }

    It 'AC-CQ-07 classifies malformed statistics as inconclusive' {
        Get-RuffResultStatus -ExitCode 1 -Stdout '{malformed' -Stderr '' `
            -Complete $true -OutputExceeded $false | Should -BeExactly 'INCONCLUSIVE'
    }

    It 'AC-CQ-08 classifies unexpected exit codes and inconsistent results as inconclusive' {
        $finding = '[{"code":"F401","name":"unused-import","count":1,"fixable":true,"fixable_count":1}]'
        Get-RuffResultStatus -ExitCode 2 -Stdout $finding -Stderr '' `
            -Complete $true -OutputExceeded $false | Should -BeExactly 'INCONCLUSIVE'
        Get-RuffResultStatus -ExitCode 1 -Stdout '[]' -Stderr '' `
            -Complete $true -OutputExceeded $false | Should -BeExactly 'INCONCLUSIVE'
        Get-RuffResultStatus -ExitCode 0 -Stdout $finding -Stderr '' `
            -Complete $true -OutputExceeded $false | Should -BeExactly 'INCONCLUSIVE'
        Get-RuffResultStatus -ExitCode 0 -Stdout '' -Stderr '' `
            -Complete $true -OutputExceeded $false | Should -BeExactly 'CLEAN'
    }

    It 'AC-CQ-08 rejects malformed statistics shapes and bounded-output overflow' {
        Get-RuffResultStatus -ExitCode 1 -Stdout '[{"code":"F401"}]' -Stderr '' `
            -Complete $true -OutputExceeded $false | Should -BeExactly 'INCONCLUSIVE'
        $missingCount = '[{"code":"F401","name":"unused-import","fixable":true,"fixable_count":1,"fixable_count":1}]'
        $actual = 'THREW'
        try {
            $actual = Get-RuffResultStatus -ExitCode 1 -Stdout $missingCount -Stderr '' `
                -Complete $true -OutputExceeded $false
        }
        catch {
            $actual = $_.Exception.GetType().Name
        }
        $actual | Should -BeExactly 'INCONCLUSIVE'
        Get-RuffResultStatus -ExitCode 0 -Stdout '[]' -Stderr '' `
            -Complete $true -OutputExceeded $false | Should -BeExactly 'INCONCLUSIVE'
        Get-RuffResultStatus -ExitCode 0 -Stdout '[]' -Stderr '' `
            -Complete $true -OutputExceeded $true | Should -BeExactly 'INCONCLUSIVE'
    }

    It 'AC-CQ-09 checks a file exactly at 128 KiB and skips one byte over' {
        $workspace = Initialize-QualityWorkspace -Name 'size-boundary-workspace'
        $path = Join-Path $workspace 'sample.py'
        $inLimit = [byte[]]::new(131072)
        [System.Array]::Fill($inLimit, [byte]32)
        [System.IO.File]::WriteAllBytes($path, $inLimit)
        $clean = Invoke-QualityEvent -Workspace $workspace
        $clean.ExitCode | Should -Be 0 -Because $clean.Stderr
        $clean.Stdout.Trim() | Should -BeExactly '{}'

        $finding = 'import os' + "`n" + ('#' * 131062)
        [System.IO.File]::WriteAllText($path, $finding, [System.Text.UTF8Encoding]::new($false))
        (Get-Item -LiteralPath $path).Length | Should -Be 131072
        $atLimitFinding = Invoke-QualityEvent -Workspace $workspace
        $atLimitFinding.ExitCode | Should -Be 0 -Because $atLimitFinding.Stderr
        $atLimitFinding.Stdout | Should -Match ([regex]::Escape($script:FindingMessage))

        $overLimit = [byte[]]::new(131073)
        [System.Array]::Fill($overLimit, [byte]32)
        [System.IO.File]::WriteAllBytes($path, $overLimit)
        $oversized = Invoke-QualityEvent -Workspace $workspace
        $oversized.ExitCode | Should -Be 0 -Because $oversized.Stderr
        $oversized.Stdout.Trim() | Should -BeExactly '{}'
    }

    It 'AC-CQ-10 skips invalid UTF-8 input' {
        $workspace = Initialize-QualityWorkspace -Name 'invalid-utf8-workspace'
        $path = Join-Path $workspace 'sample.py'
        [System.IO.File]::WriteAllBytes($path, [byte[]]@(255, 254, 0))

        $result = Invoke-QualityEvent -Workspace $workspace

        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stdout.Trim() | Should -BeExactly '{}'
    }

    It 'AC-CQ-11 skips an existing file outside the workspace' {
        $workspace = Initialize-QualityWorkspace -Name 'boundary-workspace'
        $outside = Write-QualityText -Workspace $TestDrive -Text 'import os' -Name 'outside.py'

        $result = Invoke-QualityEvent -Workspace $workspace -Path '..\outside.py'

        Test-Path -LiteralPath $outside | Should -BeTrue
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stdout.Trim() | Should -BeExactly '{}'
    }

    It 'AC-CQ-12 skips a Python file reached through a reparse point' {
        $workspace = Initialize-QualityWorkspace -Name 'reparse-workspace'
        $outside = Initialize-QualityWorkspace -Name 'reparse-target'
        $null = Write-QualityText -Workspace $outside -Text 'import os'
        $junction = Join-Path $workspace 'linked'
        $null = New-Item -ItemType Junction -Path $junction -Target $outside

        $result = Invoke-QualityEvent -Workspace $workspace -Path 'linked\sample.py'

        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stdout.Trim() | Should -BeExactly '{}'
    }

    It 'AC-CQ-13 emits fixed diagnostics only when Ruff configuration is invalid' {
        $workspace = Initialize-QualityWorkspace -Name 'bad-config-workspace'
        $null = Write-QualityText -Workspace $workspace -Text 'value = 1'
        [System.IO.File]::WriteAllText(
            (Join-Path $workspace 'ruff.toml'), 'this-is-not-a-valid-ruff-setting = true',
            [System.Text.UTF8Encoding]::new($false)
        )

        $result = Invoke-QualityEvent -Workspace $workspace

        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $output = $result.Stdout | ConvertFrom-Json -AsHashtable
        $output['additionalContext'] | Should -BeExactly $script:InconclusiveMessage
        $result.Stdout | Should -Not -Match 'ruff\.toml|this-is-not-a-valid-ruff-setting|unknown-field'
    }

    It 'AC-CQ-14 preserves source bytes and creates no Ruff cache' {
        $workspace = Initialize-QualityWorkspace -Name 'no-mutation-workspace'
        $path = Write-QualityText -Workspace $workspace -Text 'import os'
        $before = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash
        $cache = Join-Path $workspace 'ruff-cache'

        $result = Invoke-QualityEvent -Workspace $workspace -Environment @{
            PATH = $script:RuffPath
            RUFF_CACHE_DIR = $cache
        }

        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stdout | Should -Match ([regex]::Escape($script:FindingMessage))
        (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash | Should -Be $before
        Test-Path -LiteralPath $cache | Should -BeFalse
    }

    It 'AC-CQ-15 keeps existing secret warning first when a Python file also has Ruff findings' {
        $workspace = Initialize-QualityWorkspace -Name 'advisor-order-workspace'
        $source = @'
KEY = """-----BEGIN PRIVATE KEY-----
SYNTHETIC_KEY_MATERIAL
-----END PRIVATE KEY-----"""
import os
'@
        $null = Write-QualityText -Workspace $workspace -Text $source

        $result = Invoke-QualityEvent -Workspace $workspace

        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $output = $result.Stdout | ConvertFrom-Json -AsHashtable
        $output['additionalContext'] -split "`n" | Should -Be @(
            'core.changed-file-secrets: Potential credential detected in edited file. Review the change before committing.'
            $script:FindingMessage
        )
        $result.Stdout | Should -Not -Match 'SYNTHETIC_KEY_MATERIAL|PRIVATE KEY|import os'
    }

    It 'AC-CQ-16 completes maximum-size clean and finding checks within the five-second hook budget' {
        $workspace = Initialize-QualityWorkspace -Name 'performance-budget-workspace'
        $path = Join-Path $workspace 'sample.py'

        [System.IO.File]::WriteAllText($path, (' ' * 131072), [System.Text.UTF8Encoding]::new($false))
        $cleanTimer = [System.Diagnostics.Stopwatch]::StartNew()
        $clean = Invoke-QualityEvent -Workspace $workspace -TimeoutSeconds 5
        $cleanTimer.Stop()
        $clean.ExitCode | Should -Be 0 -Because $clean.Stderr
        $clean.Stdout.Trim() | Should -BeExactly '{}'
        $cleanTimer.Elapsed.TotalSeconds | Should -BeLessThan 5

        [System.IO.File]::WriteAllText(
            $path, ('import os' + "`n" + ('#' * 131062)), [System.Text.UTF8Encoding]::new($false)
        )
        $findingTimer = [System.Diagnostics.Stopwatch]::StartNew()
        $finding = Invoke-QualityEvent -Workspace $workspace -TimeoutSeconds 5
        $findingTimer.Stop()
        $finding.ExitCode | Should -Be 0 -Because $finding.Stderr
        $finding.Stdout | Should -Match ([regex]::Escape($script:FindingMessage))
        $findingTimer.Elapsed.TotalSeconds | Should -BeLessThan 5
    }
}
