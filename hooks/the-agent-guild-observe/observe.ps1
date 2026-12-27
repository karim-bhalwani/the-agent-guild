#Requires -Version 7.4

function Get-TagObserveRoot {
    [CmdletBinding()]
    [OutputType([string])]
    param()

    Set-StrictMode -Version Latest

    $profileRoot = $env:COPILOT_HOME
    if ([string]::IsNullOrEmpty($profileRoot)) {
        $profileRoot = $env:USERPROFILE
        if ([string]::IsNullOrEmpty($profileRoot)) {
            $profileRoot = $HOME
        }
        $profileRoot = [System.IO.Path]::Combine($profileRoot, '.copilot')
    }

    return [System.IO.Path]::Combine($profileRoot, 'tag', 'observe')
}

function Test-TagObserveEnabled {
    [CmdletBinding()]
    [OutputType([bool])]
    param()

    Set-StrictMode -Version Latest

    if ($env:TAG_OBSERVE -eq 'off') {
        return $false
    }

    return (-not [System.IO.File]::Exists([System.IO.Path]::Combine((Get-TagObserveRoot), 'disabled')))
}

function Add-TagObserveRecord {
    # Appends one line per field set to today's file, in tag\observe or in the given folder beside it.
    # Can throw; callers must catch.
    [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute(
        'PSAvoidUsingEmptyCatchBlock',
        '',
        Justification = 'Observe must fail silently and cannot emit diagnostics.'
    )]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][ValidateSet('events', 'usage', 'evolve')][string]$FilePrefix,
        [Parameter(Mandatory)][System.Collections.IDictionary[]]$Field,
        [string]$Root
    )

    $mutex = $null
    $mutexAcquired = $false
    try {
        Set-StrictMode -Version Latest

        $observeRoot = if ($Root) { $Root } else { Get-TagObserveRoot }
        $tagRoot = [System.IO.Path]::GetDirectoryName($observeRoot)
        # .NET calls, because the matching cmdlets are slow on first use and every hook call pays that.
        foreach ($directory in @($tagRoot, $observeRoot)) {
            $entry = [System.IO.DirectoryInfo]::new($directory)
            # -1 means that nothing is there. A file, or a link even if its target is gone, has attributes.
            if ([int]$entry.Attributes -ne -1 -and
                (($entry.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0 -or -not $entry.Exists)) {
                return
            }
        }

        $null = [System.IO.Directory]::CreateDirectory($observeRoot)
        foreach ($directory in @($tagRoot, $observeRoot)) {
            $entry = [System.IO.DirectoryInfo]::new($directory)
            if (-not $entry.Exists -or ($entry.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
                return
            }
        }

        $utcDay = [datetime]::UtcNow.ToString('yyyyMMdd', [System.Globalization.CultureInfo]::InvariantCulture)
        $path = [System.IO.Path]::Combine($observeRoot, "$FilePrefix-$utcDay.jsonl")
        $maximumBytes = 5 * 1024 * 1024
        if ([System.IO.File]::Exists($path) -and [System.IO.FileInfo]::new($path).Length -ge $maximumBytes) {
            return
        }

        $mutex = [System.Threading.Mutex]::new($false, 'Local\TAG-Observe-Write')
        try {
            $mutexAcquired = $mutex.WaitOne(50)
        }
        catch [System.Threading.AbandonedMutexException] {
            $mutexAcquired = $true
        }
        if (-not $mutexAcquired) {
            return
        }

        if ([System.IO.File]::Exists($path) -and [System.IO.FileInfo]::new($path).Length -ge $maximumBytes) {
            return
        }

        $profileRoot = [System.IO.Path]::GetDirectoryName($tagRoot)
        $tag = 'unknown'
        $versionPath = [System.IO.Path]::Combine($profileRoot, '.the-agent-guild-version')
        if ([System.IO.File]::Exists($versionPath)) {
            foreach ($versionLine in [System.IO.File]::ReadAllLines($versionPath)) {
                if ($versionLine.Trim() -cmatch '^version=(\d+(\.\d+)*)$') {
                    $tag = $Matches[1]
                    break
                }
            }
        }

        $lines = [System.Text.StringBuilder]::new()
        foreach ($fields in $Field) {
            $record = [ordered]@{ v = 1; ts = [datetime]::UtcNow.ToString('o'); tag = $tag }
            foreach ($key in $fields.Keys) { $record[$key] = $fields[$key] }
            $null = $lines.Append((ConvertTo-Json -InputObject $record -Compress)).Append("`n")
        }
        [System.IO.File]::AppendAllText(
            $path,
            $lines.ToString(),
            [System.Text.UTF8Encoding]::new($false)
        )
    }
    finally {
        if ($null -ne $mutex) {
            if ($mutexAcquired) {
                try {
                    $mutex.ReleaseMutex()
                }
                catch {
                }
            }
            try {
                $mutex.Dispose()
            }
            catch {
            }
        }
    }
}

function Send-TagEvolveCode {
    # Hands codes to TAG Evolve when the user has turned it on. Never throws and never prints.
    # The library is loaded only then, because most hook calls happen with Evolve off.
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Source,
        [AllowEmptyCollection()][string[]]$Code = @(),
        [AllowEmptyCollection()][string[]]$RuffStatistics = @(),
        [AllowNull()][AllowEmptyString()][string]$Directory
    )
    try {
        if (-not ($Code.Count + $RuffStatistics.Count)) { return }
        $tagRoot = [System.IO.Path]::GetDirectoryName((Get-TagObserveRoot))
        if (-not [System.IO.File]::Exists([System.IO.Path]::Combine($tagRoot, 'evolve', 'enabled'))) { return }
        . ([System.IO.Path]::Combine($PSScriptRoot, '..', 'the-agent-guild-evolve', 'evolve.ps1')) *> $null
        $codes = @($Code) + @(foreach ($text in $RuffStatistics) { Get-TagEvolveRuffCode -Statistics $text })
        Add-TagEvolveRecord -Source $Source -Code $codes -Directory $Directory *> $null
    }
    catch { $null = $_ }
}

function Write-TagObserveEvent {
    [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute(
        'PSAvoidUsingEmptyCatchBlock',
        '',
        Justification = 'Observe must fail silently and cannot emit diagnostics.'
    )]
    [System.Diagnostics.CodeAnalysis.SuppressMessageAttribute(
        'PSAvoidAssignmentToAutomaticVariable',
        '',
        Justification = 'The storage contract specifies the Event parameter name.'
    )]
    [CmdletBinding()]
    param(
        [AllowNull()][AllowEmptyString()][string]$Hook,
        [AllowNull()][AllowEmptyString()][string]$Event,
        [AllowNull()][AllowEmptyString()][string]$Outcome,
        [AllowNull()][string]$Decision,
        [AllowNull()][string]$Category,
        [AllowNull()][object]$ElapsedMilliseconds
    )

    try {
        Set-StrictMode -Version Latest

        $decisionValue = if ([string]::IsNullOrEmpty($Decision)) { $null } else { $Decision }
        $categoryValue = if ([string]::IsNullOrEmpty($Category)) { $null } else { $Category }

        if (-not (Test-TagObserveEnabled)) {
            return
        }

        if ($Hook -cnotin @('session-start', 'file-advisors', 'db-call-guard', 'secret-redactor', 'command-guard', 'stop-gate', 'host-error')) {
            return
        }
        if ($Event -cnotin @('hook.completed', 'hook.error', 'safeguard.decision')) {
            return
        }
        if ($Outcome.Length -gt 32 -or
            $Outcome -cnotin @(
                'ok', 'invalid-input', 'failed', 'FINDING', 'CLEAN', 'SKIPPED',
                'INCONCLUSIVE-recognized', 'INCONCLUSIVE-unrecognized'
            )) {
            return
        }
        if ($null -ne $decisionValue -and $decisionValue -cnotin @('deny', 'redact', 'block', 'none')) {
            return
        }
        if ($null -ne $categoryValue -and
            $categoryValue -cnotin @(
                'Modify', 'Load', 'Schema', 'Dynamic', 'Export', 'Script', 'Server', 'Unassessed', 'PrivacyMode',
                'Secret', 'Discard', 'History', 'Merge', 'Publish', 'Checks', 'Delete', 'Tamper', 'Teardown',
                'ModelCall', 'ToolExecution', 'System', 'UserInput', 'OtherError'
            )) {
            return
        }
        if (($ElapsedMilliseconds -isnot [int]) -and ($ElapsedMilliseconds -isnot [long])) {
            return
        }
        if ($ElapsedMilliseconds -lt 0) {
            return
        }

        Add-TagObserveRecord -FilePrefix 'events' -Field ([ordered]@{
                hook     = $Hook
                event    = $Event
                outcome  = $Outcome
                decision = $decisionValue
                category = $categoryValue
                ms       = [long]$ElapsedMilliseconds
            })
    }
    catch {
    }
}
