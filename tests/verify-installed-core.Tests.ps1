BeforeAll {
    $script:VerifierPath = Join-Path $PSScriptRoot '..\verify-installed-core.ps1'

    function Initialize-CoreVerificationFixture {
        [CmdletBinding()]
        [OutputType([hashtable])]
        param([Parameter(Mandatory)][string]$Root)

        $sourceRoot = Join-Path $Root ('approved source [{0}]' -f [char]0x03BB)
        $profileRoot = Join-Path $Root 'profile with spaces'
        $sourceHooks = Join-Path $sourceRoot 'hooks'
        $sourceCategory = Join-Path $sourceHooks 'the-agent-guild-core'
        $profileHooks = Join-Path $profileRoot 'hooks'
        New-Item -ItemType Directory -Path $sourceCategory, $profileHooks -Force | Out-Null

        $utf8 = [System.Text.UTF8Encoding]::new($false)
        [System.IO.File]::WriteAllText(
            (Join-Path $sourceRoot '.the-agent-guild-version'),
            "version=2.0`nupdated=14-December-2026`n",
            $utf8
        )
        [System.IO.File]::WriteAllText(
            (Join-Path $sourceCategory 'session-start.ps1'),
            '# synthetic startup hook',
            $utf8
        )
        [System.IO.File]::WriteAllText(
            (Join-Path $sourceCategory 'file-advisors.ps1'),
            '# synthetic post-tool hook',
            $utf8
        )
        $registration = @'
{
  "version": 1,
  "hooks": {
    "sessionStart": [{
      "type": "command",
      "powershell": "& (Join-Path -Path $(if ($env:COPILOT_HOME) { $env:COPILOT_HOME } elseif ($env:USERPROFILE) { Join-Path $env:USERPROFILE '.copilot' } else { Join-Path $HOME '.copilot' }) -ChildPath 'hooks' -AdditionalChildPath 'the-agent-guild-core', 'session-start.ps1')",
      "timeoutSec": 5
    }],
    "postToolUse": [{
      "type": "command",
      "matcher": "^(?:create|edit|apply_patch)$",
      "powershell": "& (Join-Path -Path $(if ($env:COPILOT_HOME) { $env:COPILOT_HOME } elseif ($env:USERPROFILE) { Join-Path $env:USERPROFILE '.copilot' } else { Join-Path $HOME '.copilot' }) -ChildPath 'hooks' -AdditionalChildPath 'the-agent-guild-core', 'file-advisors.ps1')",
      "timeoutSec": 5
    }]
  }
}
'@
        [System.IO.File]::WriteAllText(
            (Join-Path $sourceHooks 'the-agent-guild-core.json'),
            $registration,
            $utf8
        )
        foreach ($entry in Get-ChildItem -LiteralPath $sourceHooks -Force) {
            Copy-Item -LiteralPath $entry.FullName -Destination $profileHooks -Recurse -Force
        }
        Copy-Item -LiteralPath (Join-Path $sourceRoot '.the-agent-guild-version') -Destination $profileRoot

        return @{ SourceRoot = $sourceRoot; ProfileRoot = $profileRoot }
    }

    function Invoke-CoreVerification {
        [CmdletBinding()]
        [OutputType([hashtable])]
        param(
            [Parameter(Mandatory)][string]$SourceRoot,
            [Parameter(Mandatory)][string]$ProfileRoot
        )

        $start = [System.Diagnostics.ProcessStartInfo]::new()
        $start.FileName = (Get-Command pwsh -CommandType Application).Source
        foreach ($argument in @(
            '-NoProfile',
            '-File', $script:VerifierPath,
            '-SourceRoot', $SourceRoot,
            '-ProfileRoot', $ProfileRoot
        )) {
            $start.ArgumentList.Add($argument)
        }
        $start.UseShellExecute = $false
        $start.RedirectStandardOutput = $true
        $start.RedirectStandardError = $true
        $process = [System.Diagnostics.Process]::Start($start)
        try {
            $stdoutTask = $process.StandardOutput.ReadToEndAsync()
            $stderrTask = $process.StandardError.ReadToEndAsync()
            if (-not $process.WaitForExit(10000)) {
                $process.Kill($true)
                throw 'Verifier test process exceeded ten seconds.'
            }
            return @{
                ExitCode = $process.ExitCode
                Stdout = $stdoutTask.GetAwaiter().GetResult()
                Stderr = $stderrTask.GetAwaiter().GetResult()
            }
        }
        finally {
            $process.Dispose()
        }
    }
}

Describe 'Installed Core verification command' {
    It 'AC-I0-01 reports MATCH for identical installed Core files and marker' {
        $fixture = Initialize-CoreVerificationFixture -Root (Join-Path $TestDrive 'exact-match')
        $result = Invoke-CoreVerification -SourceRoot $fixture.SourceRoot -ProfileRoot $fixture.ProfileRoot

        $result.ExitCode | Should -Be 0 -Because ($result.Stdout + $result.Stderr)
        $result.Stderr | Should -BeNullOrEmpty
        $output = $result.Stdout | ConvertFrom-Json
        $output.status | Should -BeExactly 'MATCH'
        $output.missing.count | Should -Be 0
        $output.changed.count | Should -Be 0
        $output.unexpected.count | Should -Be 0
    }

    It 'AC-401 reports MATCH for identical TAG marker, registration, and scripts' {
        $fixture = Initialize-CoreVerificationFixture -Root (Join-Path $TestDrive 'tag-match')
        $result = Invoke-CoreVerification -SourceRoot $fixture.SourceRoot -ProfileRoot $fixture.ProfileRoot

        $result.ExitCode | Should -Be 0 -Because ($result.Stdout + $result.Stderr)
        $result.Stderr | Should -BeNullOrEmpty
        ($result.Stdout | ConvertFrom-Json).status | Should -BeExactly 'MATCH'
    }

    It 'AC-I0-02 reports a changed managed file as DRIFT' {
        $fixture = Initialize-CoreVerificationFixture -Root (Join-Path $TestDrive 'changed-file')
        $path = Join-Path $fixture.ProfileRoot 'hooks\the-agent-guild-core\session-start.ps1'
        [System.IO.File]::WriteAllText($path, '# changed synthetic hook')

        $result = Invoke-CoreVerification -SourceRoot $fixture.SourceRoot -ProfileRoot $fixture.ProfileRoot

        $result.ExitCode | Should -Be 1
        $output = $result.Stdout | ConvertFrom-Json
        $output.status | Should -BeExactly 'DRIFT'
        $output.changed.count | Should -Be 1
        $output.changed.paths | Should -Contain 'the-agent-guild-core/session-start.ps1'
    }

    It 'AC-I0-03 reports a missing managed file as DRIFT' {
        $fixture = Initialize-CoreVerificationFixture -Root (Join-Path $TestDrive 'missing-file')
        Remove-Item -LiteralPath (Join-Path $fixture.ProfileRoot 'hooks\the-agent-guild-core\session-start.ps1')

        $result = Invoke-CoreVerification -SourceRoot $fixture.SourceRoot -ProfileRoot $fixture.ProfileRoot

        $result.ExitCode | Should -Be 1
        $output = $result.Stdout | ConvertFrom-Json
        $output.status | Should -BeExactly 'DRIFT'
        $output.missing.count | Should -Be 1
        $output.missing.paths | Should -Contain 'the-agent-guild-core/session-start.ps1'
    }

    It 'accepts the <Name> registration that its command copied, and reports an edited one' -ForEach @(
        @{ Name = 'usage'; Template = 'the-agent-guild-observe\usage-registration.json.template'; Copied = 'the-agent-guild-usage.json' }
        @{ Name = 'evolve'; Template = 'the-agent-guild-evolve\evolve-registration.json.template'; Copied = 'the-agent-guild-evolve.json' }
    ) {
        $fixture = Initialize-CoreVerificationFixture -Root (Join-Path $TestDrive "$Name-registration")
        foreach ($root in $fixture.SourceRoot, $fixture.ProfileRoot) {
            New-Item -ItemType Directory -Path (Split-Path (Join-Path $root "hooks\$Template")) -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $root "hooks\$Template"), '{"version":1}')
        }
        $copy = Join-Path $fixture.ProfileRoot "hooks\$Copied"
        [System.IO.File]::WriteAllText($copy, '{"version":1}')
        $result = Invoke-CoreVerification -SourceRoot $fixture.SourceRoot -ProfileRoot $fixture.ProfileRoot
        ($result.Stdout | ConvertFrom-Json).status | Should -BeExactly 'MATCH' -Because ($result.Stdout + $result.Stderr)

        [System.IO.File]::WriteAllText($copy, '{"version":2}')
        $result = Invoke-CoreVerification -SourceRoot $fixture.SourceRoot -ProfileRoot $fixture.ProfileRoot
        ($result.Stdout | ConvertFrom-Json).unexpected.paths | Should -Contain $Copied
    }

    It 'AC-I0-04 reports unexpected managed-scope files as DRIFT' {
        $fixture = Initialize-CoreVerificationFixture -Root (Join-Path $TestDrive 'extra-file')
        $unexpected = Join-Path $fixture.ProfileRoot 'hooks\the-agent-guild-core\unexpected.ps1'
        [System.IO.File]::WriteAllText($unexpected, '# synthetic extra')

        $result = Invoke-CoreVerification -SourceRoot $fixture.SourceRoot -ProfileRoot $fixture.ProfileRoot

        $result.ExitCode | Should -Be 1
        $output = $result.Stdout | ConvertFrom-Json
        $output.status | Should -BeExactly 'DRIFT'
        $output.unexpected.count | Should -Be 1
        $output.unexpected.paths | Should -Contain 'the-agent-guild-core/unexpected.ps1'
    }

    It 'reports hook files that are not from TAG as extra, which is not a fault' {
        $fixture = Initialize-CoreVerificationFixture -Root (Join-Path $TestDrive 'personal-hook')
        $personal = Join-Path $fixture.ProfileRoot 'hooks\my-hooks'
        New-Item -ItemType Directory -Path $personal -Force | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $personal 'mine.ps1'), '# synthetic')
        [System.IO.File]::WriteAllText((Join-Path $fixture.ProfileRoot 'hooks\mine.json'), '{}')

        $result = Invoke-CoreVerification -SourceRoot $fixture.SourceRoot -ProfileRoot $fixture.ProfileRoot
        $result.ExitCode | Should -Be 0 -Because ($result.Stdout + $result.Stderr)
        $output = $result.Stdout | ConvertFrom-Json
        $output.status | Should -BeExactly 'MATCH'
        $output.unexpected.count | Should -Be 0
        $output.extra.paths | Should -Be @('mine.json', 'my-hooks/mine.ps1')

        [System.IO.File]::WriteAllText((Join-Path $fixture.ProfileRoot 'hooks\the-agent-guild-core\session-start.ps1'), '# changed')
        $result = Invoke-CoreVerification -SourceRoot $fixture.SourceRoot -ProfileRoot $fixture.ProfileRoot
        $result.ExitCode | Should -Be 1
        ($result.Stdout | ConvertFrom-Json).extra.count | Should -Be 2
    }

    It 'AC-I0-05 reports a registration target mismatch without executing it' {
        $fixture = Initialize-CoreVerificationFixture -Root (Join-Path $TestDrive 'registration-mismatch')
        $registrationPath = Join-Path $fixture.ProfileRoot 'hooks\the-agent-guild-core.json'
        $registration = Get-Content -LiteralPath $registrationPath -Raw | ConvertFrom-Json -AsHashtable
        $registration.hooks.sessionStart[0].powershell = 'Write-Output SYNTHETIC_COMMAND_MARKER'
        [System.IO.File]::WriteAllText(
            $registrationPath,
            (ConvertTo-Json -InputObject $registration -Depth 8),
            [System.Text.UTF8Encoding]::new($false)
        )

        $result = Invoke-CoreVerification -SourceRoot $fixture.SourceRoot -ProfileRoot $fixture.ProfileRoot

        $result.ExitCode | Should -Be 1
        $output = $result.Stdout | ConvertFrom-Json
        $output.status | Should -BeExactly 'DRIFT'
        $output.issues | Should -Contain 'REGISTRATION_TARGET_MISMATCH'
        $result.Stdout.Contains('SYNTHETIC_COMMAND_MARKER') | Should -BeFalse
    }

    It 'AC-I0-06 reports duplicate event registrations as DRIFT' {
        $fixture = Initialize-CoreVerificationFixture -Root (Join-Path $TestDrive 'duplicate-registration')
        $registrationPath = Join-Path $fixture.ProfileRoot 'hooks\the-agent-guild-core.json'
        $registration = Get-Content -LiteralPath $registrationPath -Raw | ConvertFrom-Json -AsHashtable
        $registration.hooks.sessionStart = @(
            $registration.hooks.sessionStart[0],
            $registration.hooks.sessionStart[0]
        )
        [System.IO.File]::WriteAllText(
            $registrationPath,
            (ConvertTo-Json -InputObject $registration -Depth 8),
            [System.Text.UTF8Encoding]::new($false)
        )

        $result = Invoke-CoreVerification -SourceRoot $fixture.SourceRoot -ProfileRoot $fixture.ProfileRoot

        $result.ExitCode | Should -Be 1
        $output = $result.Stdout | ConvertFrom-Json
        $output.status | Should -BeExactly 'DRIFT'
        $output.issues | Should -Contain 'REGISTRATION_DUPLICATE'
    }

    It 'AC-I0-07 reports a missing referenced script as DRIFT' {
        $fixture = Initialize-CoreVerificationFixture -Root (Join-Path $TestDrive 'missing-script')
        $scriptPath = Join-Path $fixture.ProfileRoot 'hooks\the-agent-guild-core\file-advisors.ps1'
        Remove-Item -LiteralPath $scriptPath

        $result = Invoke-CoreVerification -SourceRoot $fixture.SourceRoot -ProfileRoot $fixture.ProfileRoot

        $result.ExitCode | Should -Be 1
        $output = $result.Stdout | ConvertFrom-Json
        $output.status | Should -BeExactly 'DRIFT'
        $output.issues | Should -Contain 'SCRIPT_TARGET_MISSING'
        $output.missing.paths | Should -Contain 'the-agent-guild-core/file-advisors.ps1'
    }

    It 'AC-I0-08 reports malformed installed registration JSON as DRIFT' {
        $fixture = Initialize-CoreVerificationFixture -Root (Join-Path $TestDrive 'malformed-registration')
        $registrationPath = Join-Path $fixture.ProfileRoot 'hooks\the-agent-guild-core.json'
        [System.IO.File]::WriteAllText($registrationPath, '{')

        $result = Invoke-CoreVerification -SourceRoot $fixture.SourceRoot -ProfileRoot $fixture.ProfileRoot

        $result.ExitCode | Should -Be 1
        $output = $result.Stdout | ConvertFrom-Json
        $output.status | Should -BeExactly 'DRIFT'
        $output.issues | Should -Contain 'REGISTRATION_MALFORMED'
    }

    It 'AC-I0-09 reports an invalid installed version marker as DRIFT' {
        $fixture = Initialize-CoreVerificationFixture -Root (Join-Path $TestDrive 'invalid-profile-marker')
        $markerPath = Join-Path $fixture.ProfileRoot '.the-agent-guild-version'
        [System.IO.File]::WriteAllText($markerPath, "version=invalid`nupdated=unknown`n")

        $result = Invoke-CoreVerification -SourceRoot $fixture.SourceRoot -ProfileRoot $fixture.ProfileRoot

        $result.ExitCode | Should -Be 1
        $output = $result.Stdout | ConvertFrom-Json
        $output.status | Should -BeExactly 'DRIFT'
        $output.issues | Should -Contain 'VERSION_MARKER_INVALID'
        $result.Stdout.Contains('updated=unknown') | Should -BeFalse
    }

    It 'AC-I0-10 reports a missing installed version marker as DRIFT' {
        $fixture = Initialize-CoreVerificationFixture -Root (Join-Path $TestDrive 'missing-profile-marker')
        Remove-Item -LiteralPath (Join-Path $fixture.ProfileRoot '.the-agent-guild-version')

        $result = Invoke-CoreVerification -SourceRoot $fixture.SourceRoot -ProfileRoot $fixture.ProfileRoot

        $result.ExitCode | Should -Be 1
        $output = $result.Stdout | ConvertFrom-Json
        $output.status | Should -BeExactly 'DRIFT'
        $output.issues | Should -Contain 'PROFILE_MARKER_MISSING'
    }

    It 'AC-I0-11 treats an invalid source version marker as INCONCLUSIVE' {
        $fixture = Initialize-CoreVerificationFixture -Root (Join-Path $TestDrive 'invalid-source-marker')
        $markerText = "version=invalid`nupdated=unknown`n"
        [System.IO.File]::WriteAllText((Join-Path $fixture.SourceRoot '.the-agent-guild-version'), $markerText)
        [System.IO.File]::WriteAllText((Join-Path $fixture.ProfileRoot '.the-agent-guild-version'), $markerText)

        $result = Invoke-CoreVerification -SourceRoot $fixture.SourceRoot -ProfileRoot $fixture.ProfileRoot

        $result.ExitCode | Should -Be 2
        $output = $result.Stdout | ConvertFrom-Json
        $output.status | Should -BeExactly 'INCONCLUSIVE'
        $output.issues | Should -Contain 'SOURCE_MARKER_INVALID'
    }

    It 'AC-I0-12 reports a relative root as OUT_OF_SCOPE' {
        $fixture = Initialize-CoreVerificationFixture -Root (Join-Path $TestDrive 'relative-root')

        $result = Invoke-CoreVerification -SourceRoot 'relative-source' -ProfileRoot $fixture.ProfileRoot

        $result.ExitCode | Should -Be 3
        $output = $result.Stdout | ConvertFrom-Json
        $output.status | Should -BeExactly 'OUT_OF_SCOPE'
        $output.issues | Should -Contain 'SOURCE_ROOT_NOT_ABSOLUTE'
    }

    It 'AC-I0-13 reports a missing source root as INCONCLUSIVE' {
        $fixture = Initialize-CoreVerificationFixture -Root (Join-Path $TestDrive 'missing-source-root')
        $missingSource = Join-Path $TestDrive 'missing approved source'

        $result = Invoke-CoreVerification -SourceRoot $missingSource -ProfileRoot $fixture.ProfileRoot

        $result.ExitCode | Should -Be 2
        $output = $result.Stdout | ConvertFrom-Json
        $output.status | Should -BeExactly 'INCONCLUSIVE'
        $output.issues | Should -Contain 'SOURCE_ROOT_MISSING'
        $result.Stdout.Contains($missingSource) | Should -BeFalse
    }

    It 'AC-I0-14 reports a missing profile root and its managed files as DRIFT' {
        $fixture = Initialize-CoreVerificationFixture -Root (Join-Path $TestDrive 'missing-profile-root')
        $missingProfile = Join-Path $TestDrive 'not-installed profile'

        $result = Invoke-CoreVerification -SourceRoot $fixture.SourceRoot -ProfileRoot $missingProfile

        $result.ExitCode | Should -Be 1
        $output = $result.Stdout | ConvertFrom-Json
        $output.status | Should -BeExactly 'DRIFT'
        $output.missing.count | Should -Be 3
        $output.issues | Should -Contain 'PROFILE_ROOT_MISSING'
    }

    It 'AC-I0-15 rejects overlapping roots as OUT_OF_SCOPE' {
        $fixture = Initialize-CoreVerificationFixture -Root (Join-Path $TestDrive 'overlapping-roots')
        $profileNestedUnderSource = Join-Path $fixture.SourceRoot 'nested profile'
        New-Item -ItemType Directory -Path $profileNestedUnderSource | Out-Null

        $result = Invoke-CoreVerification -SourceRoot $fixture.SourceRoot -ProfileRoot $profileNestedUnderSource

        $result.ExitCode | Should -Be 3
        $output = $result.Stdout | ConvertFrom-Json
        $output.status | Should -BeExactly 'OUT_OF_SCOPE'
        $output.issues | Should -Contain 'ROOTS_OVERLAP'
    }

    It 'AC-I0-16 does not traverse a reparse point in the managed tree' {
        $fixture = Initialize-CoreVerificationFixture -Root (Join-Path $TestDrive 'reparse-tree')
        $outside = Join-Path $TestDrive 'outside-managed-tree'
        New-Item -ItemType Directory -Path $outside -Force | Out-Null
        $sentinel = Join-Path $outside 'private-sentinel.txt'
        [System.IO.File]::WriteAllText($sentinel, 'SYNTHETIC_PRIVATE_SENTINEL')
        $before = (Get-FileHash -LiteralPath $sentinel -Algorithm SHA256).Hash
        $link = Join-Path $fixture.ProfileRoot 'hooks\the-agent-guild-core\linked'
        New-Item -ItemType Junction -Path $link -Target $outside | Out-Null

        $result = Invoke-CoreVerification -SourceRoot $fixture.SourceRoot -ProfileRoot $fixture.ProfileRoot

        $result.ExitCode | Should -Be 3
        $output = $result.Stdout | ConvertFrom-Json
        $output.status | Should -BeExactly 'OUT_OF_SCOPE'
        $output.issues | Should -Contain 'TREE_REPARSE_POINT'
        $result.Stdout.Contains('SYNTHETIC_PRIVATE_SENTINEL') | Should -BeFalse
        (Get-FileHash -LiteralPath $sentinel -Algorithm SHA256).Hash | Should -Be $before
    }

    It 'AC-I0-17 leaves source and profile files unchanged' {
        $fixture = Initialize-CoreVerificationFixture -Root (Join-Path $TestDrive 'no-mutation')
        $trackedFiles = @(
            Get-ChildItem -LiteralPath $fixture.SourceRoot, $fixture.ProfileRoot -Recurse -File -Force |
                Sort-Object FullName
        )
        $before = @(
            foreach ($file in $trackedFiles) {
                '{0}:{1}' -f $file.FullName, (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash
            }
        )

        $result = Invoke-CoreVerification -SourceRoot $fixture.SourceRoot -ProfileRoot $fixture.ProfileRoot

        $after = @(
            Get-ChildItem -LiteralPath $fixture.SourceRoot, $fixture.ProfileRoot -Recurse -File -Force |
                Sort-Object FullName |
                ForEach-Object {
                    '{0}:{1}' -f $_.FullName, (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash
                }
        )
        $result.ExitCode | Should -Be 0
        $after | Should -Be $before
    }

    It 'AC-I0-18 keeps private roots and file contents out of output' {
        $fixture = Initialize-CoreVerificationFixture -Root (Join-Path $TestDrive 'sanitized-output')
        $profileFile = Join-Path $fixture.ProfileRoot 'hooks\the-agent-guild-core\session-start.ps1'
        [System.IO.File]::WriteAllText(
            $profileFile,
            "SYNTHETIC_PRIVATE_SENTINEL`n$($fixture.ProfileRoot)",
            [System.Text.UTF8Encoding]::new($false)
        )

        $result = Invoke-CoreVerification -SourceRoot $fixture.SourceRoot -ProfileRoot $fixture.ProfileRoot

        $result.ExitCode | Should -Be 1
        $result.Stdout.Contains($fixture.SourceRoot) | Should -BeFalse
        $result.Stdout.Contains($fixture.ProfileRoot) | Should -BeFalse
        $result.Stdout.Contains('SYNTHETIC_PRIVATE_SENTINEL') | Should -BeFalse
        $result.Stderr | Should -BeNullOrEmpty
    }

    It 'AC-I0-19 returns stable ordinal-sorted path details and exit codes' {
        $fixture = Initialize-CoreVerificationFixture -Root (Join-Path $TestDrive 'deterministic-output')
        $category = Join-Path $fixture.ProfileRoot 'hooks\the-agent-guild-core'
        [System.IO.File]::WriteAllText((Join-Path $category 'zeta-extra.ps1'), '# synthetic')
        [System.IO.File]::WriteAllText((Join-Path $category 'alpha-extra.ps1'), '# synthetic')

        $first = Invoke-CoreVerification -SourceRoot $fixture.SourceRoot -ProfileRoot $fixture.ProfileRoot
        $second = Invoke-CoreVerification -SourceRoot $fixture.SourceRoot -ProfileRoot $fixture.ProfileRoot
        $output = $first.Stdout | ConvertFrom-Json

        $first.ExitCode | Should -Be 1
        $second.ExitCode | Should -Be 1
        $second.Stdout | Should -BeExactly $first.Stdout
        $output.unexpected.paths | Should -Be @(
            'the-agent-guild-core/alpha-extra.ps1',
            'the-agent-guild-core/zeta-extra.ps1'
        )
    }

    It 'AC-I0-20 returns INCONCLUSIVE for an unreadable managed file' {
        $fixture = Initialize-CoreVerificationFixture -Root (Join-Path $TestDrive 'unreadable-file')
        $path = Join-Path $fixture.ProfileRoot 'hooks\the-agent-guild-core\session-start.ps1'
        $stream = [System.IO.File]::Open(
            $path,
            [System.IO.FileMode]::Open,
            [System.IO.FileAccess]::ReadWrite,
            [System.IO.FileShare]::None
        )
        try {
            $result = Invoke-CoreVerification -SourceRoot $fixture.SourceRoot -ProfileRoot $fixture.ProfileRoot
        }
        finally {
            $stream.Dispose()
        }

        $result.ExitCode | Should -Be 2
        $output = $result.Stdout | ConvertFrom-Json
        $output.status | Should -BeExactly 'INCONCLUSIVE'
        $output.issues | Should -Contain 'TREE_UNREADABLE'
    }

    It 'AC-I0-21 bounds managed-tree traversal and output' {
        $fixture = Initialize-CoreVerificationFixture -Root (Join-Path $TestDrive 'bounded-output')
        $extraDirectory = Join-Path $fixture.ProfileRoot 'hooks\extra'
        New-Item -ItemType Directory -Path $extraDirectory | Out-Null
        for ($index = 0; $index -le 1000; $index++) {
            $name = 'extra-{0:D4}.txt' -f $index
            [System.IO.File]::WriteAllText((Join-Path $extraDirectory $name), 'x')
        }

        $result = Invoke-CoreVerification -SourceRoot $fixture.SourceRoot -ProfileRoot $fixture.ProfileRoot

        $result.ExitCode | Should -Be 3
        $result.Stdout.Length | Should -BeLessOrEqual 65536
        $output = $result.Stdout | ConvertFrom-Json
        $output.status | Should -BeExactly 'OUT_OF_SCOPE'
        $output.issues | Should -Contain 'TREE_ENTRY_LIMIT'
    }

    It 'AC-I0-22 rejects a reparse point used as a profile root' {
        $fixture = Initialize-CoreVerificationFixture -Root (Join-Path $TestDrive 'reparse-root')
        $profileAlias = Join-Path $TestDrive 'profile-alias'
        New-Item -ItemType Junction -Path $profileAlias -Target $fixture.ProfileRoot | Out-Null

        $result = Invoke-CoreVerification -SourceRoot $fixture.SourceRoot -ProfileRoot $profileAlias

        $result.ExitCode | Should -Be 3
        $output = $result.Stdout | ConvertFrom-Json
        $output.status | Should -BeExactly 'OUT_OF_SCOPE'
        $output.issues | Should -Contain 'PROFILE_ROOT_REPARSE_POINT'
        $result.Stdout.Contains($profileAlias) | Should -BeFalse
    }

    It 'AC-I0-23 does not follow a reparse-point version marker' {
        $fixture = Initialize-CoreVerificationFixture -Root (Join-Path $TestDrive 'reparse-marker')
        $outside = Join-Path $TestDrive 'outside-marker-target'
        New-Item -ItemType Directory -Path $outside | Out-Null
        [System.IO.File]::WriteAllText(
            (Join-Path $outside 'private-sentinel.txt'),
            'SYNTHETIC_PRIVATE_SENTINEL'
        )
        $markerPath = Join-Path $fixture.ProfileRoot '.the-agent-guild-version'
        Remove-Item -LiteralPath $markerPath
        New-Item -ItemType Junction -Path $markerPath -Target $outside | Out-Null

        $result = Invoke-CoreVerification -SourceRoot $fixture.SourceRoot -ProfileRoot $fixture.ProfileRoot

        $result.ExitCode | Should -Be 3
        $output = $result.Stdout | ConvertFrom-Json
        $output.status | Should -BeExactly 'OUT_OF_SCOPE'
        $output.issues | Should -Contain 'VERSION_MARKER_REPARSE_POINT'
        $result.Stdout.Contains('SYNTHETIC_PRIVATE_SENTINEL') | Should -BeFalse
    }

    It 'AC-I0-24 reports an unreadable registration as INCONCLUSIVE' {
        $fixture = Initialize-CoreVerificationFixture -Root (Join-Path $TestDrive 'unreadable-registration')
        $path = Join-Path $fixture.ProfileRoot 'hooks\the-agent-guild-core.json'
        $stream = [System.IO.File]::Open(
            $path,
            [System.IO.FileMode]::Open,
            [System.IO.FileAccess]::ReadWrite,
            [System.IO.FileShare]::None
        )
        try {
            $result = Invoke-CoreVerification -SourceRoot $fixture.SourceRoot -ProfileRoot $fixture.ProfileRoot
        }
        finally {
            $stream.Dispose()
        }

        $result.ExitCode | Should -Be 2
        $output = $result.Stdout | ConvertFrom-Json
        $output.status | Should -BeExactly 'INCONCLUSIVE'
    }

    It 'AC-I0-25 bounds bytes read while hashing the managed tree' {
        $fixture = Initialize-CoreVerificationFixture -Root (Join-Path $TestDrive 'tree-byte-limit')
        $oversizedPath = Join-Path $fixture.ProfileRoot 'hooks\oversized.bin'
        $stream = [System.IO.File]::Create($oversizedPath)
        try {
            $stream.SetLength(67108865)
        }
        finally {
            $stream.Dispose()
        }

        $result = Invoke-CoreVerification -SourceRoot $fixture.SourceRoot -ProfileRoot $fixture.ProfileRoot

        $result.ExitCode | Should -Be 3
        $result.Stdout.Length | Should -BeLessOrEqual 65536
        $output = $result.Stdout | ConvertFrom-Json
        $output.status | Should -BeExactly 'OUT_OF_SCOPE'
        $output.issues | Should -Contain 'TREE_BYTE_LIMIT'
    }
}
