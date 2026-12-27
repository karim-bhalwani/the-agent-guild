#Requires -Version 7.4
BeforeDiscovery {
    $corpus = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\..\fixtures\ai-skill-contract-corpus.json') -Raw | ConvertFrom-Json -AsHashtable
    $script:Asserted = @($corpus['cases'] | Where-Object label -NE 'gap' | ForEach-Object { @{ Case = $_ } })
    $script:Gaps = @($corpus['cases'] | Where-Object label -EQ 'gap' | ForEach-Object { @{ Case = $_ } })
}

BeforeAll {
    . (Join-Path $PSScriptRoot '..\HookTestHelpers.ps1')
    $script:RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path
    $script:Advisor = Join-Path $script:RepoRoot 'hooks\the-agent-guild-core\file-advisors.ps1'
    $script:Library = Join-Path $script:RepoRoot 'hooks\the-agent-guild-ai\skill-contract.ps1'
    . $script:Library

    function Invoke-SkillEdit {
        param([string]$Workspace, [string]$Path, [string]$Advisor = $script:Advisor, [string]$Tool = 'edit')
        $arguments = if ($Tool -eq 'apply_patch') { "*** Begin Patch`n*** Update File: $Path`n@@`n+x`n*** End Patch`n" } else { @{ path = $Path } }
        $payload = @{
            sessionId = 'x'; timestamp = 1; cwd = $Workspace; toolName = $Tool; toolArgs = $arguments
            toolResult = @{ resultType = 'success'; textResultForLlm = '' }
        } | ConvertTo-Json -Depth 5 -Compress
        Invoke-TestHook -Mode '-File' -Target $Advisor -Payload $payload -WorkingDirectory $Workspace -Environment @{ TAG_OBSERVE = 'off' }
    }
}

Describe 'ai.skill-contract' {
    It 'AC-A1-1 AC-A1-2 gives the labelled answer for <Case.id>' -ForEach $script:Asserted {
        @(Get-SkillContractIssue -RelativePath $Case['path'].Replace('/', '\') -Text $Case['content']) | Should -Be @($Case['expected'])
    }

    It 'AC-A1-3 stays silent about the documented gap <Case.id>' -ForEach $script:Gaps {
        @(Get-SkillContractIssue -RelativePath $Case['path'].Replace('/', '\') -Text $Case['content']).Count | Should -Be 0
    }

    It 'AC-A1-2 finds nothing in the skills that TAG ships' {
        $skills = @(Get-ChildItem -LiteralPath (Join-Path $script:RepoRoot 'skills') -Directory |
                Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'SKILL.md') })
        $skills.Count | Should -BeGreaterThan 20
        foreach ($skill in $skills) {
            $text = [System.IO.File]::ReadAllText((Join-Path $skill.FullName 'SKILL.md'))
            @(Get-SkillContractIssue -RelativePath "skills\$($skill.Name)\SKILL.md" -Text $text).Count | Should -Be 0 -Because $skill.Name
        }
    }

    It 'AC-A1-4 has a message for every issue, and the message never quotes the file' {
        $corpus = Get-Content -LiteralPath (Join-Path $script:RepoRoot 'tests\fixtures\ai-skill-contract-corpus.json') -Raw | ConvertFrom-Json
        $codes = @($corpus.cases | ForEach-Object { $_.expected } | Select-Object -Unique)
        $codes.Count | Should -Be 3
        foreach ($code in $codes) { Get-SkillContractMessage -Issue $code | Should -Match '^ai\.skill-contract: .{40,}\.$' }
        $message = Get-SkillContractMessage -Issue (Get-SkillContractIssue -RelativePath '.github\skills\private-folder\SKILL.md' -Text "---`nname: private-name`ndescription: private text: more`n---`n")
        $message | Should -Not -Match 'private'
        $message | Should -Match 'needs quotes'
    }

    It 'AC-A1-4 reaches the agent through the file advisors for <_>' -ForEach 'edit', 'create', 'apply_patch' {
        $workspace = Join-Path $TestDrive "advisor-$_"
        $folder = Join-Path $workspace '.github\skills\private-folder'
        New-Item -ItemType Directory -Path $folder -Force | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $folder 'SKILL.md'), "---`nname: private-name`ndescription: Use when: private.`n---`n")
        $before = (Get-FileHash -LiteralPath (Join-Path $folder 'SKILL.md')).Hash
        $result = Invoke-SkillEdit -Workspace $workspace -Path '.github/skills/private-folder/SKILL.md' -Tool $_
        $result.ExitCode | Should -Be 0 -Because $result.Stderr
        $result.Stderr | Should -BeNullOrEmpty
        $output = $result.Stdout | ConvertFrom-Json -AsHashtable
        @($output.Keys) | Should -Be @('additionalContext')
        $output['additionalContext'] | Should -BeExactly (Get-SkillContractMessage -Issue 'frontmatter-yaml')
        (Get-FileHash -LiteralPath (Join-Path $folder 'SKILL.md')).Hash | Should -Be $before
    }

    It 'AC-A1-5 keeps the other advisors working when the check is <State>' -ForEach @(
        @{ State = 'missing'; Text = $null }
        @{ State = 'broken'; Text = 'function {' }
        @{ State = 'throwing'; Text = 'throw "private-detail"' }
    ) {
        $root = Join-Path $TestDrive "hooks-$State"
        New-Item -ItemType Directory -Path "$root\the-agent-guild-core", "$root\the-agent-guild-ai" -Force | Out-Null
        Copy-Item -LiteralPath $script:Advisor -Destination "$root\the-agent-guild-core"
        if ($Text) { Set-Content -LiteralPath "$root\the-agent-guild-ai\skill-contract.ps1" -Value $Text }
        $workspace = Join-Path $TestDrive "workspace-$State"
        New-Item -ItemType Directory -Path "$workspace\skills\one" -Force | Out-Null
        Set-Content -LiteralPath "$workspace\skills\one\SKILL.md" -Value '[missing](missing.md)'
        $result = Invoke-SkillEdit -Workspace $workspace -Path 'skills/one/SKILL.md' -Advisor "$root\the-agent-guild-core\file-advisors.ps1"
        $result.ExitCode | Should -Be 0
        ($result.Stdout | ConvertFrom-Json).additionalContext | Should -Match '^core\.local-links:'
        if ($Text) { $result.Stderr.Trim() | Should -BeExactly 'The Agent Guild file advisors: the skill check could not run.' }
        else { $result.Stderr | Should -BeNullOrEmpty }
    }

    It 'AC-A1-6 checks a file of the largest size quickly' {
        $text = "---`nname: my-skill`ndescription: Does a thing.`n" + ("key: value`n" * 11000) + "---`n"
        $null = Get-SkillContractIssue -RelativePath 'skills\my-skill\SKILL.md' -Text $text
        $clock = [System.Diagnostics.Stopwatch]::StartNew()
        $null = Get-SkillContractIssue -RelativePath 'skills\my-skill\SKILL.md' -Text $text
        $clock.ElapsedMilliseconds | Should -BeLessThan 1000
    }

    It 'AC-A1-6 checks a <Case> quickly' -ForEach @(
        @{ Case = 'long run of spaces in a value'; Line = 'description: a' + (' ' * 120000) + 'b' }
        @{ Case = 'long run of spaces after a quoted value'; Line = 'description: "a"' + (' ' * 120000) + 'b' }
        @{ Case = 'long run of spaces after a key'; Line = 'description' + (' ' * 120000) + 'b' }
        @{ Case = 'long run of quotes'; Line = 'description: ' + ("'" * 120000) + 'b' }
        @{ Case = 'long run of comment signs'; Line = 'description: a' + (' #' * 60000) }
    ) {
        $text = "---`nname: my-skill`n$Line`n---`n"
        $clock = [System.Diagnostics.Stopwatch]::StartNew()
        $null = Get-SkillContractIssue -RelativePath 'skills\my-skill\SKILL.md' -Text $text
        $clock.ElapsedMilliseconds | Should -BeLessThan 1000
    }
}
