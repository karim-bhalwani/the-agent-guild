#Requires -Version 7.4
# -LibraryOnly loads the functions without reading an event, for tests in the same process.
param([switch]$LibraryOnly)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
if (-not $LibraryOnly) {
    [Console]::InputEncoding = [System.Text.UTF8Encoding]::new($false)
    [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
}

$observeClock = [System.Diagnostics.Stopwatch]::StartNew()
try { . (Join-Path $PSScriptRoot '..\the-agent-guild-observe\observe.ps1') } catch { }
function Send-TagObserve {
    param([string]$EventName, [string]$Outcome, [string]$Decision, [string]$Category)
    try {
        if (Get-Command Write-TagObserveEvent -ErrorAction Ignore) {
            Write-TagObserveEvent -Hook 'file-advisors' -Event $EventName -Outcome $Outcome `
                -Decision $Decision -Category $Category -ElapsedMilliseconds $observeClock.ElapsedMilliseconds
        }
    } catch { }
}

# What this call found, for TAG Evolve: fixed codes and Ruff's rule counts, never text or paths from a file.
$script:AdvisorFindings = @{
    Directory = ''
    Codes = [System.Collections.Generic.HashSet[string]]::new()
    Ruff = [System.Collections.Generic.List[string]]::new()
}
$script:AdvisorCodes = @{
    'core.changed-file-syntax' = 'check/syntax'
    'core.changed-file-secrets' = 'check/secret'
    'core.local-links' = 'check/local-links'
    'ai.skill-contract' = 'check/skill-contract'
}

function Get-LocalEntryState {
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][string]$Path, [switch]$File, [switch]$Directory)

    $root = [System.IO.Path]::GetPathRoot($Path)
    $components = @('') + @($Path.Substring($root.Length).Split(
        [System.IO.Path]::DirectorySeparatorChar, [System.StringSplitOptions]::RemoveEmptyEntries
    ))
    $cursor = $root
    for ($index = 0; $index -lt $components.Count; $index++) {
        if ($components[$index]) { $cursor = Join-Path $cursor $components[$index] }
        try {
            $entry = Get-Item -LiteralPath $cursor -Force -ErrorAction Stop
        }
        catch [System.Management.Automation.ItemNotFoundException] {
            return 'absent'
        }
        if (($entry.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { return 'unknown' }
        if (($index -lt $components.Count - 1 -or $Directory) -and -not $entry.PSIsContainer) { return 'absent' }
    }
    if ($File -and $entry.PSIsContainer) { return 'absent' }
    return 'present'
}

function Resolve-AdvisorPath {
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][string]$Workspace, [Parameter(Mandatory)][string]$Path)

    if ([System.IO.Path]::IsPathRooted($Path) -and -not [System.IO.Path]::IsPathFullyQualified($Path)) {
        return $null
    }
    try {
        $candidate = [System.IO.Path]::GetFullPath($Path, $Workspace)
    }
    catch [System.ArgumentException], [System.NotSupportedException] {
        return $null
    }
    $prefix = $Workspace.TrimEnd('\') + '\'
    if (-not $candidate.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase) -or
        $candidate.Substring(3).Contains(':')) { return $null }
    return $candidate
}

function Get-RuffExecutable {
    [CmdletBinding()]
    [OutputType([string])]
    param()

    $commands = Get-Command -Name 'ruff' -CommandType Application -All -ErrorAction SilentlyContinue |
        Where-Object { [System.IO.Path]::GetExtension($_.Source) -ieq '.exe' }
    foreach ($command in $commands) {
        $path = $command.Source
        if (-not [System.IO.Path]::IsPathFullyQualified($path) -or
            -not [System.IO.File]::Exists($path)) { continue }
        $root = [System.IO.Path]::GetPathRoot($path)
        if ($root.Length -ne 3 -or $root[1] -ne ':' -or
            [System.IO.DriveInfo]::new($root).DriveType -ne [System.IO.DriveType]::Fixed) { continue }
        if ((Get-LocalEntryState -Path $path -File) -eq 'present') { return $path }
    }
    return $null
}

function Invoke-RuffProcessCleanup {
    [CmdletBinding()]
    [OutputType([bool])]
    param([Parameter(Mandatory)][System.Diagnostics.Process]$Process)

    try {
        if (-not $Process.HasExited) { $Process.Kill($true) }
        return $Process.WaitForExit(1000)
    }
    catch [System.ComponentModel.Win32Exception], [System.InvalidOperationException],
        [System.NotSupportedException], [System.ObjectDisposedException] {
        try { return $Process.HasExited }
        catch [System.ComponentModel.Win32Exception], [System.InvalidOperationException],
            [System.ObjectDisposedException] { return $false }
    }
}

function Get-RuffResultStatus {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][int]$ExitCode,
        [Parameter(Mandatory)][AllowEmptyString()][string]$Stdout,
        [Parameter(Mandatory)][AllowEmptyString()][string]$Stderr,
        [Parameter(Mandatory)][bool]$Complete,
        [Parameter(Mandatory)][bool]$OutputExceeded
    )

    if (-not $Complete -or $OutputExceeded -or $Stderr.Length -gt 0) { return 'INCONCLUSIVE' }
    if ($Stdout.Length -eq 0) {
        if ($ExitCode -eq 0) { return 'CLEAN' }
        return 'INCONCLUSIVE'
    }
    $document = $null
    try {
        $document = [System.Text.Json.JsonDocument]::Parse($Stdout)
        $statistics = $document.RootElement
        if ($statistics.ValueKind -ne [System.Text.Json.JsonValueKind]::Array) { return 'INCONCLUSIVE' }
        if ($statistics.GetArrayLength() -eq 0) { return 'INCONCLUSIVE' }
        if ($ExitCode -ne 1) { return 'INCONCLUSIVE' }

        foreach ($entry in $statistics.EnumerateArray()) {
            if ($entry.ValueKind -ne [System.Text.Json.JsonValueKind]::Object) { return 'INCONCLUSIVE' }
            $seenProperties = [System.Collections.Generic.HashSet[string]]::new(
                [System.StringComparer]::Ordinal
            )
            foreach ($property in $entry.EnumerateObject()) {
                if ($property.Name -cnotin @('code', 'name', 'count', 'fixable', 'fixable_count') -or
                    -not $seenProperties.Add($property.Name)) {
                    return 'INCONCLUSIVE'
                }
            }
            if ($seenProperties.Count -ne 5) { return 'INCONCLUSIVE' }

            $code = $entry.GetProperty('code')
            $name = $entry.GetProperty('name')
            $count = $entry.GetProperty('count')
            $fixable = $entry.GetProperty('fixable')
            $fixableCount = $entry.GetProperty('fixable_count')
            if ($name.ValueKind -ne [System.Text.Json.JsonValueKind]::String -or
                [string]::IsNullOrWhiteSpace($name.GetString()) -or
                ($code.ValueKind -eq [System.Text.Json.JsonValueKind]::Null -and
                    $name.GetString() -cne 'invalid-syntax') -or
                ($code.ValueKind -ne [System.Text.Json.JsonValueKind]::Null -and
                    ($code.ValueKind -ne [System.Text.Json.JsonValueKind]::String -or
                        [string]::IsNullOrWhiteSpace($code.GetString()))) -or
                $count.ValueKind -ne [System.Text.Json.JsonValueKind]::Number -or
                $fixable.ValueKind -notin @(
                    [System.Text.Json.JsonValueKind]::True, [System.Text.Json.JsonValueKind]::False
                ) -or $fixableCount.ValueKind -ne [System.Text.Json.JsonValueKind]::Number) {
                return 'INCONCLUSIVE'
            }
            $countValue = [long]0
            $fixableCountValue = [long]0
            if (-not $count.TryGetInt64([ref]$countValue) -or $countValue -le 0 -or
                -not $fixableCount.TryGetInt64([ref]$fixableCountValue) -or
                $fixableCountValue -lt 0 -or $fixableCountValue -gt $countValue -or
                ($fixable.GetBoolean() -ne ($fixableCountValue -gt 0))) {
                return 'INCONCLUSIVE'
            }
        }
        return 'FINDING'
    }
    catch [System.Text.Json.JsonException], [System.InvalidOperationException],
        [System.FormatException], [System.OverflowException] {
        return 'INCONCLUSIVE'
    }
    finally {
        if ($null -ne $document) { $document.Dispose() }
    }
}

function Invoke-RuffCheck {
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)][string]$Executable,
        [Parameter(Mandatory)][string]$Workspace,
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Source,
        [ValidateRange(1, 3000)][int]$TimeoutMilliseconds = 3000
    )

    $result = @{ Status = 'INCONCLUSIVE'; CleanupFailed = $false }
    $process = $null
    $stdout = [System.IO.MemoryStream]::new()
    $stderr = [System.IO.MemoryStream]::new()
    try {
        $start = [System.Diagnostics.ProcessStartInfo]::new()
        $start.FileName = $Executable
        $start.WorkingDirectory = $Workspace
        $start.UseShellExecute = $false
        $start.CreateNoWindow = $true
        $start.RedirectStandardInput = $true
        $start.RedirectStandardOutput = $true
        $start.RedirectStandardError = $true
        foreach ($argument in @(
            'check', '--output-format', 'json', '--statistics', '--no-cache',
            '--stdin-filename', $Path, '-'
        )) {
            $start.ArgumentList.Add($argument)
        }
        $start.StandardInputEncoding = [System.Text.UTF8Encoding]::new($false)
        $process = [System.Diagnostics.Process]::new()
        $process.StartInfo = $start
        if (-not $process.Start()) { return $result }

        $timer = [System.Diagnostics.Stopwatch]::StartNew()
        $outputLimit = 131072
        $outputExceeded = $false
        $stdoutBuffer = [byte[]]::new(4096)
        $stderrBuffer = [byte[]]::new(4096)
        $stdoutTask = $process.StandardOutput.BaseStream.ReadAsync($stdoutBuffer, 0, $stdoutBuffer.Length)
        $stderrTask = $process.StandardError.BaseStream.ReadAsync($stderrBuffer, 0, $stderrBuffer.Length)
        $inputBytes = [System.Text.UTF8Encoding]::new($false).GetBytes($Source)
        $inputTask = $process.StandardInput.BaseStream.WriteAsync($inputBytes, 0, $inputBytes.Length)
        $exitTask = $process.WaitForExitAsync()
        $stdoutDone = $false
        $stderrDone = $false
        $inputDone = $false
        $timedOut = $false

        while (-not ($stdoutDone -and $stderrDone -and $inputDone -and $exitTask.IsCompleted)) {
            $pending = [System.Collections.Generic.List[System.Threading.Tasks.Task]]::new()
            if (-not $stdoutDone) { $pending.Add($stdoutTask) }
            if (-not $stderrDone) { $pending.Add($stderrTask) }
            if (-not $inputDone) { $pending.Add($inputTask) }
            if (-not $exitTask.IsCompleted) { $pending.Add($exitTask) }
            $remaining = $TimeoutMilliseconds - [int]$timer.ElapsedMilliseconds
            if ($remaining -le 0) { $timedOut = $true; break }
            $delayTask = [System.Threading.Tasks.Task]::Delay([Math]::Min($remaining, 50))
            $pending.Add($delayTask)
            $completedTask = [System.Threading.Tasks.Task]::WhenAny($pending.ToArray()).GetAwaiter().GetResult()

            if ($completedTask -eq $delayTask) { continue }
            if (-not $stdoutDone -and $completedTask -eq $stdoutTask) {
                $read = $stdoutTask.GetAwaiter().GetResult()
                if ($read -eq 0) { $stdoutDone = $true }
                else {
                    $remainingOutput = $outputLimit - $stdout.Length - $stderr.Length
                    $captured = [Math]::Min($read, [Math]::Max(0, $remainingOutput))
                    if ($captured -gt 0) { $stdout.Write($stdoutBuffer, 0, $captured) }
                    if ($captured -lt $read) { $outputExceeded = $true }
                    $stdoutTask = $process.StandardOutput.BaseStream.ReadAsync(
                        $stdoutBuffer, 0, $stdoutBuffer.Length
                    )
                }
            }
            elseif (-not $stderrDone -and $completedTask -eq $stderrTask) {
                $read = $stderrTask.GetAwaiter().GetResult()
                if ($read -eq 0) { $stderrDone = $true }
                else {
                    $remainingOutput = $outputLimit - $stdout.Length - $stderr.Length
                    $captured = [Math]::Min($read, [Math]::Max(0, $remainingOutput))
                    if ($captured -gt 0) { $stderr.Write($stderrBuffer, 0, $captured) }
                    if ($captured -lt $read) { $outputExceeded = $true }
                    $stderrTask = $process.StandardError.BaseStream.ReadAsync(
                        $stderrBuffer, 0, $stderrBuffer.Length
                    )
                }
            }
            elseif (-not $inputDone -and $completedTask -eq $inputTask) {
                $null = $inputTask.GetAwaiter().GetResult()
                $process.StandardInput.Close()
                $inputDone = $true
            }
        }

        if ($timedOut) {
            $result['CleanupFailed'] = -not (Invoke-RuffProcessCleanup -Process $process)
            if ($result['CleanupFailed']) {
                [Console]::Error.WriteLine(
                    'The Agent Guild file advisors: Ruff child-process cleanup could not be confirmed.'
                )
            }
            return $result
        }
        if (-not $process.HasExited -or -not $stdoutDone -or -not $stderrDone -or -not $inputDone) {
            return $result
        }
        $stdoutText = [System.Text.UTF8Encoding]::new($false, $true).GetString($stdout.ToArray())
        $stderrText = [System.Text.UTF8Encoding]::new($false, $true).GetString($stderr.ToArray())
        $result['Status'] = Get-RuffResultStatus -ExitCode $process.ExitCode -Stdout $stdoutText `
            -Stderr $stderrText -Complete $true -OutputExceeded $outputExceeded
        if ($result['Status'] -eq 'FINDING') { $result['Statistics'] = $stdoutText }
        return $result
    }
    catch [System.ComponentModel.Win32Exception], [System.InvalidOperationException],
        [System.IO.IOException], [System.UnauthorizedAccessException], [System.Security.SecurityException],
        [System.ArgumentException], [System.ObjectDisposedException], [System.Text.DecoderFallbackException] {
        if ($null -ne $process) {
            $result['CleanupFailed'] = -not (Invoke-RuffProcessCleanup -Process $process)
            if ($result['CleanupFailed']) {
                [Console]::Error.WriteLine(
                    'The Agent Guild file advisors: Ruff child-process cleanup could not be confirmed.'
                )
            }
        }
        return $result
    }
    finally {
        if ($null -ne $process) { $process.Dispose() }
        $stdout.Dispose()
        $stderr.Dispose()
    }
}

function Get-AdvisorTarget {
    # The paths an edit tool changed. 'apply_patch' names them in the lines that start a file section.
    [CmdletBinding()]
    [OutputType([string[]])]
    param([Parameter(Mandatory)][string]$ToolName, [AllowNull()][object]$ToolArguments)

    $isPatch = $ToolName -ceq 'apply_patch'
    if ($ToolArguments -is [string] -and (-not $isPatch -or $ToolArguments.TrimStart().StartsWith('{'))) {
        try {
            $ToolArguments = ConvertFrom-Json -InputObject $ToolArguments -AsHashtable -NoEnumerate -ErrorAction Stop
        }
        catch [System.ArgumentException] {
            return
        }
    }
    if (-not $isPatch) {
        if ($ToolArguments -is [System.Collections.IDictionary] -and $ToolArguments['path'] -is [string] -and
            -not [string]::IsNullOrWhiteSpace($ToolArguments['path'])) { $ToolArguments['path'] }
        return
    }
    $texts = if ($ToolArguments -is [string]) { @($ToolArguments) }
    elseif ($ToolArguments -is [System.Collections.IDictionary]) { @($ToolArguments.Values | Where-Object { $_ -is [string] }) }
    else { @() }
    $paths = [System.Collections.Generic.List[string]]::new()
    $updating = $false
    foreach ($line in ($texts -join "`n").Split("`n")) {
        if (-not $line.StartsWith('*** ', [System.StringComparison]::Ordinal)) { continue }
        if ($line -cmatch '^\*\*\* (Add File|Update File|Move to):(.*)$') {
            $path = $Matches[2].Trim()
            # A moved file exists only under its new name.
            if ($Matches[1] -ceq 'Move to' -and $updating) { $paths.RemoveAt($paths.Count - 1) }
            $updating = $path.Length -gt 0 -and $Matches[1] -ceq 'Update File'
            if ($path) { $paths.Add($path) }
        }
        else { $updating = $false }
    }
    $paths | Select-Object -Unique
}

function Invoke-FileAdvisor {
    [CmdletBinding()]
    [OutputType([hashtable])]
    param([Parameter(Mandatory)][hashtable]$SecretScan)

    $SecretScan['Status'] = 'SKIPPED'
    $limit = 1048576
    $buffer = [char[]]::new(4096)
    $builder = [System.Text.StringBuilder]::new()
    while ($builder.Length -le $limit) {
        $read = [Console]::In.Read($buffer, 0, [Math]::Min($buffer.Length, $limit + 1 - $builder.Length))
        if ($read -eq 0) { break }
        $null = $builder.Append($buffer, 0, $read)
    }
    $payload = $null
    if ($builder.Length -le $limit) {
        try {
            $payload = ConvertFrom-Json -InputObject $builder.ToString() -AsHashtable -NoEnumerate -ErrorAction Stop
        }
        catch [System.ArgumentException] {
            $payload = $null
        }
    }
    $valid = $payload -is [System.Collections.IDictionary] -and
        $payload['sessionId'] -is [string] -and -not [string]::IsNullOrWhiteSpace($payload['sessionId']) -and
        $payload['cwd'] -is [string] -and -not [string]::IsNullOrWhiteSpace($payload['cwd']) -and
        ($payload['timestamp'] -is [long] -or $payload['timestamp'] -is [int] -or $payload['timestamp'] -is [double]) -and
        $payload['toolName'] -is [string] -and $payload['toolResult'] -is [System.Collections.IDictionary] -and
        $payload['toolResult']['resultType'] -is [string]
    if (-not $valid) {
        [Console]::Error.WriteLine('The Agent Guild file advisors: invalid postToolUse event.')
        return @{}
    }
    if ($payload['toolName'] -cnotin @('create', 'edit', 'apply_patch') -or $payload['toolResult']['resultType'] -cne 'success') {
        return @{}
    }
    $targets = @(Get-AdvisorTarget -ToolName $payload['toolName'] -ToolArguments $payload['toolArgs'])
    if ($targets.Count -eq 0) { return @{} }
    if (-not [System.IO.Path]::IsPathFullyQualified($payload['cwd'])) { return @{} }
    try {
        $workspace = [System.IO.Path]::GetFullPath($payload['cwd'])
        $root = [System.IO.Path]::GetPathRoot($workspace)
        if ($root.Length -ne 3 -or $root[1] -ne ':' -or
            [System.IO.DriveInfo]::new($root).DriveType -ne [System.IO.DriveType]::Fixed -or
            @($workspace.Substring($root.Length).Split(
                [char]'\', [System.StringSplitOptions]::RemoveEmptyEntries
            )).Count -gt 64) { return @{} }
        if ($workspace.Length -gt $root.Length) { $workspace = $workspace.TrimEnd('\') }
        $script:AdvisorFindings.Directory = $workspace
    }
    catch [System.ArgumentException], [System.NotSupportedException] {
        return @{}
    }
    # Ruff may run once per Python file, but all runs share one limit, below the hook's timeout.
    $ruffClock = [System.Diagnostics.Stopwatch]::new()
    if ($targets.Count -eq 1) {
        $messages = @(Get-FileAdvice -Workspace $workspace -Target $targets[0] -SecretScan $SecretScan -RuffClock $ruffClock)
        if ($messages.Count -eq 0) { return @{} }
        return @{ additionalContext = $messages -join "`n" }
    }

    $unique = [System.Collections.Generic.List[string]]::new()
    $ranks = @('SKIPPED', 'CLEAN', 'INCONCLUSIVE', 'FINDING')
    foreach ($target in $targets | Select-Object -First 8) {
        $fileScan = @{ Status = 'SKIPPED' }
        try {
            foreach ($message in Get-FileAdvice -Workspace $workspace -Target $target -SecretScan $fileScan -RuffClock $ruffClock) {
                if (-not $unique.Contains($message)) { $unique.Add($message) }
            }
        }
        catch [System.IO.IOException], [System.UnauthorizedAccessException], [System.Security.SecurityException] {
            [Console]::Error.WriteLine('The Agent Guild file advisors: unable to inspect a local workspace entry.')
        }
        if ($ranks.IndexOf($fileScan['Status']) -gt $ranks.IndexOf($SecretScan['Status'])) { $SecretScan['Status'] = $fileScan['Status'] }
    }
    if ($targets.Count -gt 8) {
        [Console]::Error.WriteLine('The Agent Guild file advisors: inspection limit reached; some checks were not run.')
    }
    if ($unique.Count -eq 0) { return @{} }
    $unique.Insert(0, "This patch changed $($targets.Count) files; each message below is about one or more of them.")
    return @{ additionalContext = $unique -join "`n" }
}

function Get-FileAdvice {
    # The messages for one edited file. Text and paths from the file never appear in them.
    [CmdletBinding()]
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory)][string]$Workspace,
        [Parameter(Mandatory)][string]$Target,
        [Parameter(Mandatory)][hashtable]$SecretScan,
        [Parameter(Mandatory)][System.Diagnostics.Stopwatch]$RuffClock
    )

    $path = Resolve-AdvisorPath -Workspace $workspace -Path $Target
    if (-not $path) { return }
    $extension = [System.IO.Path]::GetExtension($path).ToLowerInvariant()
    if ($extension -notin @(
        '.ps1', '.psm1', '.psd1', '.json', '.md', '.txt', '.pem', '.key',
        '.env', '.py', '.js', '.ts', '.jsx', '.tsx', '.yaml', '.yml', '.xml',
        '.ini', '.cfg', '.csv', '.cs', '.sql', '.config', '.sh', '.tf', '.toml', '.ipynb', '.jsonc', '.envrc'
    ) -and -not [System.IO.Path]::GetFileName($path).StartsWith('.env.', [System.StringComparison]::OrdinalIgnoreCase)) { return }
    $SecretScan['Status'] = 'INCONCLUSIVE'
    if ((Get-LocalEntryState -Path $workspace -Directory) -ne 'present') {
        $SecretScan['Status'] = 'SKIPPED'
        return
    }
    $fileState = Get-LocalEntryState -Path $path -File
    if ($fileState -ne 'present') {
        if ($fileState -eq 'unknown') { $SecretScan['Status'] = 'SKIPPED' }
        return
    }
    $stream = [System.IO.File]::Open($path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read,
        [System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete)
    try {
        if ($stream.Length -gt 131072) {
            $SecretScan['Status'] = 'SKIPPED'
            return
        }
        $bytes = [byte[]]::new(131073)
        $length = 0
        while ($length -lt $bytes.Length) {
            $read = $stream.Read($bytes, $length, $bytes.Length - $length)
            if ($read -eq 0) { break }
            $length += $read
        }
        if ($length -gt 131072) {
            $SecretScan['Status'] = 'SKIPPED'
            return
        }
    }
    finally {
        $stream.Dispose()
    }
    $offset = if ($length -ge 3 -and $bytes[0] -eq 239 -and $bytes[1] -eq 187 -and $bytes[2] -eq 191) { 3 } else { 0 }
    try {
        $text = [System.Text.UTF8Encoding]::new($false, $true).GetString($bytes, $offset, $length - $offset)
    }
    catch [System.Text.DecoderFallbackException] {
        $SecretScan['Status'] = 'SKIPPED'
        return
    }
    $messages = [System.Collections.Generic.List[string]]::new()

    $privateKeyPattern = '-----BEGIN (?:RSA |EC |OPENSSH |DSA |ENCRYPTED )?PRIVATE KEY-----'
    $awsPattern = '(?<![A-Z0-9])(?:AKIA|ASIA)[A-Z0-9]{16}(?![A-Z0-9])'
    $githubPattern = '(?<![A-Za-z0-9_])(?:github_pat_[A-Za-z0-9_]{20,}|gh[pousr]_[A-Za-z0-9]{36,255})(?![A-Za-z0-9_])'
    $privateKeyFinding = $false
    $awsFinding = $false
    $githubFinding = $false
    # A password inside a database connection string, and the key of an Azure storage account.
    $connectionPattern = '(?i)(?:Server|Data Source|Host|Uid|User ?Id|Username|Database|Initial Catalog)\s*=[^;\r\n"'']{1,200};[^\r\n"'']{0,500}?\b(?:Password|Pwd)\s*=\s*(?<v>[^;"''\r\n]{1,200})'
    $placeholderPattern = '(?i)^(?:[<{$%*@\[(].*|\.{3}|x+|change.?me.*|your.*|password|pwd|secret|example.*|placeholder.*)$'
    $accountKeyPattern = 'AccountKey=(?<v>[A-Za-z0-9+/]{86}==)'
    # The public key of the local storage emulator.
    $emulatorKey = 'Eby8vdM02xNOcqFlqUwJPLlmEtlCDXJ1OUzFT50uSRZ6IFsuFq2UVErCz4I6tq/'
    $connectionFinding = $false
    if ($text.IndexOf([char]0) -ge 0) {
        $SecretScan['Status'] = 'SKIPPED'
    }
    else {
        $privateKeyFinding = $false
        $privateKeyMatches = [regex]::Matches($text, $privateKeyPattern)
        for ($index = 0; $index -lt $privateKeyMatches.Count; $index++) {
            $privateKeyMatch = $privateKeyMatches[$index]
            $blockEnd = [Math]::Min($text.Length, $privateKeyMatch.Index + 512)
            if ($index + 1 -lt $privateKeyMatches.Count) {
                $blockEnd = [Math]::Min($blockEnd, $privateKeyMatches[$index + 1].Index)
            }
            $bodyStart = $privateKeyMatch.Index + $privateKeyMatch.Length
            $footer = $privateKeyMatch.Value.Replace('BEGIN ', 'END ')
            $footerIndex = $text.IndexOf(
                $footer, $bodyStart, $blockEnd - $bodyStart, [System.StringComparison]::Ordinal
            )
            $bodyEnd = if ($footerIndex -ge 0) { $footerIndex } else { $blockEnd }
            $privateKeyBody = $text.Substring($bodyStart, $bodyEnd - $bodyStart).Trim()
            $candidateComplete = $footerIndex -ge 0 -or $blockEnd -eq $text.Length -or (
                $index + 1 -lt $privateKeyMatches.Count -and $blockEnd -eq $privateKeyMatches[$index + 1].Index
            )
            if (-not $candidateComplete -or $privateKeyBody -cnotin @(
                '<redacted example>', '<redacted private-key example>',
                '`n<redacted example>`n', '`n<redacted private-key example>`n'
            )) {
                $privateKeyFinding = $true
                break
            }
        }

        $awsFinding = $false
        $awsMatches = [regex]::Matches($text, $awsPattern)
        foreach ($awsMatch in $awsMatches) {
            if ($awsMatch.Value -cnotin @('AKIAIOSFODNN7EXAMPLE', 'ASIAIOSFODNN7EXAMPLE')) {
                $awsFinding = $true
                break
            }
        }

        $githubFinding = $false
        $githubMatches = [regex]::Matches($text, $githubPattern)
        foreach ($githubMatch in $githubMatches) {
            if ($githubMatch.Value -cnotin @(
                ('github_pat_' + ('0' * 52)), ('github_pat_' + ('0' * 64))
            )) {
                $githubFinding = $true
                break
            }
        }
        foreach ($match in [regex]::Matches($text, $connectionPattern)) {
            $value = $match.Groups['v'].Value.Trim()
            if ($value -and $value -notmatch $placeholderPattern) { $connectionFinding = $true; break }
        }
        foreach ($match in [regex]::Matches($text, $accountKeyPattern)) {
            if (-not $match.Groups['v'].Value.StartsWith($emulatorKey, [System.StringComparison]::Ordinal)) { $connectionFinding = $true; break }
        }
        $SecretScan['Status'] = 'CLEAN'
    }
    if ($connectionFinding -or $privateKeyFinding -or $awsFinding -or $githubFinding) {
        $SecretScan['Status'] = 'FINDING'
    }

    if ($extension -in @('.ps1', '.psm1', '.psd1')) {
        $tokens = $null
        $parseErrors = $null
        $null = [System.Management.Automation.Language.Parser]::ParseInput($text, [ref]$tokens, [ref]$parseErrors)
        if ($parseErrors.Count -gt 0) {
            $messages.Add('core.changed-file-syntax: PowerShell syntax errors detected in the edited file; review editor diagnostics.')
        }
    }
    if ($extension -in @('.json', '.jsonc')) {
        $options = [System.Text.Json.JsonDocumentOptions]::new()
        $options.MaxDepth = 131072
        # The tools that read these files accept comments and trailing commas.
        $leaf = [System.IO.Path]::GetFileName($path).ToLowerInvariant()
        if ($extension -eq '.jsonc' -or $leaf -match '^(?:tsconfig|jsconfig|appsettings)(?:\..+)?\.json$' -or
            $leaf -in @('devcontainer.json', 'local.settings.json', '.eslintrc.json') -or
            [System.IO.Path]::GetFileName([System.IO.Path]::GetDirectoryName($path)) -eq '.vscode') {
            $options.CommentHandling = [System.Text.Json.JsonCommentHandling]::Skip
            $options.AllowTrailingCommas = $true
        }
        try {
            $document = [System.Text.Json.JsonDocument]::Parse($text, $options)
            $jsonRoot = $document.RootElement.Clone()
            $document.Dispose()
        }
        catch [System.Text.Json.JsonException] {
            $messages.Add('core.changed-file-syntax: JSON syntax errors detected in the edited file; review editor diagnostics.')
        }
    }
    $relative = [System.IO.Path]::GetRelativePath($workspace, $path)
    $parts = $relative.Split([char]'\')
    $companion = $null
    if ($parts.Count -eq 3 -and $parts[0] -eq 'hooks' -and $extension -eq '.ps1') {
        $companion = Join-Path $workspace 'tests\hooks' $parts[1] (
            [System.IO.Path]::GetFileNameWithoutExtension($path) + '.Tests.ps1'
        )
    }
    elseif ($parts.Count -eq 4 -and $parts[0] -eq 'tests' -and $parts[1] -eq 'hooks' -and
        $parts[3].EndsWith('.Tests.ps1', [System.StringComparison]::OrdinalIgnoreCase)) {
        $companion = Join-Path $workspace 'hooks' $parts[2] ($parts[3].Substring(0, $parts[3].Length - 10) + '.ps1')
    }
    elseif ($parts.Count -eq 3 -and $parts[0] -eq 'skills' -and $parts[2] -eq 'SKILL.md') {
        $companion = Join-Path (Split-Path -LiteralPath $path) 'README.md'
    }
    if ($companion -and (Get-LocalEntryState -Path $companion -File) -eq 'present') {
        $messages.Add('core.related-files: An existing companion file may need review after this edit; update it only if behavior or documentation changed.')
    }
    if ($extension -eq '.md') {
        $markdown = ConvertFrom-Markdown -InputObject $text
        $stack = [System.Collections.Generic.Stack[hashtable]]::new()
        $stack.Push(@{ Iterator = $markdown.Tokens.GetEnumerator() })
        $visited = 1
        $targets = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        $missingLink = $false
        $truncated = $false
        while ($stack.Count -gt 0) {
            $frame = $stack.Peek()
            $iterator = $frame.Iterator
            $moved = $iterator.MoveNext()
            # Markdig enumerators are structs; retain the mutated copy across stack peeks.
            $frame.Iterator = $iterator
            if (-not $moved) {
                $null = $stack.Pop()
                continue
            }
            $node = $iterator.Current
            $visited++
            if ($visited -gt 4096) { $truncated = $true; break }
            if ($node -is [Markdig.Syntax.Inlines.LinkInline] -and -not [string]::IsNullOrEmpty($node.Url)) {
                $url = $node.Url
                $uri = $null
                if (-not [System.Uri]::TryCreate($url, [System.UriKind]::Absolute, [ref]$uri) -and
                    -not [System.IO.Path]::IsPathRooted($url)) {
                    $suffix = $url.IndexOfAny([char[]]'?#')
                    if ($suffix -ge 0) { $url = $url.Substring(0, $suffix) }
                    if ($url.Length -gt 0) {
                        $decoded = [System.Uri]::UnescapeDataString($url)
                        if (-not [System.IO.Path]::IsPathRooted($decoded)) {
                            $target = Resolve-AdvisorPath -Workspace $workspace -Path (
                                [System.IO.Path]::Combine((Split-Path -LiteralPath $path), $decoded)
                            )
                            if ($target -and -not $targets.Contains($target)) {
                                if ($targets.Count -eq 8) { $truncated = $true; break }
                                $null = $targets.Add($target)
                                if ((Get-LocalEntryState -Path $target) -eq 'absent') { $missingLink = $true }
                            }
                        }
                    }
                }
            }
            if ($node -is [Markdig.Syntax.ContainerBlock] -or $node -is [Markdig.Syntax.Inlines.ContainerInline]) {
                $stack.Push(@{ Iterator = $node.GetEnumerator() })
            }
            elseif ($node -is [Markdig.Syntax.LeafBlock] -and $null -ne $node.Inline) {
                $visited++
                if ($visited -gt 4096) { $truncated = $true; break }
                $stack.Push(@{ Iterator = $node.Inline.GetEnumerator() })
            }
        }
        if ($missingLink) {
            $messages.Add('core.local-links: A local Markdown link target is missing; review links in the edited document.')
        }
        if ($truncated) {
            [Console]::Error.WriteLine('The Agent Guild file advisors: inspection limit reached; some checks were not run.')
        }
    }
    if ($extension -eq '.json' -and $messages.Count -eq 0 -and
        (($parts.Count -eq 2 -and $parts[0] -eq 'hooks') -or
        ($parts.Count -eq 3 -and $parts[0] -eq '.github' -and $parts[1] -eq 'hooks')) -and
        -not (Test-HookRegistration -Root $jsonRoot)) {
        $messages.Add('core.artifact-contracts: Hook registration structure needs review; expected version 1 and valid event command entries.')
    }
    if ($parts[-1] -eq 'SKILL.md') {
        # The AI category owns this rule. It runs here because one more process per edit would cost more than the check.
        $skillContract = Join-Path $PSScriptRoot '..\the-agent-guild-ai\skill-contract.ps1'
        if ([System.IO.File]::Exists($skillContract)) {
            try {
                . $skillContract
                $issue = Get-SkillContractIssue -RelativePath $relative -Text $text
                if ($issue) { $messages.Add((Get-SkillContractMessage -Issue $issue)) }
            }
            catch {
                [Console]::Error.WriteLine('The Agent Guild file advisors: the skill check could not run.')
            }
        }
    }
    if ($SecretScan['Status'] -eq 'FINDING') {
        $messages.Add('core.changed-file-secrets: Potential credential detected in edited file. Review the change before committing.')
    }
    if ($extension -eq '.py' -and $text.IndexOf([char]0) -lt 0) {
        $ruffExecutable = Get-RuffExecutable
        if ($ruffExecutable) {
            $remaining = 3000 - [int]$RuffClock.ElapsedMilliseconds
            $qualityStatus = 'INCONCLUSIVE'
            if ($remaining -gt 0) {
                $RuffClock.Start()
                $qualityResult = Invoke-RuffCheck -Executable $ruffExecutable -Workspace $workspace -Path $path -Source $text `
                    -TimeoutMilliseconds $remaining
                $RuffClock.Stop()
                $qualityStatus = $qualityResult['Status']
                if ($qualityResult['Statistics']) { $script:AdvisorFindings.Ruff.Add($qualityResult['Statistics']) }
            }
        }
        else {
            # Ruff is optional, so its absence is not worth a message after every edit.
            $qualityStatus = 'SKIPPED'
        }
        if ($qualityStatus -eq 'FINDING') {
            $messages.Add(
                'core.changed-file-quality: Python lint issues detected in edited file. Review Ruff findings before committing.'
            )
        }
        elseif ($qualityStatus -eq 'INCONCLUSIVE') {
            $messages.Add(
                'core.changed-file-quality: Ruff check could not complete; review the edited file manually.'
            )
        }
    }
    foreach ($message in $messages) {
        $code = $script:AdvisorCodes[$message.Substring(0, $message.IndexOf(':'))]
        if ($code) { $null = $script:AdvisorFindings.Codes.Add($code) }
    }
    $messages
}

function Test-HookRegistration {
    [CmdletBinding()]
    [OutputType([bool])]
    param([Parameter(Mandatory)][System.Text.Json.JsonElement]$Root)

    $value = [System.Text.Json.JsonElement]::new()
    $version = [double]0
    if ($Root.ValueKind -ne [System.Text.Json.JsonValueKind]::Object -or
        -not $Root.TryGetProperty('version', [ref]$value) -or
        $value.ValueKind -ne [System.Text.Json.JsonValueKind]::Number -or
        -not $value.TryGetDouble([ref]$version) -or $version -ne 1 -or
        -not $Root.TryGetProperty('hooks', [ref]$value) -or
        $value.ValueKind -ne [System.Text.Json.JsonValueKind]::Object) { return $false }
    foreach ($eventProperty in $value.EnumerateObject()) {
        if ($eventProperty.Value.ValueKind -ne [System.Text.Json.JsonValueKind]::Array) { return $false }
        foreach ($entry in $eventProperty.Value.EnumerateArray()) {
            if ($entry.ValueKind -ne [System.Text.Json.JsonValueKind]::Object) { return $false }
            if ($entry.TryGetProperty('type', [ref]$value) -and
                ($value.ValueKind -ne [System.Text.Json.JsonValueKind]::String -or $value.GetString() -cne 'command')) {
                continue
            }
            $hasCommand = $false
            $hasShell = $false
            foreach ($field in @('powershell', 'bash', 'command', 'exec')) {
                if ($entry.TryGetProperty($field, [ref]$value)) {
                    if ($field -ne 'exec') { $hasShell = $true }
                    if ($value.ValueKind -eq [System.Text.Json.JsonValueKind]::String -and
                        -not [string]::IsNullOrWhiteSpace($value.GetString())) { $hasCommand = $true }
                }
            }
            if (-not $hasCommand -or ($entry.TryGetProperty('exec', [ref]$value) -and $hasShell)) { return $false }
            if ($entry.TryGetProperty('args', [ref]$value)) {
                if ($value.ValueKind -ne [System.Text.Json.JsonValueKind]::Array) { return $false }
                foreach ($argument in $value.EnumerateArray()) {
                    if ($argument.ValueKind -ne [System.Text.Json.JsonValueKind]::String) { return $false }
                }
            }
            if ($entry.TryGetProperty('timeoutSec', [ref]$value)) {
                $timeout = [double]0
                if ($value.ValueKind -ne [System.Text.Json.JsonValueKind]::Number -or
                    -not $value.TryGetDouble([ref]$timeout) -or $timeout -le 0 -or
                    [double]::IsInfinity($timeout)) { return $false }
            }
        }
    }
    return $true
}

function Invoke-FileAdvisorEvent {
    # Answers the event on standard input and returns the exit code.
    [CmdletBinding()]
    [OutputType([int])]
    param()

    try {
        $secretScan = @{ Status = 'SKIPPED' }
        $response = Invoke-FileAdvisor -SecretScan $secretScan
        [Console]::Out.WriteLine(($response | ConvertTo-Json -Compress))
        Send-TagObserve -EventName 'hook.completed' -Outcome 'ok'
    }
    catch [System.IO.IOException], [System.UnauthorizedAccessException], [System.Security.SecurityException],
        [System.Management.Automation.DriveNotFoundException] {
        [Console]::Error.WriteLine('The Agent Guild file advisors: unable to inspect a local workspace entry.')
        [Console]::Out.WriteLine('{}')
        Send-TagObserve -EventName 'hook.completed' -Outcome 'ok'
    }
    catch {
        [Console]::Error.WriteLine('The Agent Guild file advisors: unexpected inspection failure.')
        Send-TagObserve -EventName 'hook.error' -Outcome 'failed'
        return 1
    }
    return 0
}

if ($LibraryOnly) { return }
$exitCode = Invoke-FileAdvisorEvent
try {
    Send-TagEvolveCode -Source 'check' -Code @($script:AdvisorFindings.Codes) -RuffStatistics $script:AdvisorFindings.Ruff `
        -Directory $script:AdvisorFindings.Directory
}
catch { }
if ($exitCode -ne 0) { exit $exitCode }
