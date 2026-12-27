#Requires -Version 7.4
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
[Console]::InputEncoding = [System.Text.UTF8Encoding]::new($false)
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)

$observeClock = [System.Diagnostics.Stopwatch]::StartNew()
try { . (Join-Path $PSScriptRoot '..\the-agent-guild-observe\observe.ps1') } catch { }
function Send-TagObserve {
    param([string]$EventName, [string]$Outcome, [string]$Decision, [string]$Category)
    try {
        if (Get-Command Write-TagObserveEvent -ErrorAction Ignore) {
            Write-TagObserveEvent -Hook 'session-start' -Event $EventName -Outcome $Outcome `
                -Decision $Decision -Category $Category -ElapsedMilliseconds $observeClock.ElapsedMilliseconds
        }
    } catch { }
}

$inputLimit = 1048576
$inputBuffer = [char[]]::new(4096)
$inputBuilder = [System.Text.StringBuilder]::new()
while ($inputBuilder.Length -le $inputLimit) {
    $read = [Console]::In.Read(
        $inputBuffer, 0, [Math]::Min($inputBuffer.Length, $inputLimit + 1 - $inputBuilder.Length)
    )
    if ($read -eq 0) { break }
    $null = $inputBuilder.Append($inputBuffer, 0, $read)
}
if ($inputBuilder.Length -gt $inputLimit) {
    [Console]::Error.WriteLine('The Agent Guild diagnostic: invalid sessionStart event.')
    Send-TagObserve -EventName 'hook.error' -Outcome 'invalid-input'
    exit 1
}
$inputText = $inputBuilder.ToString()
try {
    $payload = ConvertFrom-Json -InputObject $inputText -AsHashtable -NoEnumerate -ErrorAction Stop
}
catch [System.ArgumentException] {
    $payload = $null
}

$valid = $payload -is [System.Collections.IDictionary] -and
    $payload['sessionId'] -is [string] -and
    -not [string]::IsNullOrWhiteSpace($payload['sessionId']) -and
    $payload['cwd'] -is [string] -and
    -not [string]::IsNullOrWhiteSpace($payload['cwd']) -and
    ($payload['timestamp'] -is [long] -or $payload['timestamp'] -is [int] -or $payload['timestamp'] -is [double]) -and
    $payload['source'] -is [string] -and
    $payload['source'] -cin @('startup', 'resume', 'new')
if (-not $valid) {
    [Console]::Error.WriteLine('The Agent Guild diagnostic: invalid sessionStart event.')
    Send-TagObserve -EventName 'hook.error' -Outcome 'invalid-input'
    exit 1
}

function Get-WorkspaceEntryState {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][string]$Path,
        [switch]$AllowDirectory,
        [switch]$RequireDirectory
    )

    $root = [System.IO.Path]::GetPathRoot($Path)
    $components = @('') + @($Path.Substring($root.Length).Split(
        [System.IO.Path]::DirectorySeparatorChar, [System.StringSplitOptions]::RemoveEmptyEntries
    ))
    $cursor = $root
    for ($index = 0; $index -lt $components.Count; $index++) {
        if ($components[$index]) {
            $cursor = Join-Path $cursor $components[$index]
        }
        try {
            $entry = Get-Item -LiteralPath $cursor -Force -ErrorAction Stop
        }
        catch [System.Management.Automation.ItemNotFoundException] {
            return 'absent'
        }
        catch [System.UnauthorizedAccessException], [System.IO.IOException],
            [System.ArgumentException], [System.NotSupportedException],
            [System.Security.SecurityException], [System.Management.Automation.DriveNotFoundException] {
            [Console]::Error.WriteLine('The Agent Guild workspace facts: unable to inspect a local workspace entry.')
            return 'unknown'
        }
        if (($entry.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
            return 'unknown'
        }
        if (($index -lt $components.Count - 1 -or $RequireDirectory) -and -not $entry.PSIsContainer) {
            return 'absent'
        }
    }
    if ($entry.PSIsContainer -and -not ($AllowDirectory -or $RequireDirectory)) {
        return 'absent'
    }
    return 'present'
}

$states = @('unknown', 'unknown', 'unknown')
$workspace = $null
if ([System.IO.Path]::IsPathFullyQualified($payload['cwd'])) {
    try {
        $candidate = [System.IO.Path]::GetFullPath($payload['cwd'])
        $root = [System.IO.Path]::GetPathRoot($candidate)
        $depth = @($candidate.Substring($root.Length).Split(
            [System.IO.Path]::DirectorySeparatorChar, [System.StringSplitOptions]::RemoveEmptyEntries
        )).Count
        if ($root.Length -eq 3 -and $root[1] -eq ':' -and $depth -le 64 -and
            [System.IO.DriveInfo]::new($root).DriveType -eq [System.IO.DriveType]::Fixed) {
            $workspace = $candidate
        }
    }
    catch [System.ArgumentException], [System.NotSupportedException] {
        $workspace = $null
    }
    catch [System.IO.IOException], [System.UnauthorizedAccessException], [System.Security.SecurityException] {
        [Console]::Error.WriteLine('The Agent Guild workspace facts: unable to inspect a local workspace entry.')
    }
}
if ($workspace -and (Get-WorkspaceEntryState -Path $workspace -RequireDirectory) -eq 'present') {
    $states[0] = Get-WorkspaceEntryState -Path (Join-Path $workspace '.git') -AllowDirectory
    $states[1] = Get-WorkspaceEntryState -Path (Join-Path $workspace '.copilot\context\PROJECT_CONTEXT.md')
    $states[2] = Get-WorkspaceEntryState -Path (Join-Path $workspace '.copilot\state\SESSION_STATE.md')
}
$context = @(
    'The Agent Guild diagnostic hook is active.'
    'Workspace facts (presence only; no validity, freshness, or resume status inferred):'
    "- Git metadata entry at workspace root: $($states[0])."
    "- Project context file: $($states[1])."
    "- Session checkpoint file: $($states[2])."
) -join "`n"
[Console]::Out.WriteLine((@{ additionalContext = $context } | ConvertTo-Json -Compress))
Send-TagObserve -EventName 'hook.completed' -Outcome 'ok'
try { Send-TagEvolveCode -Source 'session' -Code 'session/start' -Directory $payload['cwd'] } catch { }
