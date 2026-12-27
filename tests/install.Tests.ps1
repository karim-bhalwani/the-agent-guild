BeforeAll {
    $script:Installer = Join-Path $PSScriptRoot '..\install.ps1'

    function New-InstallFixture {
        [CmdletBinding(SupportsShouldProcess)]
        [OutputType([hashtable])]
        param([string]$Root)

        if (-not $PSCmdlet.ShouldProcess($Root, 'Create isolated installer fixture')) { return }
        $source = Join-Path $Root 'source'
        $target = Join-Path $Root 'profile'
        New-Item -ItemType Directory -Path $source, $target -Force | Out-Null
        Copy-Item -LiteralPath $script:Installer -Destination (Join-Path $source 'install.ps1')
        Set-Content -LiteralPath (Join-Path $source '.the-agent-guild-version') -Value "version=2.0`nupdated=28-December-2026"
        foreach ($component in @('agents', 'hooks', 'instructions', 'skills', 'mcp')) {
            $directory = Join-Path $source $component
            New-Item -ItemType Directory -Path $directory -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $directory 'current.txt') -Value "$component current"
        }
        return @{ Source = $source; Target = $target }
    }

    function Invoke-TestInstaller {
        param([hashtable]$Fixture, [string[]]$Arguments = @())

        $previousTarget = $env:INSTALL_TARGET_ROOT
        $previousAppData = $env:APPDATA
        try {
            $env:INSTALL_TARGET_ROOT = $Fixture.Target
            $env:APPDATA = $Fixture.Target
            $output = & pwsh -NoProfile -File (Join-Path $Fixture.Source 'install.ps1') @Arguments 2>&1
            return @{ ExitCode = $LASTEXITCODE; Output = ($output | Out-String) }
        }
        finally {
            $env:INSTALL_TARGET_ROOT = $previousTarget
            $env:APPDATA = $previousAppData
        }
    }

    function Get-InstallerFunction {
        param([string]$Name)

        $tokens = $null
        $parseErrors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile(
            (Join-Path $PSScriptRoot '..\install.ps1'),
            [ref]$tokens,
            [ref]$parseErrors
        )
        $function = $ast.Find(
            { param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $Name },
            $true
        )
        if ($null -eq $function) {
            throw "Installer function '$Name' was not found."
        }
        return [scriptblock]::Create($function.Extent.Text)
    }

}

Describe 'Core installer' {
    It 'AC-MCP-11 reports a bounded timeout if process termination <Mode>' -TestCases @(
        @{ Mode = 'throws' }
        @{ Mode = 'does not finish' }
    ) {
        param($Mode)

        $pending = [System.Threading.Tasks.TaskCompletionSource[string]]::new()
        $reader = [pscustomobject]@{ Task = $pending.Task }
        $reader | Add-Member -MemberType ScriptMethod -Name ReadToEndAsync -Value { return $this.Task }
        $writer = [System.IO.StreamWriter]::new([System.IO.MemoryStream]::new())
        $fakeProcess = [pscustomobject]@{
            StartInfo = $null
            StandardInput = $writer
            StandardOutput = $reader
            StandardError = $reader
            HasExited = $false
            Mode = $Mode
            Waits = [System.Collections.Generic.List[int]]::new()
        }
        $fakeProcess | Add-Member -MemberType ScriptMethod -Name Start -Value { return $true }
        $fakeProcess | Add-Member -MemberType ScriptMethod -Name Kill -Value {
            if ($this.Mode -eq 'throws') { throw 'simulated kill failure' }
        }
        $fakeProcess | Add-Member -MemberType ScriptMethod -Name WaitForExit -Value {
            param($milliseconds)
            if ($null -eq $milliseconds) { throw 'unbounded wait' }
            $this.Waits.Add($milliseconds)
            return $false
        }
        $fakeProcess | Add-Member -MemberType ScriptMethod -Name Dispose -Value {}
        $source = (Get-InstallerFunction -Name 'Invoke-TagMcpProcess').ToString()
        $source = $source.Replace('$process = [System.Diagnostics.Process]::new()', '$process = $fakeProcess')
        . ([scriptblock]::Create($source))

        $timer = [System.Diagnostics.Stopwatch]::StartNew()
        { Invoke-TagMcpProcess -Arguments @('run') -TimeoutSeconds 1 -TimeoutMessage 'startup timeout' } |
            Should -Throw -ExpectedMessage 'startup timeout'
        $timer.Stop()
        $timer.Elapsed.TotalSeconds | Should -BeLessThan 7
        @($fakeProcess.Waits | Where-Object { $_ -gt 5000 }).Count | Should -Be 0
    }

    It 'AC-MCP-11 kills the timed-out uv process tree and reports the startup timeout' {
        $bin = Join-Path $TestDrive 'mcp-timeout-bin'
        New-Item -ItemType Directory -Path $bin -Force | Out-Null
        $childPidPath = Join-Path $TestDrive 'mcp-timeout-child-pid.txt'
        $powerShell = (Get-Command pwsh -CommandType Application).Source
        $stub = @"
@echo off
"$powerShell" -NoProfile -Command "Set-Content -LiteralPath '$childPidPath' -Value `$PID; while (`$true) { Start-Sleep -Seconds 1 }"
"@
        Set-Content -LiteralPath (Join-Path $bin 'uv.cmd') -Value $stub
        $function = Get-InstallerFunction -Name 'Invoke-TagMcpProcess'
        . $function
        $previousPath = $env:PATH
        try {
            $env:PATH = "$bin$([IO.Path]::PathSeparator)$previousPath"
            { Invoke-TagMcpProcess -Arguments @('run') -TimeoutSeconds 2 -TimeoutMessage 'The tag-data-privacy test start did not finish within 120 seconds. Antivirus scanning can cause this; check your antivirus and try again.' } |
                Should -Throw -ExpectedMessage 'The tag-data-privacy test start did not finish within 120 seconds.*'
        }
        finally {
            $env:PATH = $previousPath
        }
        $childPid = [int](Get-Content -LiteralPath $childPidPath -Raw)
        Get-Process -Id $childPid -ErrorAction SilentlyContinue | Should -BeNullOrEmpty
    }

    It 'AC-MCP-11 treats an env-names timeout as a failure, not invalid configuration' {
        $bin = Join-Path $TestDrive 'mcp-env-names-timeout-bin'
        New-Item -ItemType Directory -Path $bin -Force | Out-Null
        $powerShell = (Get-Command pwsh -CommandType Application).Source
                $marker = Join-Path $TestDrive 'mcp-env-names-started.txt'
        $stub = @"
@echo off
if "%1"=="sync" exit /b 0
        if exist "$marker" goto hang
        echo started>"$marker"
exit /b 0
        :hang
        "$powerShell" -NoProfile -Command "while (`$true) { Start-Sleep -Seconds 1 }"
"@
        Set-Content -LiteralPath (Join-Path $bin 'uv.cmd') -Value $stub
        . (Get-InstallerFunction -Name 'Invoke-TagMcpProcess')
        . (Get-InstallerFunction -Name 'Invoke-TagMcpStartup')
        $previousPath = $env:PATH
        $warnings = @()
        try {
            $env:PATH = "$bin$([IO.Path]::PathSeparator)$previousPath"
            {
                Invoke-TagMcpStartup -Root $TestDrive -DataRoot $TestDrive -Arguments @(
                    'run', '--project', (Join-Path $TestDrive 'mcp'), '--locked', '--no-dev', '--quiet', 'tag-data-privacy'
                ) -TimeoutSeconds 2
            } 3> $warnings | Should -Throw -ExpectedMessage '*--env-names*did not finish within 120 seconds*'
        }
        finally {
            $env:PATH = $previousPath
        }
        $warnings | Should -BeNullOrEmpty
    }

    It 'AC-MCP-11 keeps mcp-config and the privacy flag unchanged after a startup timeout' {
        $fixture = New-InstallFixture -Root (Join-Path $TestDrive 'mcp-startup-timeout-unchanged')
        $package = Join-Path $fixture.Source 'mcp\tag-data-privacy'
        $data = Join-Path $fixture.Target 'tag-data-privacy'
        $bin = Join-Path $TestDrive 'mcp-startup-timeout-unchanged-bin'
        New-Item -ItemType Directory -Path $package, $data, $bin -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $package 'config.empty.json') -Value '{"version":1,"data_sources":{}}'
        Set-Content -LiteralPath (Join-Path $data 'config.json') -Value '{"version":1,"data_sources":{}}'
        $flagPath = Join-Path $data 'block-mssql-tool'
        Set-Content -LiteralPath $flagPath -Value 'preserve-flag'
        $configPath = Join-Path $fixture.Target 'mcp-config.json'
        [IO.File]::WriteAllText($configPath, '{"other":{"keep":true}}')
        $configBefore = [Convert]::ToBase64String([IO.File]::ReadAllBytes($configPath))
        $childPidPath = Join-Path $TestDrive 'mcp-startup-timeout-unchanged-child.txt'
        $powerShell = (Get-Command pwsh -CommandType Application).Source
        $stub = @"
@echo off
if "%1"=="sync" exit /b 0
"$powerShell" -NoProfile -Command "Set-Content -LiteralPath '$childPidPath' -Value `$PID; while (`$true) { Start-Sleep -Seconds 1 }"
"@
        Set-Content -LiteralPath (Join-Path $bin 'uv.cmd') -Value $stub
        $installerPath = Join-Path $fixture.Source 'install.ps1'
        $installerText = [IO.File]::ReadAllText($installerPath)
        $startupCall = '$environmentNames = @(Invoke-TagMcpStartup -Root $ProfileRoot -DataRoot $dataRoot -Arguments $registeredArgs)'
        $testCall = '$environmentNames = @(Invoke-TagMcpStartup -Root $ProfileRoot -DataRoot $dataRoot -Arguments $registeredArgs -TimeoutSeconds 2)'
        $installerText = $installerText.Replace($startupCall, $testCall)
        $installerText.Contains($testCall) | Should -BeTrue
        [IO.File]::WriteAllText($installerPath, $installerText, [Text.UTF8Encoding]::new($false))
        $previousPath = $env:PATH
        try {
            $env:PATH = "$bin$([IO.Path]::PathSeparator)$previousPath"
            $result = Invoke-TestInstaller -Fixture $fixture -Arguments @('-RegisterMcp')
        }
        finally {
            $env:PATH = $previousPath
        }

        $result.ExitCode | Should -Not -Be 0
        ($result.Output -replace '\s+', ' ' -replace ' \| ', ' ') | Should -Match 'The tag-data-privacy test start did not finish within 120 seconds\. Antivirus scanning can cause this; check your antivirus and try again\.'
        [Convert]::ToBase64String([IO.File]::ReadAllBytes($configPath)) | Should -BeExactly $configBefore
        [IO.File]::ReadAllText($flagPath) | Should -BeExactly "preserve-flag$([Environment]::NewLine)"
        $childPid = [int](Get-Content -LiteralPath $childPidPath -Raw)
        Get-Process -Id $childPid -ErrorAction SilentlyContinue | Should -BeNullOrEmpty
    }

    It 'AC-MCP-11 rejects incompatible registration switches before installing' {
        $fixture = New-InstallFixture -Root (Join-Path $TestDrive 'mcp-invalid-switches')
        $result = Invoke-TestInstaller -Fixture $fixture -Arguments @('-RegisterMcp', '-UnregisterMcp')
        $result.ExitCode | Should -Not -Be 0
        $result.Output | Should -Match 'RegisterMcp.*UnregisterMcp'
        Test-Path -LiteralPath (Join-Path $fixture.Target 'agents') | Should -BeFalse
    }

    It 'AC-MCP-11 registers a fresh server and enables privacy mode' {
        $fixture = New-InstallFixture -Root (Join-Path $TestDrive 'mcp-first-registration')
        $package = Join-Path $fixture.Source 'mcp\tag-data-privacy'
        New-Item -ItemType Directory -Path $package -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $package 'config.empty.json') -Value '{"version":1,"data_sources":{}}'
        $bin = Join-Path $TestDrive 'mcp-test-bin'
        New-Item -ItemType Directory -Path $bin -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $bin 'uv.cmd') -Value "@echo off`r`nexit /b 0"
        $previousPath = $env:PATH
        try {
            $env:PATH = "$bin$([IO.Path]::PathSeparator)$previousPath"
            $result = Invoke-TestInstaller -Fixture $fixture -Arguments @('-RegisterMcp')
        }
        finally {
            $env:PATH = $previousPath
        }

        $result.ExitCode | Should -Be 0 -Because $result.Output
        $config = Get-Content -LiteralPath (Join-Path $fixture.Target 'mcp-config.json') -Raw | ConvertFrom-Json
        $entry = $config.mcpServers.'tag-data-privacy'
        @($entry.PSObject.Properties.Name) | Should -Be @('type', 'command', 'args', 'env', 'tools')
        $entry.type | Should -BeExactly 'stdio'
        $entry.command | Should -BeExactly 'uv'
        @($entry.args) | Should -Be @('run', '--project', (Join-Path $fixture.Target 'mcp\tag-data-privacy'), '--locked', '--no-dev', '--quiet', 'tag-data-privacy')
        @($entry.env.PSObject.Properties.Name) | Should -Be @('TAG_DP_CONFIG', 'UV_PROJECT_ENVIRONMENT', 'UV_NATIVE_TLS', 'UV_SYSTEM_CERTS')
        $entry.env.TAG_DP_CONFIG | Should -BeExactly (Join-Path $fixture.Target 'tag-data-privacy\config.json')
        $entry.env.UV_PROJECT_ENVIRONMENT | Should -BeExactly (Join-Path $fixture.Target 'tag-data-privacy\.venv')
        $entry.env.UV_NATIVE_TLS | Should -BeExactly '1'
        $entry.env.UV_SYSTEM_CERTS | Should -BeExactly '1'
        @($entry.tools) | Should -Be @('list_sources', 'list_tables', 'describe_table', 'list_relationships',
            'check_query', 'list_extracts', 'read_extract', 'create_synthetic', 'query_synthetic')
        Test-Path -LiteralPath (Join-Path $fixture.Target 'tag-data-privacy\config.json') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $fixture.Target 'tag-data-privacy\extracts') -PathType Container | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $fixture.Target 'tag-data-privacy\synthetic') -PathType Container | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $fixture.Target 'tag-data-privacy\block-mssql-tool') | Should -BeTrue
    }

    It 'AC-MCP-11 warns and registers without references when env-names exits 2' {
        $fixture = New-InstallFixture -Root (Join-Path $TestDrive 'mcp-env-names-failure')
        $package = Join-Path $fixture.Source 'mcp\tag-data-privacy'
        $data = Join-Path $fixture.Target 'tag-data-privacy'
        $bin = Join-Path $TestDrive 'mcp-invalid-config-bin'
        New-Item -ItemType Directory -Path $package, $data, $bin -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $data 'config.json') -Value '{"version":1,"data_sources":{"test":{"engine":"sqlite","path_env":"TEST_ONLY_PATH"}}}'
        Set-Content -LiteralPath (Join-Path $bin 'uv.cmd') -Value "@echo off`r`nif `"%~8`"==`"--env-names`" exit /b 2`r`nexit /b 0"
        $previousPath = $env:PATH
        try {
            $env:PATH = "$bin$([IO.Path]::PathSeparator)$previousPath"
            $result = Invoke-TestInstaller -Fixture $fixture -Arguments @('-RegisterMcp')
        }
        finally {
            $env:PATH = $previousPath
        }
        $result.ExitCode | Should -Be 0 -Because $result.Output
        $result.Output | Should -Match 'Invalid tag-data-privacy config.json'
        $config = Get-Content -LiteralPath (Join-Path $fixture.Target 'mcp-config.json') -Raw | ConvertFrom-Json
        $config.mcpServers.'tag-data-privacy'.env.PSObject.Properties.Name | Should -Not -Contain 'TEST_ONLY_PATH'
    }

    It 'AC-MCP-11 ignores reserved, malformed, and duplicate env-names output' {
        $fixture = New-InstallFixture -Root (Join-Path $TestDrive 'mcp-env-names-filter')
        $package = Join-Path $fixture.Source 'mcp\tag-data-privacy'
        $data = Join-Path $fixture.Target 'tag-data-privacy'
        $bin = Join-Path $TestDrive 'mcp-invalid-python-pattern-bin'
        New-Item -ItemType Directory -Path $package, $data, $bin -Force | Out-Null
        $config = '{"version":1,"data_sources":{}}'
        Set-Content -LiteralPath (Join-Path $data 'config.json') -Value $config
        $stub = "@echo off`r`nif not `"%~8`"==`"--env-names`" exit /b 0`r`necho TAG_DP_CONFIG`r`necho UV_PROJECT_ENVIRONMENT`r`necho UV_NATIVE_TLS`r`necho bad_name`r`necho BAD-NAME`r`necho TEST_VALID`r`necho TEST_VALID`r`nexit /b 0"
        Set-Content -LiteralPath (Join-Path $bin 'uv.cmd') -Value $stub
        $previousPath = $env:PATH
        try {
            $env:PATH = "$bin$([IO.Path]::PathSeparator)$previousPath"
            $result = Invoke-TestInstaller -Fixture $fixture -Arguments @('-RegisterMcp')
        }
        finally {
            $env:PATH = $previousPath
        }
        $result.ExitCode | Should -Be 0 -Because $result.Output
        $entry = (Get-Content -LiteralPath (Join-Path $fixture.Target 'mcp-config.json') -Raw | ConvertFrom-Json).mcpServers.'tag-data-privacy'
        @($entry.env.PSObject.Properties.Name) | Should -Be @('TAG_DP_CONFIG', 'UV_PROJECT_ENVIRONMENT', 'UV_NATIVE_TLS', 'UV_SYSTEM_CERTS', 'TEST_VALID')
        $entry.env.TEST_VALID | Should -BeExactly '${TEST_VALID}'
        $entry.env.UV_NATIVE_TLS | Should -BeExactly '1'
        $entry.env.UV_SYSTEM_CERTS | Should -BeExactly '1'
    }

    It 'AC-MCP-11 refuses invalid MCP config before changing the pack: <case>' -TestCases @(
        @{ case = 'broken'; json = '{' }
        @{ case = 'comment'; json = '{/* comment */}' }
        @{ case = 'array'; json = '[]' }
        @{ case = 'null'; json = 'null' }
        @{ case = 'empty'; json = '' }
        @{ case = 'servers'; json = '{"mcpServers":[]}' }
        @{ case = 'duplicate'; json = '{"x":1,"x":2}' }
    ) {
        param($case, $json)
        $fixture = New-InstallFixture -Root (Join-Path $TestDrive "invalid-$case")
        $path = Join-Path $fixture.Target 'mcp-config.json'
        [IO.File]::WriteAllText($path, $json, [Text.UTF8Encoding]::new($false))
        $before = [IO.File]::ReadAllBytes($path)
        $result = Invoke-TestInstaller -Fixture $fixture -Arguments @('-RegisterMcp')
        $result.ExitCode | Should -Not -Be 0
        $result.Output | Should -Match 'Invalid mcp-config.json'
        [Convert]::ToBase64String([IO.File]::ReadAllBytes($path)) | Should -Be ([Convert]::ToBase64String($before))
        Test-Path -LiteralPath (Join-Path $fixture.Target 'agents') | Should -BeFalse
    }

    It 'AC-MCP-11 syncs before test start with the registered paths and temporary environment' {
        $fixture = New-InstallFixture -Root (Join-Path $TestDrive 'mcp-uv-call profile')
        $package = Join-Path $fixture.Source 'mcp\tag-data-privacy'
        $bin = Join-Path $TestDrive 'mcp-uv-record-bin'
        New-Item -ItemType Directory -Path $package, $bin -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $package 'config.empty.json') -Value '{"version":1,"data_sources":{}}'
        $log = Join-Path $bin 'calls.txt'
        $stub = "@echo off`r`necho args:%*>>`"$log`"`r`necho config:%TAG_DP_CONFIG%>>`"$log`"`r`necho venv:%UV_PROJECT_ENVIRONMENT%>>`"$log`"`r`necho tls:%UV_NATIVE_TLS%%UV_SYSTEM_CERTS%>>`"$log`"`r`nexit /b 0"
        Set-Content -LiteralPath (Join-Path $bin 'uv.cmd') -Value $stub
        $previousPath = $env:PATH
        try {
            $env:PATH = "$bin$([IO.Path]::PathSeparator)$previousPath"
            $result = Invoke-TestInstaller -Fixture $fixture -Arguments @('-RegisterMcp')
        }
        finally {
            $env:PATH = $previousPath
        }
        $result.ExitCode | Should -Be 0 -Because $result.Output
        $calls = @(Get-Content -LiteralPath $log)
        $calls.Count | Should -Be 12
        $project = Join-Path $fixture.Target 'mcp\tag-data-privacy'
        $data = Join-Path $fixture.Target 'tag-data-privacy'
        $calls[0] | Should -Match ('^args:sync --project "' + [regex]::Escape($project) + '" --locked --no-dev$')
        $calls[4] | Should -Match ('^args:run --project "' + [regex]::Escape($project) + '" --locked --no-dev --quiet tag-data-privacy$')
        $calls[8] | Should -Match ('^args:run --project "' + [regex]::Escape($project) + '" --locked --no-dev --quiet tag-data-privacy --env-names$')
        foreach ($offset in @(0, 4, 8)) {
            $calls[$offset + 1] | Should -BeExactly "config:$(Join-Path $data 'config.json')"
            $calls[$offset + 2] | Should -BeExactly "venv:$(Join-Path $data '.venv')"
            # One digit for UV_NATIVE_TLS and one for UV_SYSTEM_CERTS.
            $calls[$offset + 3] | Should -BeExactly 'tls:11'
        }
    }

    It 'AC-MCP-11 registers distinct configured source variable references without values' {
        $fixture = New-InstallFixture -Root (Join-Path $TestDrive 'mcp-env-references')
        $package = Join-Path $fixture.Source 'mcp\tag-data-privacy'
        $data = Join-Path $fixture.Target 'tag-data-privacy'
        $bin = Join-Path $TestDrive 'mcp-env-bin'
        New-Item -ItemType Directory -Path $package, $data, $bin -Force | Out-Null
        $userConfig = '{"version":1,"data_sources":{"one":{"engine":"sqlite","path_env":"TEST_OTHER_PATH"},"two":{"engine":"sqlite","path_env":"TEST_OTHER_PATH"},"three":{"engine":"sqlite","path_env":"UV_NATIVE_TLS"}}}'
        Set-Content -LiteralPath (Join-Path $data 'config.json') -Value $userConfig
        Set-Content -LiteralPath (Join-Path $bin 'uv.cmd') -Value "@echo off`r`nif `"%~8`"==`"--env-names`" echo TEST_ONLY_PATH`r`nexit /b 0"
        $previousPath = $env:PATH
        $previousFake = $env:TEST_ONLY_PATH
        try {
            $env:PATH = "$bin$([IO.Path]::PathSeparator)$previousPath"
            $env:TEST_ONLY_PATH = 'fake-private-value-should-not-be-written'
            $result = Invoke-TestInstaller -Fixture $fixture -Arguments @('-RegisterMcp')
        }
        finally {
            $env:PATH = $previousPath
            $env:TEST_ONLY_PATH = $previousFake
        }
        $result.ExitCode | Should -Be 0 -Because $result.Output
        $written = Get-Content -LiteralPath (Join-Path $fixture.Target 'mcp-config.json') -Raw
        $entry = ($written | ConvertFrom-Json).mcpServers.'tag-data-privacy'
        @($entry.env.PSObject.Properties.Name) | Should -Be @('TAG_DP_CONFIG', 'UV_PROJECT_ENVIRONMENT', 'UV_NATIVE_TLS', 'UV_SYSTEM_CERTS', 'TEST_ONLY_PATH')
        $entry.env.TEST_ONLY_PATH | Should -BeExactly '${TEST_ONLY_PATH}'
        $entry.env.UV_NATIVE_TLS | Should -BeExactly '1'
        $entry.env.UV_SYSTEM_CERTS | Should -BeExactly '1'
        $written + $result.Output | Should -Not -Match 'fake-private-value-should-not-be-written'
        (Get-Content -LiteralPath (Join-Path $data 'config.json') -Raw).Trim() | Should -BeExactly $userConfig
    }

    It 'AC-MCP-11 supports the documented explicit privacy opt-out' {
        $fixture = New-InstallFixture -Root (Join-Path $TestDrive 'mcp-opt-out')
        $package = Join-Path $fixture.Source 'mcp\tag-data-privacy'
        $bin = Join-Path $TestDrive 'mcp-opt-out-bin'
        New-Item -ItemType Directory -Path $package, $bin -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $package 'config.empty.json') -Value '{"version":1,"data_sources":{}}'
        Set-Content -LiteralPath (Join-Path $bin 'uv.cmd') -Value "@echo off`r`nexit /b 0"
        $previousPath = $env:PATH
        try {
            $env:PATH = "$bin$([IO.Path]::PathSeparator)$previousPath"
            $result = Invoke-TestInstaller -Fixture $fixture -Arguments @('-RegisterMcp', '-BlockMssqlTool:$false')
        }
        finally {
            $env:PATH = $previousPath
        }
        $result.ExitCode | Should -Be 0 -Because $result.Output
        $result.Output | Should -Match 'TAG data privacy mode is OFF'
        Test-Path -LiteralPath (Join-Path $fixture.Target 'tag-data-privacy\block-mssql-tool') | Should -BeFalse
    }

    It 'AC-MCP-11 preserves other configuration and is byte-idempotent on registration' {
        $fixture = New-InstallFixture -Root (Join-Path $TestDrive 'mcp-merge idempotent')
        $package = Join-Path $fixture.Source 'mcp\tag-data-privacy'
        $bin = Join-Path $TestDrive 'mcp-merge-bin'
        New-Item -ItemType Directory -Path $package, $bin -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $package 'config.empty.json') -Value '{"version":1,"data_sources":{}}'
        Set-Content -LiteralPath (Join-Path $bin 'uv.cmd') -Value "@echo off`r`nexit /b 0"
        $deep = ('{"nested":' * 25) + '{"value":"&' + [char]0xE9 + '","decimal":1.0,"empty":[],"single":[null],"date":"2026-01-01T12:00:00+05:00"}' + ('}' * 25)
        $configPath = Join-Path $fixture.Target 'mcp-config.json'
        [IO.File]::WriteAllText($configPath, '{"other":' + $deep + ',"mcpServers":{"other":{"type":"stdio"}}}', [Text.UTF8Encoding]::new($false))
        $before = [System.Text.Json.Nodes.JsonNode]::Parse([IO.File]::ReadAllText($configPath))
        $previousPath = $env:PATH
        try {
            $env:PATH = "$bin$([IO.Path]::PathSeparator)$previousPath"
            $first = Invoke-TestInstaller -Fixture $fixture -Arguments @('-RegisterMcp')
            $firstBytes = [IO.File]::ReadAllBytes($configPath)
            $second = Invoke-TestInstaller -Fixture $fixture -Arguments @('-RegisterMcp')
        }
        finally {
            $env:PATH = $previousPath
        }
        $first.ExitCode | Should -Be 0 -Because $first.Output
        $second.ExitCode | Should -Be 0 -Because $second.Output
        $after = [System.Text.Json.Nodes.JsonNode]::Parse([IO.File]::ReadAllText($configPath))
        [System.Text.Json.Nodes.JsonNode]::DeepEquals($before['other'], $after['other']) | Should -BeTrue
        [System.Text.Json.Nodes.JsonNode]::DeepEquals($before['mcpServers']['other'], $after['mcpServers']['other']) | Should -BeTrue
        [Convert]::ToBase64String([IO.File]::ReadAllBytes($configPath)) | Should -Be ([Convert]::ToBase64String($firstBytes))
        $firstBytes[0] | Should -Not -Be 0xEF
    }

    It 'AC-MCP-11 unregisters an absent server without uv' {
        $fixture = New-InstallFixture -Root (Join-Path $TestDrive 'mcp-unregister-absent')
        $previousPath = $env:PATH
        try {
            $env:PATH = Split-Path -Parent (Get-Command pwsh -CommandType Application).Source
            $result = Invoke-TestInstaller -Fixture $fixture -Arguments @('-UnregisterMcp')
        }
        finally {
            $env:PATH = $previousPath
        }
        $result.ExitCode | Should -Be 0 -Because $result.Output
        Test-Path -LiteralPath (Join-Path $fixture.Target 'tag-data-privacy') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $fixture.Target 'mcp-config.json') | Should -BeFalse
    }

    It 'AC-MCP-11 refuses a junction at the privacy data folder' {
        $fixture = New-InstallFixture -Root (Join-Path $TestDrive 'mcp-data-junction')
        $outside = Join-Path $TestDrive 'mcp-junction-target'
        New-Item -ItemType Directory -Path $outside -Force | Out-Null
        $linkType = if ($IsWindows) { 'Junction' } else { 'SymbolicLink' }
        New-Item -ItemType $linkType -Path (Join-Path $fixture.Target 'tag-data-privacy') -Target $outside | Out-Null
        $result = Invoke-TestInstaller -Fixture $fixture -Arguments @('-RegisterMcp')
        $result.ExitCode | Should -Not -Be 0
        $result.Output | Should -Match 'symlink or junction'
        Test-Path -LiteralPath (Join-Path $fixture.Target 'agents') | Should -BeFalse
    }

    It 'AC-MCP-11 WhatIf writes nothing for <case>' -TestCases @(
        @{ case = 'plain'; arguments = @('-WhatIf'); invalid = $false }
        @{ case = 'register'; arguments = @('-RegisterMcp', '-WhatIf'); invalid = $false }
        @{ case = 'unregister'; arguments = @('-UnregisterMcp', '-WhatIf'); invalid = $false }
        @{ case = 'on'; arguments = @('-RegisterMcp', '-BlockMssqlTool', '-WhatIf'); invalid = $false }
        @{ case = 'off'; arguments = @('-RegisterMcp', '-BlockMssqlTool:$false', '-WhatIf'); invalid = $false }
        @{ case = 'conflict'; arguments = @('-RegisterMcp', '-UnregisterMcp', '-WhatIf'); invalid = $true }
        @{ case = 'conflict-on'; arguments = @('-RegisterMcp', '-UnregisterMcp', '-BlockMssqlTool', '-WhatIf'); invalid = $true }
        @{ case = 'conflict-off'; arguments = @('-RegisterMcp', '-UnregisterMcp', '-BlockMssqlTool:$false', '-WhatIf'); invalid = $true }
        @{ case = 'orphan-on'; arguments = @('-BlockMssqlTool', '-WhatIf'); invalid = $true }
        @{ case = 'orphan-off'; arguments = @('-BlockMssqlTool:$false', '-WhatIf'); invalid = $true }
        @{ case = 'unregister-on'; arguments = @('-UnregisterMcp', '-BlockMssqlTool', '-WhatIf'); invalid = $true }
        @{ case = 'unregister-off'; arguments = @('-UnregisterMcp', '-BlockMssqlTool:$false', '-WhatIf'); invalid = $true }
    ) {
        param($case, $arguments, $invalid)
        $fixture = New-InstallFixture -Root (Join-Path $TestDrive "whatif-$case")
        $path = Join-Path $fixture.Target 'mcp-config.json'
        [IO.File]::WriteAllText($path, '{invalid')
        $before = [IO.File]::ReadAllBytes($path)
        $bin = Join-Path $TestDrive "whatif-bin-$case"
        New-Item -ItemType Directory -Path $bin -Force | Out-Null
        $log = Join-Path $bin 'called.txt'
        Set-Content -LiteralPath (Join-Path $bin 'uv.cmd') -Value "@echo called>`"$log`""
        $previousPath = $env:PATH
        try {
            $env:PATH = "$bin$([IO.Path]::PathSeparator)$previousPath"
            $result = Invoke-TestInstaller -Fixture $fixture -Arguments $arguments
        }
        finally {
            $env:PATH = $previousPath
        }
        if ($invalid) { $result.ExitCode | Should -Not -Be 0 } else { $result.ExitCode | Should -Be 0 -Because $result.Output }
        if (-not $invalid -and $case -in @('register', 'unregister', 'on', 'off')) {
            $result.Output | Should -Match 'What if:.*MCP registration'
        }
        [Convert]::ToBase64String([IO.File]::ReadAllBytes($path)) | Should -Be ([Convert]::ToBase64String($before))
        @(Get-ChildItem -LiteralPath $fixture.Target -Force).Count | Should -Be 1
        Test-Path -LiteralPath $log | Should -BeFalse
    }

    It 'AC-MCP-11 plain install works without uv and leaves <case> MCP config unchanged' -TestCases @(
        @{ case = 'valid'; json = '{"mcpServers":{"other":{"keep":true}}}' }
        @{ case = 'invalid'; json = '{broken' }
    ) {
        param($case, $json)
        $fixture = New-InstallFixture -Root (Join-Path $TestDrive "plain-$case")
        $path = Join-Path $fixture.Target 'mcp-config.json'
        [IO.File]::WriteAllText($path, $json)
        $before = [IO.File]::ReadAllBytes($path)
        $previousPath = $env:PATH
        try {
            $env:PATH = Split-Path -Parent (Get-Command pwsh -CommandType Application).Source
            $result = Invoke-TestInstaller -Fixture $fixture
        }
        finally {
            $env:PATH = $previousPath
        }
        $result.ExitCode | Should -Be 0 -Because $result.Output
        [Convert]::ToBase64String([IO.File]::ReadAllBytes($path)) | Should -Be ([Convert]::ToBase64String($before))
        Test-Path -LiteralPath (Join-Path $fixture.Target 'tag-data-privacy') | Should -BeFalse
    }

    It 'AC-MCP-11 registration without uv stops before changing the pack' {
        $fixture = New-InstallFixture -Root (Join-Path $TestDrive 'no-uv')
        $previousPath = $env:PATH
        try {
            $env:PATH = Split-Path -Parent (Get-Command pwsh -CommandType Application).Source
            $result = Invoke-TestInstaller -Fixture $fixture -Arguments @('-RegisterMcp')
        }
        finally {
            $env:PATH = $previousPath
        }
        $result.ExitCode | Should -Not -Be 0
        $result.Output | Should -Match 'requires uv'
        Test-Path -LiteralPath (Join-Path $fixture.Target 'agents') | Should -BeFalse
    }

    It 'AC-MCP-11 privacy flag table: <case>' -TestCases @(
        @{ case = 'new'; registered = $false; flag = $false; arguments = @('-RegisterMcp'); expectedFlag = $true; warning = $false }
        @{ case = 'existing-off'; registered = $true; flag = $false; arguments = @('-RegisterMcp'); expectedFlag = $false; warning = $true }
        @{ case = 'existing-on'; registered = $true; flag = $true; arguments = @('-RegisterMcp'); expectedFlag = $true; warning = $false }
        @{ case = 'explicit-on'; registered = $true; flag = $false; arguments = @('-RegisterMcp', '-BlockMssqlTool'); expectedFlag = $true; warning = $false }
        @{ case = 'explicit-off'; registered = $true; flag = $true; arguments = @('-RegisterMcp', '-BlockMssqlTool:$false'); expectedFlag = $false; warning = $true }
        @{ case = 'unregister'; registered = $true; flag = $true; arguments = @('-UnregisterMcp'); expectedFlag = $false; warning = $false }
        @{ case = 'plain-off'; registered = $true; flag = $false; arguments = @(); expectedFlag = $false; warning = $true }
        @{ case = 'plain-on'; registered = $true; flag = $true; arguments = @(); expectedFlag = $true; warning = $false }
        @{ case = 'plain-unregistered'; registered = $false; flag = $false; arguments = @(); expectedFlag = $false; warning = $false }
    ) {
        param($case, $registered, $flag, $arguments, $expectedFlag, $warning)
        $fixture = New-InstallFixture -Root (Join-Path $TestDrive "privacy-$case")
        $package = Join-Path $fixture.Source 'mcp\tag-data-privacy'
        $data = Join-Path $fixture.Target 'tag-data-privacy'
        $bin = Join-Path $TestDrive "privacy-bin-$case"
        New-Item -ItemType Directory -Path $package, $data, $bin -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $data 'config.json') -Value '{"version":1,"data_sources":{}}'
        Set-Content -LiteralPath (Join-Path $bin 'uv.cmd') -Value "@echo off`r`nexit /b 0"
        $json = if ($registered) { '{"mcpServers":{"tag-data-privacy":{"old":true},"other":{"keep":true}}}' } else { '{"mcpServers":{"other":{"keep":true}}}' }
        Set-Content -LiteralPath (Join-Path $fixture.Target 'mcp-config.json') -Value $json
        $flagPath = Join-Path $data 'block-mssql-tool'
        if ($flag) { Set-Content -LiteralPath $flagPath -Value 'keep' }
        $previousPath = $env:PATH
        try {
            $env:PATH = "$bin$([IO.Path]::PathSeparator)$previousPath"
            $result = Invoke-TestInstaller -Fixture $fixture -Arguments $arguments
        }
        finally {
            $env:PATH = $previousPath
        }
        $result.ExitCode | Should -Be 0 -Because $result.Output
        (Test-Path -LiteralPath $flagPath -PathType Leaf) | Should -Be $expectedFlag
        $warningText = @'
TAG data privacy mode is OFF. Copilot can still read real database rows through the mssql extension and terminal clients.
To turn it on, run: pwsh -NoProfile -File .\install.ps1 -RegisterMcp -BlockMssqlTool
Then start a new Copilot session.
'@
        $result.Output.Contains($warningText) | Should -Be $warning
        if ($case -eq 'unregister') {
            $servers = (Get-Content -LiteralPath (Join-Path $fixture.Target 'mcp-config.json') -Raw | ConvertFrom-Json).mcpServers
            $servers.PSObject.Properties.Name | Should -Not -Contain 'tag-data-privacy'
            $servers.other.keep | Should -BeTrue
            Test-Path -LiteralPath (Join-Path $data 'config.json') | Should -BeTrue
        }
    }

    It 'AC-MCP-11 keeps registration and flag on <failure> failure with existing=<existing>' -TestCases @(
        @{ failure = 'sync'; existing = $false }
        @{ failure = 'sync'; existing = $true }
        @{ failure = 'run'; existing = $false }
        @{ failure = 'run'; existing = $true }
    ) {
        param($failure, $existing)
        $fixture = New-InstallFixture -Root (Join-Path $TestDrive "failure-$failure-$existing")
        $package = Join-Path $fixture.Source 'mcp\tag-data-privacy'
        $data = Join-Path $fixture.Target 'tag-data-privacy'
        $bin = Join-Path $TestDrive "failure-bin-$failure-$existing"
        New-Item -ItemType Directory -Path $package, $data, $bin -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $data 'config.json') -Value '{"version":1,"data_sources":{}}'
        $configPath = Join-Path $fixture.Target 'mcp-config.json'
        $json = if ($existing) { '{"mcpServers":{"tag-data-privacy":{"old":true}}}' } else { '{"other":true}' }
        [IO.File]::WriteAllText($configPath, $json)
        $flag = Join-Path $data 'block-mssql-tool'
        if ($existing) { [IO.File]::WriteAllText($flag, 'keep') }
        $log = Join-Path $bin 'calls.txt'
        $stub = "@echo off`r`necho %1>>`"$log`"`r`nif `"%1`"==`"$failure`" exit /b 3`r`nexit /b 0"
        Set-Content -LiteralPath (Join-Path $bin 'uv.cmd') -Value $stub
        $previousPath = $env:PATH
        try {
            $env:PATH = "$bin$([IO.Path]::PathSeparator)$previousPath"
            $result = Invoke-TestInstaller -Fixture $fixture -Arguments @('-RegisterMcp')
        }
        finally {
            $env:PATH = $previousPath
        }
        $result.ExitCode | Should -Not -Be 0
        $result.Output | Should -Match 'pack is installed but the server is not registered'
        $result.Output | Should -Match $(if ($failure -eq 'sync') { 'uv sync failed.*Close VS Code' } else { 'test start failed' })
        [IO.File]::ReadAllText($configPath) | Should -BeExactly $json
        (Test-Path -LiteralPath $flag) | Should -Be $existing
        if ($existing) { [IO.File]::ReadAllText($flag) | Should -BeExactly 'keep' }
        @(Get-Content -LiteralPath $log) | Should -Be $(if ($failure -eq 'sync') { @('sync') } else { @('sync', 'run') })
    }

    It 'AC-MCP-11 preserves an existing directory at the flag path if registration fails' {
        $fixture = New-InstallFixture -Root (Join-Path $TestDrive 'mcp-flag-directory')
        $package = Join-Path $fixture.Source 'mcp\tag-data-privacy'
        $flag = Join-Path $fixture.Target 'tag-data-privacy\block-mssql-tool'
        $bin = Join-Path $TestDrive 'mcp-flag-directory-bin'
        New-Item -ItemType Directory -Path $package, $flag, $bin -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $fixture.Target 'tag-data-privacy\config.json') -Value '{"version":1,"data_sources":{}}'
        Set-Content -LiteralPath (Join-Path $bin 'uv.cmd') -Value "@echo off`r`nexit /b 0"
        $previousPath = $env:PATH
        try {
            $env:PATH = "$bin$([IO.Path]::PathSeparator)$previousPath"
            $result = Invoke-TestInstaller -Fixture $fixture -Arguments @('-RegisterMcp')
        }
        finally {
            $env:PATH = $previousPath
        }
        $result.ExitCode | Should -Not -Be 0
        Test-Path -LiteralPath $flag -PathType Container | Should -BeTrue
    }

    It 'AC-MCP-11 restores the flag when atomic configuration replacement fails' {
        $fixture = New-InstallFixture -Root (Join-Path $TestDrive 'mcp-write-failure')
        $package = Join-Path $fixture.Source 'mcp\tag-data-privacy'
        $data = Join-Path $fixture.Target 'tag-data-privacy'
        $bin = Join-Path $TestDrive 'mcp-write-failure-bin'
        New-Item -ItemType Directory -Path $package, $data, $bin -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $data 'config.json') -Value '{"version":1,"data_sources":{}}'
        Set-Content -LiteralPath (Join-Path $bin 'uv.cmd') -Value "@echo off`r`nexit /b 0"
        $configPath = Join-Path $fixture.Target 'mcp-config.json'
        [IO.File]::WriteAllText($configPath, '{"keep":true}')
        $lock = [IO.File]::Open($configPath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
        $previousPath = $env:PATH
        try {
            $env:PATH = "$bin$([IO.Path]::PathSeparator)$previousPath"
            $result = Invoke-TestInstaller -Fixture $fixture -Arguments @('-RegisterMcp')
        }
        finally {
            $env:PATH = $previousPath
            $lock.Dispose()
        }
        $result.ExitCode | Should -Not -Be 0
        [IO.File]::ReadAllText($configPath) | Should -BeExactly '{"keep":true}'
        Test-Path -LiteralPath (Join-Path $data 'block-mssql-tool') | Should -BeFalse
        @(Get-ChildItem -LiteralPath $fixture.Target -Filter '.tag-mcp-*.tmp' -Force).Count | Should -Be 0
    }

    It 'AC-MCP-11 mirrors mcp without cache folders at any depth' {
        $fixture = New-InstallFixture -Root (Join-Path $TestDrive 'mcp-cache')
        foreach ($name in @('.venv', '__pycache__', '.pytest_cache', '.ruff_cache')) {
            foreach ($parent in @('', 'nested')) {
                $cache = Join-Path (Join-Path $fixture.Source 'mcp') $parent $name
                New-Item -ItemType Directory -Path $cache -Force | Out-Null
                Set-Content -LiteralPath (Join-Path $cache 'excluded.txt') -Value 'excluded'
            }
        }
        $result = Invoke-TestInstaller -Fixture $fixture
        $result.ExitCode | Should -Be 0 -Because $result.Output
        Test-Path -LiteralPath (Join-Path $fixture.Target 'mcp\current.txt') | Should -BeTrue
        foreach ($name in @('.venv', '__pycache__', '.pytest_cache', '.ruff_cache')) {
            @(Get-ChildItem -LiteralPath (Join-Path $fixture.Target 'mcp') -Directory -Recurse -Force |
                Where-Object Name -EQ $name).Count | Should -Be 0
        }
    }

    It 'replaces every supplied hook category and removes stale hook content of a TAG without a record' {
        $fixture = New-InstallFixture -Root (Join-Path $TestDrive 'hook-mirror')
        Set-Content -LiteralPath (Join-Path $fixture.Target '.the-agent-guild-version') -Value "version=1.0`nupdated=01-June-2026"
        $sourceHooks = Join-Path $fixture.Source 'hooks'
        $targetHooks = Join-Path $fixture.Target 'hooks'
        New-Item -ItemType Directory -Path $sourceHooks, $targetHooks -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $targetHooks 'legacy.json') -Value 'old configuration'
        foreach ($category in @('the-agent-guild-core', 'test-data', 'test-ai')) {
            $sourceCategory = Join-Path $sourceHooks $category
            $targetCategory = Join-Path $targetHooks $category
            New-Item -ItemType Directory -Path $sourceCategory, $targetCategory -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $sourceHooks "$category.json") -Value "$category configuration"
            Set-Content -LiteralPath (Join-Path $sourceCategory 'example.ps1') -Value "'$category current'"
            Set-Content -LiteralPath (Join-Path $targetCategory 'stale.ps1') -Value "'stale hook'"
        }

        $result = Invoke-TestInstaller -Fixture $fixture
        $result.ExitCode | Should -Be 0 -Because $result.Output
        foreach ($category in @('the-agent-guild-core', 'test-data', 'test-ai')) {
            Get-Content -LiteralPath (Join-Path $targetHooks "$category.json") | Should -Be "$category configuration"
            $targetCategory = Join-Path $targetHooks $category
            Get-Content -LiteralPath (Join-Path $targetCategory 'example.ps1') | Should -Be "'$category current'"
            Test-Path -LiteralPath (Join-Path $targetCategory 'stale.ps1') | Should -BeFalse
        }
        Test-Path -LiteralPath (Join-Path $targetHooks 'legacy.json') | Should -BeFalse
    }

    It 'reactivates a disabled hook on refresh' {
        $fixture = New-InstallFixture -Root (Join-Path $TestDrive 'hook-refresh')
        $sourceHooks = Join-Path $fixture.Source 'hooks'
        Set-Content -LiteralPath (Join-Path $sourceHooks 'the-agent-guild-core.json') -Value 'active configuration'
        $first = Invoke-TestInstaller -Fixture $fixture
        $first.ExitCode | Should -Be 0 -Because $first.Output
        $targetHooks = Join-Path $fixture.Target 'hooks'
        Rename-Item -LiteralPath (Join-Path $targetHooks 'the-agent-guild-core.json') -NewName 'the-agent-guild-core.json.disabled'

        $second = Invoke-TestInstaller -Fixture $fixture
        $second.ExitCode | Should -Be 0 -Because $second.Output
        Get-Content -LiteralPath (Join-Path $targetHooks 'the-agent-guild-core.json') | Should -Be 'active configuration'
        Test-Path -LiteralPath (Join-Path $targetHooks 'the-agent-guild-core.json.disabled') | Should -BeFalse
    }

    It 'shows the release banner using the version marker during preview' {
        $fixture = New-InstallFixture -Root (Join-Path $TestDrive 'banner')
        Set-Content -LiteralPath (Join-Path $fixture.Source '.the-agent-guild-version') -Value "version=42.3`nupdated=01-January-2027"

        $result = Invoke-TestInstaller -Fixture $fixture -Arguments @('-WhatIf')
        $result.ExitCode | Should -Be 0 -Because $result.Output
        @([regex]::Matches($result.Output, [regex]::Escape('+----------------------------------------+'))).Count |
            Should -BeGreaterOrEqual 2
        $result.Output | Should -Match 'T H E   A G E N T   G U I L D'
        $result.Output | Should -Match 'Installer v42\.3 \| Updated 01-January-2027'
    }

    It 'installs and refreshes all core folders while keeping files that are not from TAG' {
        $fixture = New-InstallFixture -Root (Join-Path $TestDrive 'mirror')
        $first = Invoke-TestInstaller -Fixture $fixture
        $first.ExitCode | Should -Be 0 -Because $first.Output

        foreach ($component in @('agents', 'hooks', 'instructions', 'skills', 'mcp')) {
            $folder = Join-Path $fixture.Target $component
            Get-Content -LiteralPath (Join-Path $folder 'current.txt') | Should -Be "$component current"
            Set-Content -LiteralPath (Join-Path $folder 'personal.txt') -Value 'keep me too'
        }
        $prompts = Join-Path $fixture.Target 'prompts'
        New-Item -ItemType Directory -Path $prompts -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $prompts 'keep.txt') -Value 'keep me'

        $second = Invoke-TestInstaller -Fixture $fixture
        $second.ExitCode | Should -Be 0 -Because $second.Output
        foreach ($component in @('agents', 'hooks', 'instructions', 'skills', 'mcp')) {
            Get-Content -LiteralPath (Join-Path -Path $fixture.Target -ChildPath $component -AdditionalChildPath 'personal.txt') | Should -Be 'keep me too'
            Get-Content -LiteralPath (Join-Path -Path $fixture.Target -ChildPath $component -AdditionalChildPath 'current.txt') | Should -Be "$component current"
        }
        Get-Content -LiteralPath (Join-Path $prompts 'keep.txt') | Should -Be 'keep me'
        Test-Path -LiteralPath (Join-Path $fixture.Target '.the-agent-guild-version') | Should -BeTrue
    }

    It 'fails before changing any destination when a required source is missing' {
        $fixture = New-InstallFixture -Root (Join-Path $TestDrive 'missing')
        Remove-Item -LiteralPath (Join-Path $fixture.Source 'skills') -Recurse -Force
        $agents = Join-Path $fixture.Target 'agents'
        New-Item -ItemType Directory -Path $agents -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $agents 'keep.txt') -Value 'keep me'

        $result = Invoke-TestInstaller -Fixture $fixture
        $result.ExitCode | Should -Not -Be 0
        $result.Output | Should -Match 'skills'
        Get-Content -LiteralPath (Join-Path $agents 'keep.txt') | Should -Be 'keep me'
        Test-Path -LiteralPath (Join-Path $fixture.Target '.the-agent-guild-version') | Should -BeFalse
    }

    It 'preserves the previous installation when a source copy fails' {
        $fixture = New-InstallFixture -Root (Join-Path $TestDrive 'copy-failure')
        foreach ($component in @('agents', 'hooks', 'instructions', 'skills', 'mcp')) {
            $directory = Join-Path $fixture.Target $component
            New-Item -ItemType Directory -Path $directory -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $directory 'previous.txt') -Value "$component previous"
        }
        Set-Content -LiteralPath (Join-Path $fixture.Target '.the-agent-guild-version') -Value 'previous version'
        Mock Copy-Item { throw 'Simulated source copy failure' } -ParameterFilter {
            $LiteralPath -eq (Join-Path -Path $fixture.Source -ChildPath 'skills' -AdditionalChildPath 'current.txt')
        }

        $previousTarget = $env:INSTALL_TARGET_ROOT
        try {
            $env:INSTALL_TARGET_ROOT = $fixture.Target
            { & (Join-Path $fixture.Source 'install.ps1') } | Should -Throw '*Simulated source copy failure*'
        }
        finally {
            $env:INSTALL_TARGET_ROOT = $previousTarget
        }

        foreach ($component in @('agents', 'hooks', 'instructions', 'skills', 'mcp')) {
            Get-Content -LiteralPath (Join-Path -Path $fixture.Target -ChildPath $component -AdditionalChildPath 'previous.txt') |
                Should -Be "$component previous"
        }
        Get-Content -LiteralPath (Join-Path $fixture.Target '.the-agent-guild-version') | Should -Be 'previous version'
    }

    It 'rolls back earlier components when activation fails' {
        $fixture = New-InstallFixture -Root (Join-Path $TestDrive 'activation-failure')
        foreach ($component in @('agents', 'hooks', 'instructions', 'skills', 'mcp')) {
            $directory = Join-Path $fixture.Target $component
            New-Item -ItemType Directory -Path $directory -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $directory 'previous.txt') -Value "$component previous"
        }
        Set-Content -LiteralPath (Join-Path $fixture.Target '.the-agent-guild-version') -Value 'previous version'
        Mock Move-Item { throw 'Simulated activation failure' } -ParameterFilter {
            $LiteralPath -match '[\\/]staged[\\/]skills$'
        }

        $previousTarget = $env:INSTALL_TARGET_ROOT
        try {
            $env:INSTALL_TARGET_ROOT = $fixture.Target
            { & (Join-Path $fixture.Source 'install.ps1') } | Should -Throw '*Simulated activation failure*'
        }
        finally {
            $env:INSTALL_TARGET_ROOT = $previousTarget
        }

        foreach ($component in @('agents', 'hooks', 'instructions', 'skills', 'mcp')) {
            Get-Content -LiteralPath (Join-Path -Path $fixture.Target -ChildPath $component -AdditionalChildPath 'previous.txt') |
                Should -Be "$component previous"
            Test-Path -LiteralPath (Join-Path -Path $fixture.Target -ChildPath $component -AdditionalChildPath 'current.txt') |
                Should -BeFalse
        }
        Get-Content -LiteralPath (Join-Path $fixture.Target '.the-agent-guild-version') | Should -Be 'previous version'
        @(Get-ChildItem -LiteralPath $fixture.Target -Directory -Filter '.tag-install-*' -Force).Count |
            Should -Be 0
    }

    It 'retains backups and reports their location if rollback fails' {
        $fixture = New-InstallFixture -Root (Join-Path $TestDrive 'rollback-failure')
        foreach ($component in @('agents', 'hooks', 'instructions', 'skills', 'mcp')) {
            $directory = Join-Path $fixture.Target $component
            New-Item -ItemType Directory -Path $directory -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $directory 'previous.txt') -Value "$component previous"
        }
        Mock Move-Item { throw 'Simulated move failure' } -ParameterFilter {
            $LiteralPath -match '[\\/]staged[\\/]skills$' -or
            $LiteralPath -match '[\\/]backup[\\/]agents$'
        }

        $previousTarget = $env:INSTALL_TARGET_ROOT
        try {
            $env:INSTALL_TARGET_ROOT = $fixture.Target
            { & (Join-Path $fixture.Source 'install.ps1') } | Should -Throw '*Rollback incomplete*backup*'
        }
        finally {
            $env:INSTALL_TARGET_ROOT = $previousTarget
        }

        $transaction = @(Get-ChildItem -LiteralPath $fixture.Target -Directory -Filter '.tag-install-*' -Force)
        $transaction.Count | Should -Be 1
        Get-Content -LiteralPath (Join-Path -Path $transaction[0].FullName -ChildPath 'backup' -AdditionalChildPath 'agents', 'previous.txt') |
            Should -Be 'agents previous'
        Get-Content -LiteralPath (Join-Path -Path $fixture.Target -ChildPath 'instructions' -AdditionalChildPath 'previous.txt') |
            Should -Be 'instructions previous'
    }

    It 'rejects a target overlapping the source before making changes' {
        $fixture = New-InstallFixture -Root (Join-Path $TestDrive 'overlap')
        $fixture.Target = Join-Path $fixture.Source 'profile'
        $result = Invoke-TestInstaller -Fixture $fixture
        $result.ExitCode | Should -Not -Be 0
        $result.Output | Should -Match 'overlap'
        Test-Path -LiteralPath $fixture.Target | Should -BeFalse
    }

    It 'supports a non-destructive preview' {
        $fixture = New-InstallFixture -Root (Join-Path $TestDrive 'preview')
        $hookDirectory = Join-Path $fixture.Target 'hooks'
        New-Item -ItemType Directory -Path $hookDirectory -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $hookDirectory 'keep.json') -Value 'existing hook'
        $result = Invoke-TestInstaller -Fixture $fixture -Arguments @('-WhatIf')
        $result.ExitCode | Should -Be 0 -Because $result.Output
        Test-Path -LiteralPath (Join-Path $fixture.Target 'agents') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $fixture.Target '.the-agent-guild-version') | Should -BeFalse
        Get-Content -LiteralPath (Join-Path $hookDirectory 'keep.json') | Should -Be 'existing hook'
    }

    It 'rejects a linked destination before touching any component' {
        $fixture = New-InstallFixture -Root (Join-Path $TestDrive 'linked')
        $outside = Join-Path $TestDrive 'linked-data'
        New-Item -ItemType Directory -Path $outside -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $outside 'keep.txt') -Value 'keep me'
        $linkType = if ($IsWindows) { 'Junction' } else { 'SymbolicLink' }
        New-Item -ItemType $linkType -Path (Join-Path $fixture.Target 'skills') -Target $outside | Out-Null

        $result = Invoke-TestInstaller -Fixture $fixture
        $result.ExitCode | Should -Not -Be 0
        $result.Output | Should -Match 'symlink or junction'
        Get-Content -LiteralPath (Join-Path $outside 'keep.txt') | Should -Be 'keep me'
        Test-Path -LiteralPath (Join-Path $fixture.Target 'agents') | Should -BeFalse
    }

    It 'rejects a linked hook directory before touching the destination' {
        $fixture = New-InstallFixture -Root (Join-Path $TestDrive 'linked-hooks')
        $outside = Join-Path $TestDrive 'linked-hook-data'
        New-Item -ItemType Directory -Path $outside -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $outside 'keep.txt') -Value 'keep me'
        $linkType = if ($IsWindows) { 'Junction' } else { 'SymbolicLink' }
        New-Item -ItemType $linkType -Path (Join-Path $fixture.Target 'hooks') -Target $outside | Out-Null

        $result = Invoke-TestInstaller -Fixture $fixture
        $result.ExitCode | Should -Not -Be 0
        $result.Output | Should -Match 'symlink or junction'
        Get-Content -LiteralPath (Join-Path $outside 'keep.txt') | Should -Be 'keep me'
        Test-Path -LiteralPath (Join-Path $fixture.Target 'agents') | Should -BeFalse
    }

    It 'installs the actual pack as an exact file mirror in an isolated profile' {
        $target = Join-Path $TestDrive 'actual-profile'
        New-Item -ItemType Directory -Path $target -Force | Out-Null
        $fixture = @{ Source = (Split-Path -Parent $script:Installer | Resolve-Path).Path; Target = $target }

        $result = Invoke-TestInstaller -Fixture $fixture
        $result.ExitCode | Should -Be 0 -Because $result.Output
        Test-Path -LiteralPath (Join-Path $target 'templates') | Should -BeFalse
        foreach ($component in @('agents', 'hooks', 'instructions', 'skills', 'mcp')) {
            $source = Join-Path $fixture.Source $component
            $destination = Join-Path $target $component
            $sourceFiles = @(Get-ChildItem -LiteralPath $source -Recurse -File -Force |
                Where-Object { $component -ne 'mcp' -or $_.FullName.Substring($source.Length) -notmatch '[\\/](?:\.venv|__pycache__|\.pytest_cache|\.ruff_cache)[\\/]' } |
                ForEach-Object { $_.FullName.Substring($source.Length) } | Sort-Object)
            $targetFiles = @(Get-ChildItem -LiteralPath $destination -Recurse -File -Force |
                ForEach-Object { $_.FullName.Substring($destination.Length) } | Sort-Object)
            ($targetFiles -join "`n") | Should -Be ($sourceFiles -join "`n")
            if ($component -eq 'mcp') {
                @(Get-ChildItem -LiteralPath $destination -Recurse -Directory -Force |
                    Where-Object Name -In @('.venv', '__pycache__', '.pytest_cache', '.ruff_cache')).Count |
                    Should -Be 0
            }
            foreach ($relativePath in $sourceFiles) {
                $sourceHash = (Get-FileHash -LiteralPath ($source + $relativePath)).Hash
                $targetHash = (Get-FileHash -LiteralPath ($destination + $relativePath)).Hash
                $targetHash | Should -Be $sourceHash -Because "$component$relativePath must match"
            }
        }
    }

    It 'AC-401 installs the TAG category into an empty prepared profile' {
        $target = Join-Path $TestDrive 'tag-fresh-profile'
        New-Item -ItemType Directory -Path $target -Force | Out-Null
        $prompts = Join-Path $target 'prompts'
        New-Item -ItemType Directory -Path $prompts -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $prompts 'keep.txt') -Value 'preserve sibling data'
        Set-Content -LiteralPath (Join-Path $target 'settings.json') -Value '{"keep":true}'
        $source = (Split-Path -Parent $script:Installer | Resolve-Path).Path
        $fixture = @{ Source = $source; Target = $target }

        $result = Invoke-TestInstaller -Fixture $fixture
        $result.ExitCode | Should -Be 0 -Because $result.Output
        foreach ($component in @('agents', 'hooks', 'instructions', 'skills', 'mcp')) {
            Test-Path -LiteralPath (Join-Path $target $component) -PathType Container | Should -BeTrue
        }
        Test-Path -LiteralPath (Join-Path $target 'hooks\the-agent-guild-core') -PathType Container |
            Should -BeTrue
        Test-Path -LiteralPath (Join-Path $target '.mega-minions-version') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $target 'hooks\mega-minions-core.json') | Should -BeFalse
        Get-Content -LiteralPath (Join-Path $prompts 'keep.txt') | Should -Be 'preserve sibling data'
        Get-Content -LiteralPath (Join-Path $target 'settings.json') | Should -Be '{"keep":true}'
        $registrations = @(Get-ChildItem -LiteralPath (Join-Path $target 'hooks') -File -Filter '*.json' | Sort-Object Name)
        @($registrations.Name) | Should -Be @('the-agent-guild-core.json', 'the-agent-guild-data.json', 'the-agent-guild-guards.json',
            'the-agent-guild-observe.json', 'the-agent-guild-safety.json', 'the-agent-guild-subagents.json')
    }

    It 'AC-401 installs a valid TAG version marker' {
        $target = Join-Path $TestDrive 'tag-marker-profile'
        New-Item -ItemType Directory -Path $target -Force | Out-Null
        $source = (Split-Path -Parent $script:Installer | Resolve-Path).Path
        $result = Invoke-TestInstaller -Fixture @{ Source = $source; Target = $target }

        $result.ExitCode | Should -Be 0 -Because $result.Output
        $markerPath = Join-Path $target '.the-agent-guild-version'
        Test-Path -LiteralPath $markerPath -PathType Leaf | Should -BeTrue
        $marker = Get-Content -LiteralPath $markerPath -Raw
        $marker | Should -Match '\Aversion=\d+(?:\.\d+)+\r?\nupdated=[^\r\n]+\r?\n?\z'
        $marker | Should -BeExactly (Get-Content -LiteralPath (Join-Path $source '.the-agent-guild-version') -Raw)
    }

    It 'AC-401 rejects a directory at the TAG marker path before installing' {
        $fixture = New-InstallFixture -Root (Join-Path $TestDrive 'tag-marker-directory')
        [System.IO.File]::WriteAllText(
            (Join-Path $fixture.Source '.the-agent-guild-version'),
            "version=2.0`nupdated=15-December-2026`n"
        )
        New-Item -ItemType Directory -Path (Join-Path $fixture.Target '.the-agent-guild-version') | Out-Null

        $result = Invoke-TestInstaller -Fixture $fixture

        $result.ExitCode | Should -Not -Be 0
        $result.Output | Should -Match 'Expected a destination file'
        Test-Path -LiteralPath (Join-Path $fixture.Target 'hooks') | Should -BeFalse
    }

    It 'AC-401 rejects a linked TAG marker without touching its target' {
        $fixture = New-InstallFixture -Root (Join-Path $TestDrive 'tag-marker-link')
        [System.IO.File]::WriteAllText(
            (Join-Path $fixture.Source '.the-agent-guild-version'),
            "version=2.0`nupdated=15-December-2026`n"
        )
        $outside = Join-Path $TestDrive 'tag-marker-link-target'
        New-Item -ItemType Directory -Path $outside -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $outside 'keep.txt') -Value 'preserved'
        $linkType = if ($IsWindows) { 'Junction' } else { 'SymbolicLink' }
        New-Item -ItemType $linkType -Path (Join-Path $fixture.Target '.the-agent-guild-version') -Target $outside |
            Out-Null

        $result = Invoke-TestInstaller -Fixture $fixture

        $result.ExitCode | Should -Not -Be 0
        $result.Output | Should -Match 'symlink or junction'
        Get-Content -LiteralPath (Join-Path $outside 'keep.txt') | Should -Be 'preserved'
        Test-Path -LiteralPath (Join-Path $fixture.Target 'hooks') | Should -BeFalse
    }

    It 'AC-402 reinstalls TAG without duplicate active registrations' {
        $target = Join-Path $TestDrive 'tag-reinstall-profile'
        New-Item -ItemType Directory -Path $target -Force | Out-Null
        $source = (Split-Path -Parent $script:Installer | Resolve-Path).Path
        $fixture = @{ Source = $source; Target = $target }
        $first = Invoke-TestInstaller -Fixture $fixture
        $first.ExitCode | Should -Be 0 -Because $first.Output
        $second = Invoke-TestInstaller -Fixture $fixture

        $second.ExitCode | Should -Be 0 -Because $second.Output
        Test-Path -LiteralPath (Join-Path $target '.the-agent-guild-version') -PathType Leaf |
            Should -BeTrue
        $registrations = @(Get-ChildItem -LiteralPath (Join-Path $target 'hooks') -File -Filter '*.json' | Sort-Object Name)
        @($registrations.Name) | Should -Be @('the-agent-guild-core.json', 'the-agent-guild-data.json', 'the-agent-guild-guards.json',
            'the-agent-guild-observe.json', 'the-agent-guild-safety.json', 'the-agent-guild-subagents.json')
    }

    It 'AC-403 restores prior TAG marker data when TAG marker activation fails' {
        $fixture = New-InstallFixture -Root (Join-Path $TestDrive 'tag-marker-rollback')
        $tagMarker = Join-Path $fixture.Source '.the-agent-guild-version'
        [System.IO.File]::WriteAllText($tagMarker, "version=2.0`nupdated=15-December-2026`n")
        $previousTagMarker = Join-Path $fixture.Target '.the-agent-guild-version'
        [System.IO.File]::WriteAllText($previousTagMarker, "version=2.0`nupdated=14-December-2026`n")
        Mock Move-Item { throw 'Synthetic TAG marker activation failure' } -ParameterFilter {
            $LiteralPath -match '[\\/]staged[\\/]\.the-agent-guild-version$'
        }

        $previousTarget = $env:INSTALL_TARGET_ROOT
        try {
            $env:INSTALL_TARGET_ROOT = $fixture.Target
            { & (Join-Path $fixture.Source 'install.ps1') } |
                Should -Throw '*previous profile restored*Synthetic TAG marker activation failure*'
        }
        finally {
            $env:INSTALL_TARGET_ROOT = $previousTarget
        }
        Get-Content -LiteralPath $previousTagMarker -Raw |
            Should -BeExactly "version=2.0`nupdated=14-December-2026`n"
    }

    It 'AC-404 uses COPILOT_HOME by default and gives INSTALL_TARGET_ROOT precedence' {
        $source = (Split-Path -Parent $script:Installer | Resolve-Path).Path
        $copilotHome = Join-Path $TestDrive 'copilot-home-profile'
        $installTarget = Join-Path $TestDrive 'explicit-install-target'
        New-Item -ItemType Directory -Path $copilotHome, $installTarget -Force | Out-Null
        $previousTarget = $env:INSTALL_TARGET_ROOT
        $previousHome = $env:COPILOT_HOME
        $previousAppData = $env:APPDATA
        try {
            $env:INSTALL_TARGET_ROOT = ''
            $env:COPILOT_HOME = $copilotHome
            $env:APPDATA = $copilotHome
            $copilotOutput = & pwsh -NoProfile -File (Join-Path $source 'install.ps1') 2>&1
            $copilotExitCode = $LASTEXITCODE

            $env:INSTALL_TARGET_ROOT = $installTarget
            $env:COPILOT_HOME = $copilotHome
            $env:APPDATA = $installTarget
            $targetOutput = & pwsh -NoProfile -File (Join-Path $source 'install.ps1') 2>&1
            $targetExitCode = $LASTEXITCODE
        }
        finally {
            $env:INSTALL_TARGET_ROOT = $previousTarget
            $env:COPILOT_HOME = $previousHome
            $env:APPDATA = $previousAppData
        }

        $copilotExitCode | Should -Be 0 -Because ($copilotOutput | Out-String)
        $targetExitCode | Should -Be 0 -Because ($targetOutput | Out-String)
        Test-Path -LiteralPath (Join-Path $copilotHome 'agents') -PathType Container | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $copilotHome 'hooks') -PathType Container | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $installTarget 'agents') -PathType Container | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $copilotHome 'hooks\the-agent-guild-core.json') |
            Should -BeTrue
        Test-Path -LiteralPath (Join-Path $installTarget 'hooks\the-agent-guild-core.json') |
            Should -BeTrue
    }
}

Describe 'Core installer keeps what a reinstall would delete' {
    BeforeAll {
        function New-InstalledFixture {
            [CmdletBinding(SupportsShouldProcess)]
            [OutputType([hashtable])]
            param([string]$Name)

            if (-not $PSCmdlet.ShouldProcess($Name, 'Create and install an isolated fixture')) { return }
            $fixture = New-InstallFixture -Root (Join-Path $TestDrive $Name)
            $result = Invoke-TestInstaller -Fixture $fixture
            $result.ExitCode | Should -Be 0 -Because $result.Output
            return $fixture
        }

        function Get-SavedFolder {
            param([hashtable]$Fixture)

            $root = Join-Path $Fixture.Target 'tag\backups'
            if (-not (Test-Path -LiteralPath $root)) { return }
            Get-ChildItem -LiteralPath $root -Directory -Force
        }

        function Get-SavedPath {
            param([hashtable]$Fixture)

            foreach ($folder in Get-SavedFolder -Fixture $Fixture) {
                Get-ChildItem -LiteralPath $folder.FullName -Recurse -File -Force |
                    ForEach-Object { $_.FullName.Substring($folder.FullName.Length + 1).Replace('\', '/') }
            }
        }

        function Get-TreeState {
            param([string]$Root)

            Get-ChildItem -LiteralPath $Root -Recurse -Force | Sort-Object FullName | ForEach-Object {
                $hash = if ($_.PSIsContainer) { '' } else { (Get-FileHash -LiteralPath $_.FullName).Hash }
                '{0}|{1}' -f $_.FullName.Substring($Root.Length), $hash
            }
        }

        function Invoke-TestInstallerInProcess {
            param([hashtable]$Fixture)

            $previousTarget = $env:INSTALL_TARGET_ROOT
            try {
                $env:INSTALL_TARGET_ROOT = $Fixture.Target
                & (Join-Path $Fixture.Source 'install.ps1')
            }
            finally {
                $env:INSTALL_TARGET_ROOT = $previousTarget
            }
        }
    }

    It 'records the installed files and leaves out cache folders' {
        $fixture = New-InstallFixture -Root (Join-Path $TestDrive 'keep-manifest')
        foreach ($cache in @('mcp\.venv', 'mcp\__pycache__', 'skills\__pycache__')) {
            $directory = Join-Path $fixture.Source $cache
            New-Item -ItemType Directory -Path $directory -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $directory 'cached.bin') -Value 'cache'
        }
        $result = Invoke-TestInstaller -Fixture $fixture
        $result.ExitCode | Should -Be 0 -Because $result.Output

        $manifest = Get-Content -LiteralPath (Join-Path $fixture.Target 'tag\install-manifest.json') -Raw |
            ConvertFrom-Json -AsHashtable
        $manifest.version | Should -Be 1
        (@($manifest.files.Keys) | Sort-Object) | Should -Be @(
            'agents/current.txt', 'hooks/current.txt', 'instructions/current.txt', 'mcp/current.txt', 'skills/current.txt'
        )
        $manifest.files['agents/current.txt'] |
            Should -Be (Get-FileHash -LiteralPath (Join-Path $fixture.Target 'agents\current.txt')).Hash
        Get-SavedFolder -Fixture $fixture | Should -BeNullOrEmpty
    }

    It 'leaves a personal file in every managed directory where it is, byte for byte' {
        $fixture = New-InstalledFixture -Name 'keep-personal'
        $expected = @{}
        foreach ($component in @('agents', 'hooks', 'instructions', 'skills', 'mcp')) {
            $directory = Join-Path $fixture.Target "$component\mine"
            New-Item -ItemType Directory -Path $directory -Force | Out-Null
            $bytes = [byte[]](0, 255, 13, 10, 239, 187, 191) + [Text.Encoding]::UTF8.GetBytes($component)
            [IO.File]::WriteAllBytes((Join-Path $directory 'note.bin'), $bytes)
            $expected["$component/mine/note.bin"] = [Convert]::ToBase64String($bytes)
        }

        foreach ($round in 1, 2) {
            $result = Invoke-TestInstaller -Fixture $fixture
            $result.ExitCode | Should -Be 0 -Because $result.Output
            foreach ($relative in $expected.Keys) {
                [Convert]::ToBase64String([IO.File]::ReadAllBytes((Join-Path $fixture.Target $relative))) |
                    Should -BeExactly $expected[$relative] -Because "round $round"
            }
            Get-SavedFolder -Fixture $fixture | Should -BeNullOrEmpty
            $result.Output | Should -Match 'Kept 5 file\(s\)'
            $result.Output | Should -Not -Match 'WARNING'
        }
        $manifest = Get-Content -LiteralPath (Join-Path $fixture.Target 'tag\install-manifest.json') -Raw | ConvertFrom-Json -AsHashtable
        @($manifest.files.Keys | Where-Object { $_ -like '*mine*' }).Count | Should -Be 0 -Because 'TAG does not claim files it did not install'
    }

    It 'saves a personal file when the new release has a file of that name' {
        $fixture = New-InstalledFixture -Name 'keep-collision'
        Set-Content -LiteralPath (Join-Path $fixture.Target 'agents\shared.txt') -Value 'mine'
        New-Item -ItemType Directory -Path (Join-Path $fixture.Target 'skills\folder') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $fixture.Target 'skills\folder\mine.txt') -Value 'mine'
        Set-Content -LiteralPath (Join-Path $fixture.Source 'agents\shared.txt') -Value 'from TAG'
        Set-Content -LiteralPath (Join-Path $fixture.Source 'skills\folder') -Value 'a file now'

        $result = Invoke-TestInstaller -Fixture $fixture
        $result.ExitCode | Should -Be 0 -Because $result.Output

        (@(Get-SavedPath -Fixture $fixture) | Sort-Object) | Should -Be @('agents/shared.txt', 'skills/folder/mine.txt')
        Get-Content -LiteralPath (Join-Path $fixture.Target 'agents\shared.txt') | Should -Be 'from TAG'
        Get-Content -LiteralPath (Join-Path $fixture.Target 'skills\folder') | Should -Be 'a file now'
    }

    It 'saves an edited TAG file that the new release no longer has' {
        $fixture = New-InstallFixture -Root (Join-Path $TestDrive 'keep-retired-edit')
        Set-Content -LiteralPath (Join-Path $fixture.Source 'skills\retired.txt') -Value 'retired soon'
        (Invoke-TestInstaller -Fixture $fixture).ExitCode | Should -Be 0
        Set-Content -LiteralPath (Join-Path $fixture.Target 'skills\retired.txt') -Value 'my edit'
        Remove-Item -LiteralPath (Join-Path $fixture.Source 'skills\retired.txt')

        $result = Invoke-TestInstaller -Fixture $fixture
        $result.ExitCode | Should -Be 0 -Because $result.Output
        @(Get-SavedPath -Fixture $fixture) | Should -Be @('skills/retired.txt')
        Test-Path -LiteralPath (Join-Path $fixture.Target 'skills\retired.txt') | Should -BeFalse
    }

    It 'saves an edited registration that was turned off, and turns TAG''s own back on' {
        $fixture = New-InstallFixture -Root (Join-Path $TestDrive 'keep-disabled-edit')
        Set-Content -LiteralPath (Join-Path $fixture.Source 'hooks\the-agent-guild-core.json') -Value 'active'
        (Invoke-TestInstaller -Fixture $fixture).ExitCode | Should -Be 0
        $hooks = Join-Path $fixture.Target 'hooks'
        Rename-Item -LiteralPath (Join-Path $hooks 'the-agent-guild-core.json') -NewName 'the-agent-guild-core.json.disabled'
        Set-Content -LiteralPath (Join-Path $hooks 'the-agent-guild-core.json.disabled') -Value 'my edit'
        Set-Content -LiteralPath (Join-Path $hooks 'other-pack.json.disabled') -Value 'not TAG'

        $result = Invoke-TestInstaller -Fixture $fixture
        $result.ExitCode | Should -Be 0 -Because $result.Output
        @(Get-SavedPath -Fixture $fixture) | Should -Be @('hooks/the-agent-guild-core.json.disabled')
        Get-Content -LiteralPath (Join-Path $hooks 'the-agent-guild-core.json') | Should -Be 'active'
        Test-Path -LiteralPath (Join-Path $hooks 'the-agent-guild-core.json.disabled') | Should -BeFalse
        Get-Content -LiteralPath (Join-Path $hooks 'other-pack.json.disabled') | Should -Be 'not TAG'
    }

    It 'registers the usage recorder again only while usage is on' {
        $fixture = New-InstallFixture -Root (Join-Path $TestDrive 'keep-usage')
        $template = Join-Path $fixture.Source 'hooks\the-agent-guild-observe\usage-registration.json.template'
        New-Item -ItemType Directory -Path (Split-Path $template), (Join-Path $fixture.Target 'tag\observe') -Force | Out-Null
        Set-Content -LiteralPath $template -Value 'template'
        $registration = Join-Path $fixture.Target 'hooks\the-agent-guild-usage.json'
        $flag = Join-Path $fixture.Target 'tag\observe\usage-enabled'

        (Invoke-TestInstaller -Fixture $fixture).ExitCode | Should -Be 0
        Test-Path -LiteralPath $registration | Should -BeFalse
        Set-Content -LiteralPath $flag -Value 'x'
        Set-Content -LiteralPath $registration -Value 'older template'
        (Invoke-TestInstaller -Fixture $fixture).ExitCode | Should -Be 0
        Get-Content -LiteralPath $registration | Should -Be 'template'
        Remove-Item -LiteralPath $flag
        (Invoke-TestInstaller -Fixture $fixture).ExitCode | Should -Be 0
        Test-Path -LiteralPath $registration | Should -BeFalse
        Get-SavedFolder -Fixture $fixture | Should -BeNullOrEmpty
    }

    It 'AC-EVO-1 and AC-EVO-3 registers the Evolve recorder again only while Evolve is on' {
        $fixture = New-InstallFixture -Root (Join-Path $TestDrive 'keep-evolve')
        $template = Join-Path $fixture.Source 'hooks\the-agent-guild-evolve\evolve-registration.json.template'
        $root = Join-Path $fixture.Target 'tag\evolve'
        New-Item -ItemType Directory -Path (Split-Path $template) -Force | Out-Null
        Set-Content -LiteralPath $template -Value 'template'
        $registration = Join-Path $fixture.Target 'hooks\the-agent-guild-evolve.json'

        (Invoke-TestInstaller -Fixture $fixture).ExitCode | Should -Be 0
        Test-Path -LiteralPath $registration | Should -BeFalse
        Test-Path -LiteralPath $root | Should -BeFalse
        New-Item -ItemType Directory -Path $root | Out-Null
        foreach ($name in 'enabled', 'projects.json', 'evolve-20261220.jsonl') { Set-Content -LiteralPath (Join-Path $root $name) -Value $name }
        Set-Content -LiteralPath $registration -Value 'older template'
        (Invoke-TestInstaller -Fixture $fixture).ExitCode | Should -Be 0
        Get-Content -LiteralPath $registration | Should -Be 'template'
        foreach ($name in 'enabled', 'projects.json', 'evolve-20261220.jsonl') { Get-Content -LiteralPath (Join-Path $root $name) | Should -Be $name }
        Remove-Item -LiteralPath (Join-Path $root 'enabled')
        (Invoke-TestInstaller -Fixture $fixture).ExitCode | Should -Be 0
        Test-Path -LiteralPath $registration | Should -BeFalse
        Get-SavedFolder -Fixture $fixture | Should -BeNullOrEmpty
    }

    It 'removes the old usage template that VS Code loaded as a second registration' {
        $fixture = New-InstallFixture -Root (Join-Path $TestDrive 'old-usage-template')
        $folder = Join-Path $fixture.Source 'hooks\the-agent-guild-observe'
        New-Item -ItemType Directory -Path $folder, (Join-Path $fixture.Target 'tag\observe') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $fixture.Target 'tag\observe\usage-enabled') -Value 'x'
        Set-Content -LiteralPath (Join-Path $folder 'usage-registration.json') -Value 'template'
        (Invoke-TestInstaller -Fixture $fixture).ExitCode | Should -Be 0

        Rename-Item -LiteralPath (Join-Path $folder 'usage-registration.json') -NewName 'usage-registration.json.template'
        (Invoke-TestInstaller -Fixture $fixture).ExitCode | Should -Be 0
        $hooks = Join-Path $fixture.Target 'hooks'
        Test-Path -LiteralPath (Join-Path $hooks 'the-agent-guild-observe\usage-registration.json') | Should -BeFalse
        Get-Content -LiteralPath (Join-Path $hooks 'the-agent-guild-usage.json') | Should -Be 'template'
        Get-Content -LiteralPath (Join-Path $fixture.Target 'tag\observe\usage-enabled') | Should -Be 'x'
        Get-SavedFolder -Fixture $fixture | Should -BeNullOrEmpty
    }

    It 'saves a TAG file the user edited, even when the new release also changed it' {
        $fixture = New-InstalledFixture -Name 'keep-edited'
        Set-Content -LiteralPath (Join-Path $fixture.Target 'agents\current.txt') -Value 'my edit'
        Set-Content -LiteralPath (Join-Path $fixture.Source 'agents\current.txt') -Value 'next release'

        $result = Invoke-TestInstaller -Fixture $fixture
        $result.ExitCode | Should -Be 0 -Because $result.Output

        @(Get-SavedPath -Fixture $fixture) | Should -Be @('agents/current.txt')
        Get-Content -LiteralPath (Join-Path @(Get-SavedFolder -Fixture $fixture)[0].FullName 'agents\current.txt') |
            Should -Be 'my edit'
        Get-Content -LiteralPath (Join-Path $fixture.Target 'agents\current.txt') | Should -Be 'next release'
    }

    It 'makes no backup when a release changes or removes unedited TAG files' {
        $fixture = New-InstallFixture -Root (Join-Path $TestDrive 'keep-upgrade')
        Set-Content -LiteralPath (Join-Path $fixture.Source 'skills\retired.txt') -Value 'retired soon'
        $first = Invoke-TestInstaller -Fixture $fixture
        $first.ExitCode | Should -Be 0 -Because $first.Output
        Remove-Item -LiteralPath (Join-Path $fixture.Source 'skills\retired.txt')
        Set-Content -LiteralPath (Join-Path $fixture.Source 'skills\current.txt') -Value 'next release'

        $second = Invoke-TestInstaller -Fixture $fixture
        $second.ExitCode | Should -Be 0 -Because $second.Output

        Get-SavedFolder -Fixture $fixture | Should -BeNullOrEmpty
        Test-Path -LiteralPath (Join-Path $fixture.Target 'skills\retired.txt') | Should -BeFalse
        $second.Output | Should -Not -Match 'WARNING'
    }

    It 'ignores environment and cache folders created after an install' {
        $fixture = New-InstalledFixture -Name 'keep-caches'
        foreach ($cache in @('mcp\.venv', 'mcp\pkg\__pycache__', 'skills\x\__pycache__', 'hooks\.pytest_cache', 'mcp\.ruff_cache')) {
            $directory = Join-Path $fixture.Target $cache
            New-Item -ItemType Directory -Path $directory -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $directory 'cached.bin') -Value 'cache'
        }

        $result = Invoke-TestInstaller -Fixture $fixture
        $result.ExitCode | Should -Be 0 -Because $result.Output
        Get-SavedFolder -Fixture $fixture | Should -BeNullOrEmpty
    }

    It 'keeps the Python environment of a personal MCP server' {
        $fixture = New-InstalledFixture -Name 'keep-personal-venv'
        $file = Join-Path $fixture.Target 'mcp\my-server\.venv\pyvenv.cfg'
        New-Item -ItemType Directory -Path (Split-Path $file) -Force | Out-Null
        Set-Content -LiteralPath $file -Value 'mine'

        $result = Invoke-TestInstaller -Fixture $fixture
        $result.ExitCode | Should -Be 0 -Because $result.Output
        Get-Content -LiteralPath $file | Should -BeExactly 'mine'
    }

    It 'handles a profile without an install record: <case>' -TestCases @(
        @{ case = 'never had TAG'; marker = $false }
        @{ case = 'an older TAG'; marker = $true }
    ) {
        param($case, $marker)
        $fixture = New-InstallFixture -Root (Join-Path $TestDrive ('keep-first-' + $marker))
        foreach ($component in @('agents', 'hooks', 'skills')) {
            New-Item -ItemType Directory -Path (Join-Path $fixture.Target $component) -Force | Out-Null
        }
        if ($marker) { Set-Content -LiteralPath (Join-Path $fixture.Target '.the-agent-guild-version') -Value "version=1.0`nupdated=01-June-2026" }
        Set-Content -LiteralPath (Join-Path $fixture.Target 'agents\current.txt') -Value 'agents current'
        Set-Content -LiteralPath (Join-Path $fixture.Target 'hooks\current.txt') -Value 'older content'
        Set-Content -LiteralPath (Join-Path $fixture.Target 'skills\mine.txt') -Value 'mine'

        $result = Invoke-TestInstaller -Fixture $fixture
        $result.ExitCode | Should -Be 0 -Because $result.Output

        $expected = if ($marker) { @('hooks/current.txt', 'skills/mine.txt') } else { @('hooks/current.txt') }
        (@(Get-SavedPath -Fixture $fixture) | Sort-Object) | Should -Be $expected
        Test-Path -LiteralPath (Join-Path $fixture.Target 'skills\mine.txt') | Should -Be (-not $marker)
        if ($marker) { $result.Output | Should -Match 'older TAG' }
        Test-Path -LiteralPath (Join-Path $fixture.Target 'tag\install-manifest.json') | Should -BeTrue
    }

    It 'treats an invalid install record as missing and rewrites it: <case>' -TestCases @(
        @{ case = 'broken'; json = '{' }
        @{ case = 'empty'; json = '' }
        @{ case = 'null'; json = 'null' }
        @{ case = 'array'; json = '[]' }
        @{ case = 'version'; json = '{"version":2,"files":{}}' }
        @{ case = 'files'; json = '{"version":1,"files":[]}' }
        @{ case = 'hash'; json = '{"version":1,"files":{"agents/current.txt":5}}' }
    ) {
        param($case, $json)
        $fixture = New-InstalledFixture -Name "keep-invalid-$case"
        $manifestPath = Join-Path $fixture.Target 'tag\install-manifest.json'
        [IO.File]::WriteAllText($manifestPath, $json)
        Set-Content -LiteralPath (Join-Path $fixture.Target 'agents\mine.txt') -Value 'mine'

        $result = Invoke-TestInstaller -Fixture $fixture
        $result.ExitCode | Should -Be 0 -Because $result.Output

        @(Get-SavedPath -Fixture $fixture) | Should -Be @('agents/mine.txt')
        $result.Output | Should -Match 'older TAG'
        (Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json).version | Should -Be 1
    }

    It 'saves Unicode and bracket names' {
        $fixture = New-InstalledFixture -Name 'keep-unicode'
        Remove-Item -LiteralPath (Join-Path $fixture.Target 'tag\install-manifest.json')
        $folder = 'mia-' + [char]0x00E9 + [char]0x03BB + ' [1]'
        $file = [string][char]0x65E5 + [char]0x672C + ' [draft] notes.md'
        $directory = Join-Path $fixture.Target "skills\$folder"
        [IO.Directory]::CreateDirectory($directory) | Out-Null
        [IO.File]::WriteAllText((Join-Path $directory $file), 'unicode content')

        $result = Invoke-TestInstaller -Fixture $fixture
        $result.ExitCode | Should -Be 0 -Because $result.Output

        @(Get-SavedPath -Fixture $fixture) | Should -Be @("skills/$folder/$file")
        [IO.File]::ReadAllText((Join-Path @(Get-SavedFolder -Fixture $fixture)[0].FullName "skills\$folder\$file")) |
            Should -BeExactly 'unicode content'
    }

    It 'lists at most ten paths in the warning but saves them all' {
        $fixture = New-InstalledFixture -Name 'keep-many'
        foreach ($number in 101..114) {
            Set-Content -LiteralPath (Join-Path $fixture.Target "agents\mine-$number.txt") -Value $number
        }
        Remove-Item -LiteralPath (Join-Path $fixture.Target 'tag\install-manifest.json')

        $result = Invoke-TestInstaller -Fixture $fixture
        $result.ExitCode | Should -Be 0 -Because $result.Output

        @(Get-SavedPath -Fixture $fixture).Count | Should -Be 14
        $result.Output | Should -Match '14 file\(s\)'
        @([regex]::Matches($result.Output, 'agents/mine-\d+\.txt')).Count | Should -Be 10
        $result.Output | Should -Match 'and 4 more'
    }

    It 'changes nothing when the copy of personal files fails' {
        $fixture = New-InstalledFixture -Name 'keep-copy-failure'
        Set-Content -LiteralPath (Join-Path $fixture.Target 'agents\current.txt') -Value 'my edit'
        Set-Content -LiteralPath (Join-Path $fixture.Target 'agents\mine.txt') -Value 'mine'
        Set-Content -LiteralPath (Join-Path $fixture.Source 'agents\current.txt') -Value 'next release'
        $before = @(Get-TreeState -Root $fixture.Target)
        Mock Copy-Item { throw 'Simulated backup failure' } -ParameterFilter {
            $Destination -match '[\\/]tag[\\/]backups[\\/]'
        }

        { Invoke-TestInstallerInProcess -Fixture $fixture } |
            Should -Throw '*nothing was changed*Simulated backup failure*'

        (@(Get-TreeState -Root $fixture.Target) -join "`n") | Should -BeExactly ($before -join "`n")
    }

    It 'keeps the copy and the old install record when the install rolls back' {
        $fixture = New-InstalledFixture -Name 'keep-rollback'
        Set-Content -LiteralPath (Join-Path $fixture.Target 'agents\mine.txt') -Value 'mine'
        Set-Content -LiteralPath (Join-Path $fixture.Target 'agents\current.txt') -Value 'my edit'
        Set-Content -LiteralPath (Join-Path $fixture.Source 'agents\current.txt') -Value 'next release'
        $manifestPath = Join-Path $fixture.Target 'tag\install-manifest.json'
        $before = [Convert]::ToBase64String([IO.File]::ReadAllBytes($manifestPath))
        Mock Move-Item { throw 'Simulated activation failure' } -ParameterFilter {
            $LiteralPath -match '[\\/]staged[\\/]skills$'
        }

        { Invoke-TestInstallerInProcess -Fixture $fixture } |
            Should -Throw '*previous profile restored*Simulated activation failure*tag*backups*'

        @(Get-SavedPath -Fixture $fixture) | Should -Be @('agents/current.txt')
        Get-Content -LiteralPath (Join-Path $fixture.Target 'agents\current.txt') | Should -Be 'my edit'
        Get-Content -LiteralPath (Join-Path $fixture.Target 'agents\mine.txt') | Should -Be 'mine'
        [Convert]::ToBase64String([IO.File]::ReadAllBytes($manifestPath)) | Should -BeExactly $before
    }

    It 'lists what WhatIf would save without writing: <case>' -TestCases @(
        @{ case = 'recorded'; recorded = $true }
        @{ case = 'unrecorded'; recorded = $false }
    ) {
        param($case, $recorded)
        $fixture = New-InstalledFixture -Name "keep-whatif-$case"
        if (-not $recorded) { Remove-Item -LiteralPath (Join-Path $fixture.Target 'tag') -Recurse -Force }
        Set-Content -LiteralPath (Join-Path $fixture.Target 'hooks\mine.txt') -Value 'mine'
        Set-Content -LiteralPath (Join-Path $fixture.Target 'agents\current.txt') -Value 'my edit'
        $before = @(Get-TreeState -Root $fixture.Target)

        $result = Invoke-TestInstaller -Fixture $fixture -Arguments @('-WhatIf')
        $result.ExitCode | Should -Be 0 -Because $result.Output

        $result.Output | Should -Match 'What if:.*Save a copy.*agents[\\/]current\.txt'
        if ($recorded) { $result.Output | Should -Not -Match 'What if:.*Save a copy.*mine\.txt' }
        else { $result.Output | Should -Match 'What if:.*Save a copy.*hooks[\\/]mine\.txt' }
        (@(Get-TreeState -Root $fixture.Target) -join "`n") | Should -BeExactly ($before -join "`n")
    }

    It 'keeps a link inside a managed directory without following it: <case>' -TestCases @(
        @{ case = 'recorded'; recorded = $true }
        @{ case = 'unrecorded'; recorded = $false }
    ) {
        param($case, $recorded)
        $fixture = New-InstalledFixture -Name "keep-nested-link-$case"
        $outside = Join-Path $TestDrive "keep-nested-link-outside-$case"
        New-Item -ItemType Directory -Path $outside, (Join-Path $fixture.Target 'skills\mine') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $outside 'keep.txt') -Value 'outside'
        $linkType = if ($IsWindows) { 'Junction' } else { 'SymbolicLink' }
        New-Item -ItemType $linkType -Path (Join-Path $fixture.Target 'skills\mine\linked') -Target $outside | Out-Null
        if (-not $recorded) { Remove-Item -LiteralPath (Join-Path $fixture.Target 'tag\install-manifest.json') }

        $result = Invoke-TestInstaller -Fixture $fixture
        $result.ExitCode | Should -Be 0 -Because $result.Output

        Get-SavedFolder -Fixture $fixture | Should -BeNullOrEmpty
        Get-Content -LiteralPath (Join-Path $outside 'keep.txt') | Should -Be 'outside'
        $link = Join-Path $fixture.Target 'skills\mine\linked'
        Test-Path -LiteralPath $link | Should -Be $recorded
        if ($recorded) {
            (Get-Item -LiteralPath $link -Force).LinkTarget | Should -Be $outside
            $result.Output | Should -Not -Match 'WARNING'
        }
        else { $result.Output | Should -Match 'WARNING: .*[Ll]ink.*[\s\S]*skills/mine/linked' }
    }

    It 'puts links back when an install rolls back after moving them' {
        $fixture = New-InstalledFixture -Name 'keep-link-rollback'
        $outside = Join-Path $TestDrive 'keep-link-rollback-outside'
        New-Item -ItemType Directory -Path $outside -Force | Out-Null
        $linkType = if ($IsWindows) { 'Junction' } else { 'SymbolicLink' }
        foreach ($name in 'first', 'second') { New-Item -ItemType $linkType -Path (Join-Path $fixture.Target "skills\$name") -Target $outside | Out-Null }
        $script:LinkMoves = 0
        Mock Move-Item { throw 'Simulated link failure' } -ParameterFilter {
            $LiteralPath -match '[\\/]backup[\\/]skills[\\/](first|second)$' -and (++$script:LinkMoves) -eq 2
        }

        { Invoke-TestInstallerInProcess -Fixture $fixture } | Should -Throw '*previous profile restored*Simulated link failure*'
        foreach ($name in 'first', 'second') {
            (Get-Item -LiteralPath (Join-Path $fixture.Target "skills\$name") -Force).LinkTarget | Should -Be $outside
        }
        Get-Content -LiteralPath (Join-Path $fixture.Target 'skills\current.txt') | Should -Be 'skills current'
    }

    It 'checks a packaged release against its file list: <case>' -TestCases @(
        @{ case = 'intact'; pattern = 'Checked 7 release files' }
        @{ case = 'changed'; pattern = 'agents/current\.txt \(changed\)' }
        @{ case = 'added'; pattern = 'hooks/extra\.ps1 \(not in the release\)' }
        @{ case = 'missing'; pattern = 'skills/current\.txt \(missing\)' }
        @{ case = 'installer'; pattern = 'install\.ps1 \(changed\)' }
        @{ case = 'broken list'; pattern = 'not valid' }
    ) {
        param($case, $pattern)
        $fixture = New-InstallFixture -Root (Join-Path $TestDrive ('verify-' + $case.Replace(' ', '-')))
        $lines = foreach ($file in Get-ChildItem -LiteralPath $fixture.Source -Recurse -File -Force) {
            $relative = $file.FullName.Substring($fixture.Source.Length + 1).Replace('\', '/')
            (Get-FileHash -LiteralPath $file.FullName).Hash.ToLowerInvariant() + '  ' + $relative
        }
        [IO.File]::WriteAllText((Join-Path $fixture.Source 'release-files.sha256'), (($lines -join "`n") + "`n"))
        switch ($case) {
            'changed' { Set-Content -LiteralPath (Join-Path $fixture.Source 'agents\current.txt') -Value 'tampered' }
            'added' { Set-Content -LiteralPath (Join-Path $fixture.Source 'hooks\extra.ps1') -Value 'x' }
            'missing' { Remove-Item -LiteralPath (Join-Path $fixture.Source 'skills\current.txt') }
            'installer' { Add-Content -LiteralPath (Join-Path $fixture.Source 'install.ps1') -Value '# changed' }
            'broken list' { Set-Content -LiteralPath (Join-Path $fixture.Source 'release-files.sha256') -Value 'nonsense' }
        }

        $result = Invoke-TestInstaller -Fixture $fixture
        # PowerShell wraps long error lines.
        ($result.Output -replace '\s*\r?\n\s*\|?\s*', ' ') | Should -Match $pattern
        if ($case -eq 'intact') { $result.ExitCode | Should -Be 0 -Because $result.Output; return }
        $result.ExitCode | Should -Not -Be 0
        @(Get-ChildItem -LiteralPath $fixture.Target -Force).Count | Should -Be 0 -Because 'nothing may change'
    }

    It 'refuses a link at <path> before changing anything' -TestCases @(
        @{ path = 'tag' }
        @{ path = 'tag\backups' }
        @{ path = 'tag\install-manifest.json' }
    ) {
        param($path)
        $fixture = New-InstallFixture -Root (Join-Path $TestDrive ('keep-link-' + ($path -replace '\\', '-')))
        $outside = Join-Path $TestDrive ('keep-link-outside-' + ($path -replace '\\', '-'))
        New-Item -ItemType Directory -Path $outside -Force | Out-Null
        $link = Join-Path $fixture.Target $path
        New-Item -ItemType Directory -Path (Split-Path -Parent $link) -Force | Out-Null
        $linkType = if ($IsWindows) { 'Junction' } else { 'SymbolicLink' }
        New-Item -ItemType $linkType -Path $link -Target $outside | Out-Null

        $result = Invoke-TestInstaller -Fixture $fixture

        $result.ExitCode | Should -Not -Be 0
        $result.Output | Should -Match 'symlink or junction'
        Test-Path -LiteralPath (Join-Path $fixture.Target 'agents') | Should -BeFalse
        @(Get-ChildItem -LiteralPath $outside -Force).Count | Should -Be 0
    }

    It 'leaves other content in the tag folder untouched' {
        $fixture = New-InstallFixture -Root (Join-Path $TestDrive 'keep-observe')
        $observe = Join-Path $fixture.Target 'tag\observe'
        New-Item -ItemType Directory -Path $observe -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $observe 'events.jsonl') -Value '{}'

        $result = Invoke-TestInstaller -Fixture $fixture
        $result.ExitCode | Should -Be 0 -Because $result.Output
        Get-Content -LiteralPath (Join-Path $observe 'events.jsonl') | Should -Be '{}'
    }

    It 'only warns when the install record cannot be written' {
        $fixture = New-InstallFixture -Root (Join-Path $TestDrive 'keep-record-failure')
        New-Item -ItemType Directory -Path (Join-Path $fixture.Target 'tag\install-manifest.json') -Force | Out-Null

        $result = Invoke-TestInstaller -Fixture $fixture

        $result.ExitCode | Should -Be 0 -Because $result.Output
        $result.Output | Should -Match 'WARNING: .*install record'
        Get-Content -LiteralPath (Join-Path $fixture.Target 'agents\current.txt') | Should -Be 'agents current'
        @(Get-ChildItem -LiteralPath (Join-Path $fixture.Target 'tag') -Filter '*.tmp' -Force).Count | Should -Be 0
    }

    It 'saves edits and keeps personal files during an MCP registration run' {
        $fixture = New-InstallFixture -Root (Join-Path $TestDrive 'keep-register')
        $package = Join-Path $fixture.Source 'mcp\tag-data-privacy'
        $bin = Join-Path $TestDrive 'keep-register-bin'
        New-Item -ItemType Directory -Path $package, $bin -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $package 'config.empty.json') -Value '{"version":1,"data_sources":{}}'
        Set-Content -LiteralPath (Join-Path $bin 'uv.cmd') -Value "@echo off`r`nexit /b 0"
        $previousPath = $env:PATH
        try {
            $env:PATH = "$bin$([IO.Path]::PathSeparator)$previousPath"
            $first = Invoke-TestInstaller -Fixture $fixture -Arguments @('-RegisterMcp')
            Set-Content -LiteralPath (Join-Path $fixture.Target 'mcp\mine.txt') -Value 'mine'
            Set-Content -LiteralPath (Join-Path $fixture.Target 'mcp\current.txt') -Value 'my edit'
            $second = Invoke-TestInstaller -Fixture $fixture -Arguments @('-RegisterMcp')
        }
        finally {
            $env:PATH = $previousPath
        }
        $first.ExitCode | Should -Be 0 -Because $first.Output
        $second.ExitCode | Should -Be 0 -Because $second.Output
        @(Get-SavedPath -Fixture $fixture) | Should -Be @('mcp/current.txt')
        Get-Content -LiteralPath (Join-Path $fixture.Target 'mcp\mine.txt') | Should -Be 'mine'
    }
}

Describe 'Uninstall' {
    BeforeAll {
        function Get-RelativeFile {
            param([string]$Root)
            Get-ChildItem -LiteralPath $Root -Recurse -File -Force |
                ForEach-Object { $_.FullName.Substring($Root.Length + 1).Replace('\', '/') } | Sort-Object
        }

        function New-UninstallFixture {
            [CmdletBinding(SupportsShouldProcess)]
            [OutputType([hashtable])]
            param([string]$Name)
            if (-not $PSCmdlet.ShouldProcess($Name, 'Create and install an isolated fixture')) { return }
            $fixture = New-InstallFixture -Root (Join-Path $TestDrive $Name)
            foreach ($file in 'skills\alpha\SKILL.md', 'skills\alpha\scripts\run.py', 'hooks\the-agent-guild-core.json',
                'hooks\the-agent-guild-guards.json', 'hooks\the-agent-guild-observe\usage-registration.json.template') {
                $path = Join-Path $fixture.Source $file
                New-Item -ItemType Directory -Path (Split-Path $path) -Force | Out-Null
                Set-Content -LiteralPath $path -Value "{}"
            }
            $result = Invoke-TestInstaller -Fixture $fixture
            $result.ExitCode | Should -Be 0 -Because $result.Output
            return $fixture
        }
    }

    It 'removes every unchanged TAG file, keeps yours, and saves a copy' {
        $fixture = New-UninstallFixture 'uninstall-plain'
        $target = $fixture.Target
        $installed = Get-Content -LiteralPath (Join-Path $target 'tag\install-manifest.json') -Raw | ConvertFrom-Json -AsHashtable
        Set-Content -LiteralPath (Join-Path $target 'agents\mine.agent.md') -Value 'mine'
        Set-Content -LiteralPath (Join-Path $target 'skills\alpha\SKILL.md') -Value 'edited'
        Set-Content -LiteralPath (Join-Path $target 'settings.json') -Value 'other'
        # Turned off by the user, and turned on by enable-usage. Both are still TAG's own files.
        Rename-Item -LiteralPath (Join-Path $target 'hooks\the-agent-guild-guards.json') -NewName 'the-agent-guild-guards.json.disabled'
        Copy-Item -LiteralPath (Join-Path $target 'hooks\the-agent-guild-observe\usage-registration.json.template') -Destination (Join-Path $target 'hooks\the-agent-guild-usage.json')
        New-Item -ItemType Directory -Path (Join-Path $target 'skills\alpha\scripts\__pycache__'), (Join-Path $target 'tag\observe') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $target 'skills\alpha\scripts\__pycache__\run.pyc') -Value 'cache'
        Set-Content -LiteralPath (Join-Path $target 'tag\observe\events-20261220.jsonl') -Value 'history'

        $result = Invoke-TestInstaller -Fixture $fixture -Arguments @('-Uninstall')
        $result.ExitCode | Should -Be 0 -Because $result.Output
        $result.Output | Should -Match 'skills/alpha/SKILL\.md'
        $saved = @(Get-ChildItem -LiteralPath (Join-Path $target 'tag\backups') -Directory)
        $saved.Count | Should -Be 1
        $left = @(Get-RelativeFile $target | Where-Object { $_ -notlike 'tag/backups/*' })
        $left | Should -Be @('agents/mine.agent.md', 'settings.json', 'skills/alpha/SKILL.md', 'tag/observe/events-20261220.jsonl')
        Test-Path -LiteralPath (Join-Path $target 'hooks') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $target 'skills\alpha\scripts') | Should -BeFalse
        $copies = @(Get-RelativeFile $saved[0].FullName)
        foreach ($file in $installed.files.Keys | Where-Object { $_ -notin 'skills/alpha/SKILL.md', 'hooks/the-agent-guild-guards.json' }) { $copies | Should -Contain $file }
        $copies | Should -Contain 'hooks/the-agent-guild-guards.json.disabled'
        $copies | Should -Contain 'tag/install-manifest.json'

        # A second run has nothing to work with, and a new install starts clean.
        (Invoke-TestInstaller -Fixture $fixture -Arguments @('-Uninstall')).ExitCode | Should -Not -Be 0
        (Invoke-TestInstaller -Fixture $fixture).ExitCode | Should -Be 0
    }

    It 'removes the MCP registration and privacy flag, and keeps other servers and your data' {
        $fixture = New-UninstallFixture 'uninstall-mcp'
        $data = New-Item -ItemType Directory -Path (Join-Path $fixture.Target 'tag-data-privacy')
        Set-Content -LiteralPath (Join-Path $data.FullName 'config.json') -Value '{}'
        $null = New-Item -ItemType File -Path (Join-Path $data.FullName 'block-mssql-tool')
        $config = Join-Path $fixture.Target 'mcp-config.json'
        [System.IO.File]::WriteAllText($config, '{"mcpServers":{"other":{"keep":true},"tag-data-privacy":{"command":"uv"}}}')
        $result = Invoke-TestInstaller -Fixture $fixture -Arguments @('-Uninstall')
        $result.ExitCode | Should -Be 0 -Because $result.Output
        @((Get-Content -LiteralPath $config -Raw | ConvertFrom-Json).mcpServers.PSObject.Properties.Name) | Should -Be @('other')
        Get-ChildItem -LiteralPath $data.FullName -Force | Select-Object -ExpandProperty Name | Should -Be @('config.json')
    }

    It 'changes nothing with -WhatIf, and lists what it would remove and keep' {
        $fixture = New-UninstallFixture 'uninstall-whatif'
        Set-Content -LiteralPath (Join-Path $fixture.Target 'skills\alpha\SKILL.md') -Value 'edited'
        $before = @(Get-RelativeFile $fixture.Target)
        $result = Invoke-TestInstaller -Fixture $fixture -Arguments @('-Uninstall', '-WhatIf')
        $result.ExitCode | Should -Be 0 -Because $result.Output
        $result.Output | Should -Match 'What if:.*Remove'
        $result.Output | Should -Match 'skills/alpha/SKILL\.md'
        @(Get-RelativeFile $fixture.Target) | Should -Be $before
    }

    It 'stops without changes when <Case>' -TestCases @(
        @{ Case = 'there is no install record'; Break = { param($t) Remove-Item -LiteralPath (Join-Path $t 'tag\install-manifest.json') }; Expected = 'install record' }
        @{ Case = 'the install record points outside'; Expected = 'install record'; Break = {
                param($t) [System.IO.File]::WriteAllText((Join-Path $t 'tag\install-manifest.json'), '{"version":1,"files":{"agents/../../x.txt":"' + ('0' * 64) + '"}}') } }
        @{ Case = 'mcp-config.json is invalid'; Break = { param($t) [System.IO.File]::WriteAllText((Join-Path $t 'mcp-config.json'), '{') }; Expected = 'mcp-config\.json' }
    ) {
        param($Case, $Break, $Expected)
        $fixture = New-UninstallFixture ('uninstall-stop-' + ($Case -replace '\W', '-'))
        & $Break $fixture.Target
        $before = @(Get-RelativeFile $fixture.Target)
        $result = Invoke-TestInstaller -Fixture $fixture -Arguments @('-Uninstall')
        $result.ExitCode | Should -Not -Be 0
        $result.Output | Should -Match $Expected
        @(Get-RelativeFile $fixture.Target) | Should -Be $before
    }

    It 'puts every file back when a step fails' {
        $fixture = New-UninstallFixture 'uninstall-rollback'
        $before = @(Get-RelativeFile $fixture.Target)
        $script = Join-Path $fixture.Source 'install.ps1'
        $source = [System.IO.File]::ReadAllText($script)
        $marker = '        # The registration goes last, because it restores itself.'
        $source.Contains($marker) | Should -BeTrue
        [System.IO.File]::WriteAllText($script, $source.Replace($marker, "        throw 'simulated failure'"))
        $result = Invoke-TestInstaller -Fixture $fixture -Arguments @('-Uninstall')
        $result.ExitCode | Should -Not -Be 0
        $result.Output | Should -Match 'simulated failure'
        @(Get-RelativeFile $fixture.Target) | Should -Be $before
    }

    It 'cannot be combined with <Other>' -TestCases @(@{ Other = '-RegisterMcp' }, @{ Other = '-UnregisterMcp' }) {
        param($Other)
        $fixture = New-UninstallFixture "uninstall$Other"
        (Invoke-TestInstaller -Fixture $fixture -Arguments @('-Uninstall', $Other)).ExitCode | Should -Not -Be 0
        Test-Path -LiteralPath (Join-Path $fixture.Target 'agents\current.txt') | Should -BeTrue
    }
}
