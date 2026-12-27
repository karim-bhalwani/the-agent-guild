BeforeAll {
    . (Join-Path $PSScriptRoot '..\HookTestHelpers.ps1')
    $script:RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path
    $script:Pwsh = (Get-Command pwsh -CommandType Application | Select-Object -First 1).Source

    function Invoke-InventoryCli {
        param([string]$ProfileRoot, [string[]]$Arguments)
        $previousHome = $env:COPILOT_HOME
        $previousObserve = $env:TAG_OBSERVE
        $PSNativeCommandUseErrorActionPreference = $false # doctor exits 2 on purpose
        try {
            $env:COPILOT_HOME = $ProfileRoot
            Remove-Item Env:TAG_OBSERVE -ErrorAction Ignore
            $cli = Join-Path $ProfileRoot 'hooks\the-agent-guild-observe\tag-observe.ps1'
            $output = & $script:Pwsh -NoProfile -File $cli @Arguments 2>&1 | Out-String
            return @{ ExitCode = $LASTEXITCODE; Output = $output }
        }
        finally {
            if ($null -eq $previousHome) { Remove-Item Env:COPILOT_HOME -ErrorAction Ignore } else { $env:COPILOT_HOME = $previousHome }
            if ($null -eq $previousObserve) { Remove-Item Env:TAG_OBSERVE -ErrorAction Ignore } else { $env:TAG_OBSERVE = $previousObserve }
        }
    }

    function Get-DashboardHtml {
        param([string]$ProfileRoot)
        $result = Invoke-InventoryCli $ProfileRoot @('dashboard', '-NoOpen')
        $result.ExitCode | Should -Be 0 -Because $result.Output
        [System.IO.File]::ReadAllText((Join-Path $ProfileRoot 'tag\observe\reports\dashboard.html'))
    }

    $script:Installed = Join-Path ([System.IO.Path]::GetFullPath($TestDrive)) 'installed'
    $install = Invoke-TestHook -Mode '-File' -Target (Join-Path $script:RepoRoot 'install.ps1') `
        -WorkingDirectory $TestDrive -Environment @{ INSTALL_TARGET_ROOT = $script:Installed; COPILOT_HOME = $script:Installed }
    $install.ExitCode | Should -Be 0 -Because ($install.Stdout + $install.Stderr)
    $script:AgentCount = @(Get-ChildItem -LiteralPath (Join-Path $script:RepoRoot 'agents') -Filter '*.agent.md').Count
    $script:SkillCount = @(Get-ChildItem -LiteralPath (Join-Path $script:RepoRoot 'skills') -Directory |
            Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'SKILL.md') }).Count
    $script:InstructionCount = @(Get-ChildItem -LiteralPath (Join-Path $script:RepoRoot 'instructions') -Filter '*.instructions.md').Count
}

Describe 'TAG Observe component inventory' {
    BeforeEach {
        $script:Profile = Join-Path ([System.IO.Path]::GetFullPath($TestDrive)) ([guid]::NewGuid().ToString('N'))
        Copy-Item -LiteralPath $script:Installed -Destination $script:Profile -Recurse
        $script:Record = Join-Path $script:Profile 'tag\install-manifest.json'
        $script:Skill = Join-Path $script:Profile 'skills\implementer\SKILL.md'
    }

    It 'AC-USE-1 reports every component of an intact profile as ok' {
        $result = Invoke-InventoryCli $script:Profile @('report')
        $result.ExitCode | Should -Be 0 -Because $result.Output
        $result.Output | Should -Match "Agents: $script:AgentCount recorded; ok: $script:AgentCount; changed: 0; missing: 0; unknown: 0"
        $result.Output | Should -Match "Skills: $script:SkillCount recorded; ok: $script:SkillCount; changed: 0; missing: 0; unknown: 0"
        $result.Output | Should -Match "Instructions: $script:InstructionCount recorded; ok: $script:InstructionCount; changed: 0; missing: 0; unknown: 0"
        $result.Output | Should -Match 'MCP server: 1 recorded; ok: 1; changed: 0; missing: 0; unknown: 0'
        $result.Output | Should -Match 'Files not from TAG: 0'
        $doctor = Invoke-InventoryCli $script:Profile @('doctor')
        $doctor.ExitCode | Should -Be 0 -Because $doctor.Output
        $doctor.Output | Should -Match '(?m)^PASS inventory: '
    }

    It 'AC-USE-1 and AC-USE-2 warn about a changed component without failing' {
        [System.IO.File]::AppendAllText($script:Skill, 'local edit')
        $result = Invoke-InventoryCli $script:Profile @('doctor')
        $result.ExitCode | Should -Be 0 -Because $result.Output
        $result.Output | Should -Match '(?m)^WARN inventory\.skill\.implementer: changed \(skills/implementer/SKILL\.md\)'
        $result.Output | Should -Not -Match '(?m)^PASS inventory: '
    }

    It 'AC-USE-1 and AC-USE-2 fail for a missing component, which outranks changed' {
        $extra = @(Get-ChildItem -LiteralPath (Split-Path $script:Skill) -Recurse -File | Where-Object FullName -NE $script:Skill)[0]
        [System.IO.File]::AppendAllText($extra.FullName, 'local edit')
        Remove-Item -LiteralPath $script:Skill
        Remove-Item -LiteralPath (Join-Path $script:Profile 'agents\guardian.agent.md')
        $result = Invoke-InventoryCli $script:Profile @('doctor')
        $result.ExitCode | Should -Be 2 -Because $result.Output
        $result.Output | Should -Match '(?m)^FAIL inventory\.skill\.implementer: missing '
        $result.Output | Should -Match '(?m)^FAIL inventory\.agent\.guardian: missing \(agents/guardian\.agent\.md\)'
        $report = Invoke-InventoryCli $script:Profile @('report')
        $report.Output | Should -Match "Agents: $script:AgentCount recorded; ok: $($script:AgentCount - 1); changed: 0; missing: 1; unknown: 0"
    }

    It 'AC-USE-1 treats an install record that is <Case> as unknown' -TestCases @(
        @{ Case = 'absent'; Text = $null }
        @{ Case = 'not JSON'; Text = '{' }
        @{ Case = 'not an object'; Text = '7' }
        @{ Case = 'another version'; Text = '{"version":2,"files":{}}' }
        @{ Case = 'empty'; Text = '{"version":1,"files":{}}' }
        @{ Case = 'without a valid hash'; Text = '{"version":1,"files":{"agents/a.agent.md":"x"}}' }
        @{ Case = 'pointing outside'; Text = '{"version":1,"files":{"agents/../../secret.txt":"' + ('0' * 64) + '"}}' }
        @{ Case = 'using an absolute path'; Text = '{"version":1,"files":{"C:/secret.txt":"' + ('0' * 64) + '"}}' }
    ) {
        param($Text)
        if ($null -eq $Text) { Remove-Item -LiteralPath $script:Record } else { [System.IO.File]::WriteAllText($script:Record, $Text) }
        $result = Invoke-InventoryCli $script:Profile @('doctor')
        $result.ExitCode | Should -Be 0 -Because $result.Output
        $result.Output | Should -Match '(?m)^WARN inventory: no valid install record'
        $result.Output | Should -Not -Match 'secret\.txt'
        $report = Invoke-InventoryCli $script:Profile @('report')
        $report.Output | Should -Match 'Status: unknown \(no valid install record\)'
        $report.Output | Should -Not -Match 'Agents: '
    }

    It 'AC-USE-3 counts files that are not from TAG without naming them' {
        [System.IO.File]::WriteAllText((Join-Path $script:Profile 'agents\private-marker.agent.md'), 'x')
        $folder = New-Item -ItemType Directory -Path (Join-Path $script:Profile 'skills\private-marker')
        [System.IO.File]::WriteAllText((Join-Path $folder.FullName 'SKILL.md'), 'x')
        $cache = New-Item -ItemType Directory -Path (Join-Path $script:Profile 'skills\__pycache__') -Force
        [System.IO.File]::WriteAllText((Join-Path $cache.FullName 'x.pyc'), 'x')
        $venv = New-Item -ItemType Directory -Path (Join-Path $script:Profile 'mcp\tag-data-privacy\.venv') -Force
        [System.IO.File]::WriteAllText((Join-Path $venv.FullName 'x.py'), 'x')
        $report = Invoke-InventoryCli $script:Profile @('report')
        $report.Output | Should -Match 'Files not from TAG: 2'
        $doctor = Invoke-InventoryCli $script:Profile @('doctor')
        $doctor.ExitCode | Should -Be 0 -Because $doctor.Output
        $html = Get-DashboardHtml $script:Profile
        $html | Should -Match 'Files not from TAG: 2'
        foreach ($text in @($report.Output, $doctor.Output, $html)) { $text | Should -Not -Match 'private-marker' }
    }

    It 'does not follow a link, and reports the component as changed' {
        $outside = New-Item -ItemType Directory -Path (Join-Path $TestDrive ([guid]::NewGuid().ToString('N')))
        [System.IO.File]::WriteAllText((Join-Path $outside.FullName 'outside-marker.md'), 'x')
        $folder = Split-Path $script:Skill
        Remove-Item -LiteralPath $folder -Recurse -Force
        $null = New-Item -ItemType Junction -Path $folder -Target $outside.FullName
        try {
            $result = Invoke-InventoryCli $script:Profile @('report')
            $result.ExitCode | Should -Be 0 -Because $result.Output
            $result.Output | Should -Match '- skill implementer: changed '
            $result.Output | Should -Match 'Files not from TAG: 0'
            $result.Output | Should -Not -Match 'outside-marker'
        }
        finally { [System.IO.Directory]::Delete($folder) }
    }

    It 'reports a file it cannot read as unknown' {
        $stream = [System.IO.File]::Open($script:Skill, 'Open', 'Read', 'None')
        try { $result = Invoke-InventoryCli $script:Profile @('doctor') }
        finally { $stream.Dispose() }
        $result.ExitCode | Should -Be 0 -Because $result.Output
        $result.Output | Should -Match '(?m)^WARN inventory\.skill\.implementer: unknown '
    }

    It 'works when collection is off and stores nothing' {
        $null = Invoke-InventoryCli $script:Profile @('disable')
        $result = Invoke-InventoryCli $script:Profile @('report')
        $result.Output | Should -Match "Agents: $script:AgentCount recorded; ok: $script:AgentCount;"
        @(Get-ChildItem -LiteralPath (Join-Path $script:Profile 'tag\observe') -File).Name | Should -Be @('disabled')
    }

    It 'shows components in the dashboard with the same numbers as the report' {
        [System.IO.File]::AppendAllText($script:Skill, 'local edit')
        Remove-Item -LiteralPath (Join-Path $script:Profile 'agents\guardian.agent.md')
        $report = (Invoke-InventoryCli $script:Profile @('report')).Output
        $html = Get-DashboardHtml $script:Profile
        $html | Should -Match 'href="#components"'
        $html | Should -Match '<div class="table-wrap" role="region" tabindex="0" aria-label="Components table">'
        foreach ($label in @('Agents', 'Skills', 'Instructions', 'Hooks', 'MCP server', 'Shared files')) {
            $line = [regex]::Match($report, "$label`: (\d+) recorded; ok: (\d+); changed: (\d+); missing: (\d+); unknown: (\d+)")
            $line.Success | Should -BeTrue -Because $label
            $cells = (1..5 | ForEach-Object { "<td>$($line.Groups[$_].Value)</td>" }) -join ''
            $html | Should -Match ([regex]::Escape("<th scope=""row"">$label</th>$cells"))
        }
        $panel = [regex]::Match($html, '(?s)<section id="attention".*?</section>').Value
        $panel | Should -Match 'skill implementer <span class="badge status-changed">changed</span>'
        $panel | Should -Match 'agent guardian <span class="badge status-missing">missing</span>'
        $html | Should -Match 'does not show whether a component was used'
        $html | Should -Not -Match '(?i)<script|https?://'
    }

    It 'limits the attention panel when many components need attention' {
        Get-ChildItem -LiteralPath (Join-Path $script:Profile 'instructions') -File | Remove-Item
        $panel = [regex]::Match((Get-DashboardHtml $script:Profile), '(?s)<section id="attention".*?</section>').Value
        @([regex]::Matches($panel, '<li>instruction ')).Count | Should -Be 10
        $panel | Should -Match "and $($script:InstructionCount - 10) more components"
    }

    It 'explains a missing install record in the dashboard' {
        Remove-Item -LiteralPath $script:Record
        $html = Get-DashboardHtml $script:Profile
        $html | Should -Match 'No valid install record was found'
        $html | Should -Not -Match 'id="components-table"'
    }
}
