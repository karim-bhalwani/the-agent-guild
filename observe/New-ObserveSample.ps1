#Requires -Version 7.4
<#
.SYNOPSIS
    Regenerates observe\sample-dashboard.html from synthetic events.
.DESCRIPTION
    Installs TAG into a disposable profile, edits one instruction so that the
    sample shows a changed component, adds a fixed synthetic event set, then runs the real `tag-observe.ps1 dashboard` command.
    No real profile data is read. Timestamps are relative to the current time,
    so only dates and times change between runs.
#>
[CmdletBinding()]
param(
    [string]$OutputPath = (Join-Path $PSScriptRoot 'sample-dashboard.html')
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Path $PSScriptRoot -Parent
$profileRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('tag-observe-sample-' + [guid]::NewGuid().ToString('N'))
$utf8 = [System.Text.UTF8Encoding]::new($false)
$now = [datetime]::UtcNow
$script:Slot = 0
$script:Samples = [System.Collections.Generic.List[object]]::new()

function Add-Sample {
    param([string]$Hook, [string]$EventName, [string]$Outcome, $Decision, $Category, [int]$Ms, [int]$DaysAgo = 0)
    $script:Slot++
    $time = $now.AddMinutes(-(($script:Slot * 97) % 8600) - 5).AddDays(-$DaysAgo)
    $line = [ordered]@{
        v = 1; ts = $time.ToString('o'); tag = '2.0'; hook = $Hook; event = $EventName
        outcome = $Outcome; decision = $Decision; category = $Category; ms = $Ms
    } | ConvertTo-Json -Compress
    $script:Samples.Add([pscustomobject]@{ Time = $time; Line = $line })
}

# session-start: 12 events, below the 30-event minimum, so status is unknown.
foreach ($i in 1..12) { Add-Sample 'session-start' 'hook.completed' 'ok' $null $null (70 + $i * 3) }
# file-advisors: 100 events with 3 errors (3% > 1%), so status is warning.
foreach ($i in 1..100) {
    if ($i % 33 -eq 0) { Add-Sample 'file-advisors' 'hook.error' 'failed' $null $null (150 + $i) }
    else { Add-Sample 'file-advisors' 'hook.completed' 'ok' $null $null (120 + ($i * 7) % 180) }
}
# db-call-guard: 60 decisions and no errors, so status is healthy.
foreach ($i in 1..60) {
    $ms = 80 + ($i * 11) % 60
    if ($i -le 5) { Add-Sample 'db-call-guard' 'safeguard.decision' 'FINDING' 'deny' 'Modify' $ms }
    elseif ($i -eq 6) { Add-Sample 'db-call-guard' 'safeguard.decision' 'INCONCLUSIVE-recognized' 'deny' 'Unassessed' $ms }
    elseif ($i -le 16) { Add-Sample 'db-call-guard' 'safeguard.decision' 'CLEAN' 'none' $null $ms }
    else { Add-Sample 'db-call-guard' 'safeguard.decision' 'SKIPPED' 'none' $null $ms }
}
# secret-redactor: 40 results, 3 of them redacted.
foreach ($i in 1..40) {
    $ms = 90 + ($i * 13) % 70
    if ($i -le 3) { Add-Sample 'secret-redactor' 'safeguard.decision' 'FINDING' 'redact' 'Secret' $ms }
    else { Add-Sample 'secret-redactor' 'safeguard.decision' 'CLEAN' 'none' $null $ms }
}
# command-guard: 35 commands, 2 of them denied.
foreach ($i in 1..35) {
    $ms = 95 + ($i * 17) % 60
    if ($i -eq 1) { Add-Sample 'command-guard' 'safeguard.decision' 'FINDING' 'deny' 'Discard' $ms }
    elseif ($i -eq 2) { Add-Sample 'command-guard' 'safeguard.decision' 'FINDING' 'deny' 'Publish' $ms }
    else { Add-Sample 'command-guard' 'safeguard.decision' 'CLEAN' 'none' $null $ms }
}
# Older, smaller blocks, so that the history has numbers in all three columns.
foreach ($daysAgo in 36, 41, 47, 55, 66, 78) {
    foreach ($i in 1..12) { Add-Sample 'session-start' 'hook.completed' 'ok' $null $null 90 $daysAgo }
    foreach ($i in 1..15) { Add-Sample 'file-advisors' $(if ($i -eq 1) { 'hook.error' } else { 'hook.completed' }) $(if ($i -eq 1) { 'failed' } else { 'ok' }) $null $null 180 $daysAgo }
    foreach ($i in 1..8) {
        $found = $i -eq 1
        Add-Sample 'db-call-guard' 'safeguard.decision' $(if ($found) { 'FINDING' } else { 'CLEAN' }) $(if ($found) { 'deny' } else { 'none' }) $(if ($found) { 'Modify' }) 110 $daysAgo
        Add-Sample 'secret-redactor' 'safeguard.decision' 'CLEAN' 'none' $null 120 $daysAgo
        Add-Sample 'command-guard' 'safeguard.decision' 'CLEAN' 'none' $null 125 $daysAgo
    }
}
# stop-gate: off by default, so it has no events and its status is unknown.

# Usage: turned on 80 days ago, so the whole window is covered.
$script:UsageSamples = [System.Collections.Generic.List[object]]::new()
function Add-UsageSample {
    param([string]$Kind, [string]$Name, [string]$Action, [string]$Outcome, [int]$Count, [int]$DaysAgo = 0)
    foreach ($i in 1..$Count) {
        $script:Slot++
        $time = $now.AddMinutes(-(($script:Slot * 97) % 8600) - 5).AddDays(-$DaysAgo)
        $line = [ordered]@{
            v = 1; ts = $time.ToString('o'); tag = '2.0'; kind = $Kind; name = $Name; action = $Action; outcome = $Outcome
        } | ConvertTo-Json -Compress
        $script:UsageSamples.Add([pscustomobject]@{ Time = $time; Line = $line })
    }
}
Add-UsageSample 'agent' 'guardian' 'started' 'ok' 6
Add-UsageSample 'agent' 'researcher' 'started' 'ok' 4
Add-UsageSample 'skill' 'implementer' 'invoked' 'ok' 14
Add-UsageSample 'skill' 'implementer' 'read' 'ok' 3
Add-UsageSample 'skill' 'tdd-standards' 'read' 'ok' 18
Add-UsageSample 'skill' 'architect' 'invoked' 'ok' 5
Add-UsageSample 'skill' 'systematic-debugging' 'invoked' 'ok' 2
Add-UsageSample 'skill' 'systematic-debugging' 'invoked' 'failed' 1
Add-UsageSample 'mcp' 'list_tables' 'called' 'ok' 7
Add-UsageSample 'mcp' 'check_query' 'called' 'ok' 9
Add-UsageSample 'mcp' 'check_query' 'called' 'failed' 2
foreach ($daysAgo in 41, 55, 66) {
    Add-UsageSample 'agent' 'guardian' 'started' 'ok' 2 $daysAgo
    Add-UsageSample 'skill' 'implementer' 'invoked' 'ok' 4 $daysAgo
    Add-UsageSample 'skill' 'tdd-standards' 'read' 'ok' 5 $daysAgo
    Add-UsageSample 'mcp' 'list_tables' 'called' 'ok' 2 $daysAgo
}

# What the data privacy server itself allowed and refused.
$script:McpSamples = [System.Collections.Generic.List[object]]::new()
function Add-McpSample {
    param([string]$Tool, [string]$Reason, [int]$Count, [int]$DaysAgo = 0)
    foreach ($i in 1..$Count) {
        $script:Slot++
        $time = $now.AddMinutes(-(($script:Slot * 97) % 8600) - 5).AddDays(-$DaysAgo)
        $decision = if ($Reason -ceq 'ok') { 'allow' } else { 'deny' }
        $line = [ordered]@{ v = 1; ts = $time.ToString('o'); tool = $Tool; decision = $decision; reason = $Reason } | ConvertTo-Json -Compress
        $script:McpSamples.Add([pscustomobject]@{ Time = $time; Line = $line })
    }
}
Add-McpSample 'list_tables' 'ok' 7
Add-McpSample 'check_query' 'ok' 9
Add-McpSample 'check_query' 'unknown_source' 2
Add-McpSample 'read_extract' 'ok' 3
Add-McpSample 'read_extract' 'pii_detected' 1
foreach ($daysAgo in 41, 55, 66) {
    Add-McpSample 'list_tables' 'ok' 2 $daysAgo
    Add-McpSample 'check_query' 'unknown_source' 1 $daysAgo
}

# Problems that TAG Evolve saw, as days ago per code and project. Synthetic names.
$script:EvolveSamples = @(
    @{ Source = 'tool'; Code = 'view/file-missing'; Project = 'web-app'; Days = 1, 1, 3, 6, 12, 38, 44, 71 }
    @{ Source = 'tool'; Code = 'view/file-missing'; Project = 'reports'; Days = 2, 8 }
    @{ Source = 'check'; Code = 'ruff/F401'; Project = 'reports'; Days = 2, 5, 9, 40 }
    @{ Source = 'check'; Code = 'ruff/F401'; Project = 'data-jobs'; Days = 4, 4 }
    @{ Source = 'gate'; Code = 'gate/check-failed'; Project = 'web-app'; Days = 3, 6, 7 }
    @{ Source = 'tool'; Code = 'apply_patch/failed'; Project = 'web-app'; Days = 5, 11 }
    @{ Source = 'check'; Code = 'check/local-links'; Project = 'unnamed'; Days = 9, 9, 65 }
    @{ Source = 'session'; Code = 'session/start'; Project = 'web-app'; Days = 1, 2, 3, 4, 5, 6, 7, 8, 9, 11, 12, 38, 40, 44, 65, 71 }
    @{ Source = 'session'; Code = 'session/start'; Project = 'data-jobs'; Days = 13, 14, 16, 18, 19, 21, 22, 25, 27 }
    @{ Source = 'check'; Code = 'ruff/E722'; Project = 'data-jobs'; Days = 6, 14, 18, 21, 25, 27 }
)
# One accepted card, 12 days ago: 5 of 12 active days before, 1 of 10 after.
$script:EvolveDecision = [ordered]@{
    code = 'ruff/E722'; project = ''; decision = 'accepted'; scope = 'Python files'
    date = $now.AddDays(-12).ToString('yyyy-MM-dd', [cultureinfo]::InvariantCulture); days = 5; activeDays = 12; records = 5
}

$previousHome = $env:COPILOT_HOME
$previousObserve = $env:TAG_OBSERVE
$previousTarget = $env:INSTALL_TARGET_ROOT
$pwsh = (Get-Command pwsh -CommandType Application | Select-Object -First 1).Source
try {
    $env:INSTALL_TARGET_ROOT = $profileRoot
    $env:COPILOT_HOME = $profileRoot
    $null = & $pwsh -NoProfile -File (Join-Path $repoRoot 'install.ps1')
    if ($LASTEXITCODE -ne 0) { throw "Sample installation failed with exit code $LASTEXITCODE." }
    [System.IO.File]::AppendAllText((Join-Path $profileRoot 'instructions\sql-standards.instructions.md'), "`nSynthetic local edit.`n", $utf8)
    [System.IO.File]::WriteAllText((Join-Path $profileRoot '.the-agent-guild-version'), "version=2.0`nupdated=sample`n", $utf8)
    $observeRoot = Join-Path $profileRoot 'tag\observe'
    New-Item -ItemType Directory -Path $observeRoot -Force | Out-Null

    foreach ($group in $script:Samples | Group-Object { $_.Time.ToString('yyyyMMdd', [cultureinfo]::InvariantCulture) }) {
        $text = (($group.Group | Sort-Object Time).Line -join "`n") + "`n"
        [System.IO.File]::AppendAllText((Join-Path $observeRoot "events-$($group.Name).jsonl"), $text, $utf8)
    }
    foreach ($group in $script:UsageSamples | Group-Object { $_.Time.ToString('yyyyMMdd', [cultureinfo]::InvariantCulture) }) {
        $text = (($group.Group | Sort-Object Time).Line -join "`n") + "`n"
        [System.IO.File]::AppendAllText((Join-Path $observeRoot "usage-$($group.Name).jsonl"), $text, $utf8)
    }
    foreach ($group in $script:McpSamples | Group-Object { $_.Time.ToString('yyyyMMdd', [cultureinfo]::InvariantCulture) }) {
        $text = (($group.Group | Sort-Object Time).Line -join "`n") + "`n"
        [System.IO.File]::AppendAllText((Join-Path $observeRoot "mcp-$($group.Name).jsonl"), $text, $utf8)
    }
    [System.IO.File]::WriteAllText((Join-Path $observeRoot 'usage-enabled'), $now.AddDays(-80).ToString('o'), $utf8)
    $evolveRoot = Join-Path $profileRoot 'tag\evolve'
    New-Item -ItemType Directory -Path $evolveRoot -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $evolveRoot 'enabled'), $now.AddDays(-75).ToString('o'), $utf8)
    $decisions = [ordered]@{ version = 1; decisions = @($script:EvolveDecision) } | ConvertTo-Json -Depth 3
    [System.IO.File]::WriteAllText((Join-Path $evolveRoot 'decisions.json'), $decisions, $utf8)
    foreach ($sample in $script:EvolveSamples) {
        foreach ($daysAgo in $sample.Days) {
            $time = $now.AddDays(-$daysAgo)
            $line = [ordered]@{ v = 1; ts = $time.ToString('o'); tag = '2.0'; source = $sample.Source; code = $sample.Code; project = $sample.Project } | ConvertTo-Json -Compress
            $day = $time.ToString('yyyyMMdd', [cultureinfo]::InvariantCulture)
            [System.IO.File]::AppendAllText((Join-Path $evolveRoot "evolve-$day.jsonl"), "$line`n", $utf8)
        }
    }
    $today = $now.ToString('yyyyMMdd', [cultureinfo]::InvariantCulture)
    [System.IO.File]::AppendAllText((Join-Path $observeRoot "events-$today.jsonl"), "not json`n{`"v`":1,`"truncated`n", $utf8)

    Remove-Item Env:TAG_OBSERVE -ErrorAction Ignore
    $cli = Join-Path $profileRoot 'hooks\the-agent-guild-observe\tag-observe.ps1'
    $null = & $pwsh -NoProfile -File $cli dashboard -Days 7 -NoOpen
    if ($LASTEXITCODE -ne 0) { throw "Dashboard generation failed with exit code $LASTEXITCODE." }

    Copy-Item -LiteralPath (Join-Path $observeRoot 'reports\dashboard.html') -Destination $OutputPath -Force
    Write-Output $OutputPath
}
finally {
    if ($null -eq $previousHome) { Remove-Item Env:COPILOT_HOME -ErrorAction Ignore } else { $env:COPILOT_HOME = $previousHome }
    if ($null -eq $previousTarget) { Remove-Item Env:INSTALL_TARGET_ROOT -ErrorAction Ignore } else { $env:INSTALL_TARGET_ROOT = $previousTarget }
    if ($null -eq $previousObserve) { Remove-Item Env:TAG_OBSERVE -ErrorAction Ignore } else { $env:TAG_OBSERVE = $previousObserve }
    if (Test-Path -LiteralPath $profileRoot) { Remove-Item -LiteralPath $profileRoot -Recurse -Force }
}
