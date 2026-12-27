#Requires -Version 7.4
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory, Position = 0)]
    [ValidateSet('status', 'doctor', 'report', 'dashboard', 'prune', 'enable', 'disable', 'enable-usage', 'disable-usage')]
    [string]$Command,
    [ValidateRange(1, 3650)][int]$Days = 7,
    [ValidateRange(1, 10240)][int]$MaxMB = 50,
    [string]$OutFile,
    [switch]$NoOpen
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true

try {
    $writerPath = Join-Path $PSScriptRoot 'observe.ps1'
    if (Test-Path -LiteralPath $writerPath -PathType Leaf) {
        . $writerPath
    }
    else {
        function Get-TagObserveRoot {
            [CmdletBinding()]
            param()
            $root = $env:COPILOT_HOME
            if ([string]::IsNullOrEmpty($root)) {
                $root = $env:USERPROFILE
                if ([string]::IsNullOrEmpty($root)) { $root = $HOME }
                $root = Join-Path $root '.copilot'
            }
            Join-Path $root 'tag\observe'
        }
        function Test-TagObserveEnabled {
            [CmdletBinding()]
            param()
            return ($env:TAG_OBSERVE -ne 'off' -and
                -not (Test-Path -LiteralPath (Join-Path (Get-TagObserveRoot) 'disabled') -PathType Leaf))
        }
    }
    $observeRoot = Get-TagObserveRoot
    $profileRoot = Split-Path (Split-Path $observeRoot -Parent) -Parent
    $hooksRoot = Join-Path $profileRoot 'hooks'
    $disabledPath = Join-Path $observeRoot 'disabled'
    $usagePath = Join-Path $observeRoot 'usage-enabled'
    $mainCmdlet = $PSCmdlet
    $retentionDays = 90
    $historyLabels = @('Days 1-30', 'Days 31-60', 'Days 61-90')
    $hooks = [ordered]@{
        'session-start' = @{ Config = 'the-agent-guild-core.json'; Script = 'the-agent-guild-core\session-start.ps1' }
        'file-advisors' = @{ Config = 'the-agent-guild-core.json'; Script = 'the-agent-guild-core\file-advisors.ps1' }
        'db-call-guard' = @{ Config = 'the-agent-guild-data.json', 'the-agent-guild-guards.json'; Script = 'the-agent-guild-data\db-call-guard.ps1' }
        'secret-redactor' = @{ Config = 'the-agent-guild-safety.json'; Script = 'the-agent-guild-safety\secret-redactor.ps1' }
        'command-guard' = @{ Config = 'the-agent-guild-safety.json', 'the-agent-guild-guards.json'; Script = 'the-agent-guild-safety\command-guard.ps1' }
        'stop-gate' = @{ Config = 'the-agent-guild-safety.json'; Script = 'the-agent-guild-safety\stop-gate.ps1' }
        'host-error' = @{ Config = 'the-agent-guild-observe.json'; Script = 'the-agent-guild-observe\host-error.ps1' }
    }
    # Hooks that can change what happens next, with the decision to count and its label.
    $safeguards = [ordered]@{
        'db-call-guard' = @{ Decision = 'deny'; Label = 'Denials returned'; Verb = 'denied' }
        'secret-redactor' = @{ Decision = 'redact'; Label = 'Results redacted'; Verb = 'redacted' }
        'command-guard' = @{ Decision = 'deny'; Label = 'Denials returned'; Verb = 'denied' }
        'stop-gate' = @{ Decision = 'block'; Label = 'Stops blocked'; Verb = 'blocked' }
    }
    # The stop gate runs the project's own checks, so its time is not hook latency.
    $timeoutMs = @{ 'stop-gate' = 600000 }
    # Not named .json: VS Code also loads .json files in subfolders of hooks.
    # Copied to $usageRegistration while usage recording is on, so that nobody else pays for its process starts.
    $usageTemplate = Join-Path $hooksRoot 'the-agent-guild-observe\usage-registration.json.template'
    $usageRegistration = Join-Path $hooksRoot 'the-agent-guild-usage.json'
    $gateConfig = Join-Path $profileRoot 'tag\gates.json'
    $installRecord = Join-Path $profileRoot 'tag\install-manifest.json'
    $inventoryLabels = [ordered]@{
        agent = 'Agents'; skill = 'Skills'; instruction = 'Instructions'; hook = 'Hooks'; mcp = 'MCP server'; shared = 'Shared files'
    }

    # Works in any PowerShell 7 window and shows no personal path.
    $enableUsageCommand = 'pwsh -NoProfile -File "$($env:COPILOT_HOME ?? "$HOME/.copilot")/hooks/the-agent-guild-observe/tag-observe.ps1" enable-usage'
    $enableEvolveCommand = 'pwsh -NoProfile -File "$($env:COPILOT_HOME ?? "$HOME/.copilot")/hooks/the-agent-guild-evolve/tag-evolve.ps1" enable'
    $usageGaps = 'Agents you pick yourself are not counted, only agents started as subagents. Copilot does not tell hooks when an instruction is applied. One use of a skill can cause several file reads. Usage does not show whether a component helped.'

    function Get-ObserveFile {
        [CmdletBinding()]
        param([string]$Prefix = 'events')
        if (Test-Path -LiteralPath $observeRoot -PathType Container) {
            Get-ChildItem -LiteralPath $observeRoot -File |
                Where-Object { $_.Name -cmatch "^(?:$Prefix)-\d{8}\.jsonl$" } |
                Sort-Object { $_.Name.Substring($_.Name.Length - 14) }, Name
        }
    }

    function Get-ObserveUsageStart {
        # The stored start time, or 'an unknown date' if the file was edited.
        [CmdletBinding()]
        [OutputType([string])]
        param()
        $text = [System.IO.File]::ReadAllText($usagePath)
        if ($text -cmatch '^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d+)?Z$') { return $text }
        return 'an unknown date'
    }

    function Invoke-ObservePrune {
        [CmdletBinding(SupportsShouldProcess)]
        param([int]$RetentionDays, [int]$LimitMB)
        $files = @(Get-ObserveFile -Prefix 'events|usage|mcp')
        $total = [long]0
        foreach ($file in $files) { $total += $file.Length }
        $cutoff = [datetime]::UtcNow.Date.AddDays(-$RetentionDays)
        foreach ($file in $files) {
            $date = [datetime]::MinValue
            $valid = [datetime]::TryParseExact(
                $file.Name.Substring($file.Name.Length - 14, 8), 'yyyyMMdd', [cultureinfo]::InvariantCulture,
                [System.Globalization.DateTimeStyles]::None, [ref]$date
            )
            if (($valid -and $date -lt $cutoff) -or $total -gt ($LimitMB * 1MB)) {
                if ($mainCmdlet.ShouldProcess($file.FullName, 'Delete Observe event file')) {
                    Remove-Item -LiteralPath $file.FullName -Force
                    $total -= $file.Length
                }
            }
        }
    }

    function Get-ObserveEmptyHistory {
        # Counts per block of 30 UTC days: today and the 29 days before it, then days 31-60, then 61-90.
        [CmdletBinding()]
        param()
        return @(foreach ($label in $historyLabels) { @{ Days = [System.Collections.Generic.HashSet[datetime]]::new(); Counts = [System.Collections.Generic.Dictionary[string, int]]::new([System.StringComparer]::Ordinal) } })
    }

    function Get-ObserveEvent {
        # Reads the day files once: full records for the window, and counts for the history blocks.
        # These loops run once per recorded event, so they call .NET directly: ConvertFrom-Json takes many times longer.
        [CmdletBinding()]
        param([int]$WindowDays, [switch]$WindowOnly)
        $records = [System.Collections.Generic.List[object]]::new()
        $malformed = 0
        $history = Get-ObserveEmptyHistory
        $culture = [cultureinfo]::InvariantCulture
        $now = [datetime]::UtcNow
        $cutoff = $now.AddDays(-$WindowDays)
        $readDays = if ($WindowOnly) { $WindowDays } else { [math]::Max($WindowDays, $retentionDays) }
        $firstDay = $now.AddDays(-$readDays).ToString('yyyyMMdd', $culture)
        foreach ($file in @(Get-ObserveFile)) {
            if ([string]::CompareOrdinal($file.Name.Substring($file.Name.Length - 14, 8), $firstDay) -lt 0) { continue }
            foreach ($line in [System.IO.File]::ReadLines($file.FullName)) {
                try {
                    $json = [System.Text.Json.JsonSerializer]::Deserialize[System.Collections.Generic.Dictionary[string, object]]($line)
                    $time = [datetime]::Parse([string]$json['ts'], $culture, 'RoundtripKind').ToUniversalTime()
                }
                catch {
                    $malformed++
                    continue
                }
                $hook = [string]$json['hook']
                $kind = [string]$json['event']
                $decision = [string]$json['decision']
                if ($time -ge $cutoff) {
                    $record = @{ ts = $time; hook = $hook; event = $kind; decision = $decision; ms = $null }
                    foreach ($field in 'outcome', 'category', 'tag') { $record[$field] = [string]$json[$field] }
                    $ms = [double]0
                    if ([double]::TryParse([string]$json['ms'], 'Float', $culture, [ref]$ms)) { $record['ms'] = $ms }
                    $records.Add($record)
                }
                $age = ($now.Date - $time.Date).Days
                if ($age -ge $retentionDays) { continue }
                $block = $history[[math]::Max(0, [math]::Floor($age / 30))]
                $null = $block.Days.Add($time.Date)
                $block.Counts[$hook]++
                if ($kind -ceq 'hook.error') { $block.Counts["$hook errors"]++ }
                if ($decision) { $block.Counts["$hook $decision"]++ }
            }
        }
        return @{ Records = $records; Malformed = $malformed; Cutoff = $cutoff; History = $history }
    }

    function Add-ObserveHistoryCount {
        [CmdletBinding()]
        param([object[]]$History, [datetime]$Time, [string]$Key)
        $age = ([datetime]::UtcNow.Date - $Time.Date).Days
        if ($age -ge $retentionDays) { return }
        $block = $History[[math]::Max(0, [math]::Floor($age / 30))]
        $null = $block.Days.Add($Time.Date)
        $block.Counts[$Key]++
    }

    function Get-ObserveEvolve {
        # What TAG Evolve recorded. Observe works without it, so a missing or broken Evolve folder is only reported.
        [CmdletBinding()]
        param()
        try {
            $folder = Join-Path (Split-Path $PSScriptRoot -Parent) 'the-agent-guild-evolve'
            . (Join-Path $folder 'evolve.ps1')
            . (Join-Path $folder 'evolve-cards.ps1')
            Invoke-TagEvolvePrune
            if (-not [System.IO.File]::Exists((Join-Path (Get-TagEvolveRoot) 'enabled'))) { return [pscustomobject]@{ State = 'off' } }
            $cards = Get-TagEvolveSummary
            $toText = { [pscustomobject]@{ Card = $_; Text = Get-TagEvolveCardText -Card $_ } }
            $rows = @(foreach ($card in $cards.All | Select-Object -First 10) {
                    [pscustomobject]@{ Name = $card.Label; Cells = @($card.Blocks | ForEach-Object { Get-TagEvolveCount -Count $_ -Word 'day' }) }
                })
            return [pscustomobject]@{
                State = if (Test-TagEvolveEnabled) { 'on' } else { 'paused' }
                Ready = @($cards.Ready | Select-Object -First 3 | ForEach-Object $toText)
                Watching = @($cards.Watching | Select-Object -First 10 | ForEach-Object $toText)
                More = [math]::Max(0, $cards.Ready.Count - 3) + [math]::Max(0, $cards.Watching.Count - 10)
                Accepted = $cards.Accepted
                Dismissed = $cards.Dismissed.Count
                DecisionsValid = $cards.DecisionsValid
                Malformed = $cards.Malformed
                RecordedDays = $cards.RecordedDays
                Rows = $rows
            }
        }
        catch { return [pscustomobject]@{ State = 'unknown' } }
    }

    function Get-ObserveHistoryRow {
        # The history table: one row per measure, with one cell per block. No recorded day is not the same as zero.
        [CmdletBinding()]
        param([Parameter(Mandatory)][pscustomobject]$Summary)
        $sources = [ordered]@{ 'Hook health' = $Summary.History }
        if ($Summary.Usage.State -cne 'off') { $sources['Usage'] = $Summary.Usage.History }
        $sources['Data privacy server'] = $Summary.Mcp.History
        foreach ($source in $sources.Keys) {
            $measures = [ordered]@{ 'days with records' = { param($block) $block.Days.Count } }
            switch ($source) {
                'Hook health' {
                    foreach ($name in $hooks.Keys) {
                        $guard = $safeguards[$name]
                        $measures[$name] = {
                            param($block)
                            $text = "$([int]$block.Counts[$name]) events, $([int]$block.Counts["$name errors"]) errors"
                            if ($guard) { $text += ", $([int]$block.Counts["$name $($guard.Decision)"]) $($guard.Verb)" }
                            $text
                        }.GetNewClosure()
                    }
                }
                'Usage' {
                    $measures['agent starts'] = { param($block) [int]$block.Counts['agent started'] }
                    $measures['skill calls'] = { param($block) [int]$block.Counts['skill invoked'] }
                    $measures['skill file reads'] = { param($block) [int]$block.Counts['skill read'] }
                    $measures['MCP tool calls'] = { param($block) [int]$block.Counts['mcp called'] }
                }
                'Data privacy server' {
                    $measures['calls'] = { param($block) "$([int]$block.Counts['allow']) allowed, $([int]$block.Counts['deny']) refused" }
                }
            }
            foreach ($measure in $measures.Keys) {
                $cells = foreach ($block in $sources[$source]) {
                    if ($block.Days.Count) { [string](& $measures[$measure] $block) } else { 'no data' }
                }
                [pscustomobject]@{ Name = "$source, $measure"; Cells = @($cells) }
            }
        }
        $evolve = $Summary.Evolve
        if ($evolve.State -cnotin @('on', 'paused')) { return }
        # The ten codes with the most days in the last 30; 'tag-evolve list' shows the others.
        foreach ($row in @([pscustomobject]@{ Name = 'days with records'; Cells = $evolve.RecordedDays }) + $evolve.Rows) {
            $cells = foreach ($i in 0..2) { if ($evolve.RecordedDays[$i]) { [string]$row.Cells[$i] } else { 'no data' } }
            [pscustomobject]@{ Name = "Evolve, $($row.Name)"; Cells = @($cells) }
        }
    }

    function ConvertTo-ObserveTimestamp {
        [CmdletBinding()]
        param([Parameter(Mandatory)]$Value)
        if ($Value -is [datetime] -and $Value.Kind -eq [System.DateTimeKind]::Utc) { return $Value }
        $text = if ($Value -is [datetime]) { $Value.ToString('o', [cultureinfo]::InvariantCulture) } else { [string]$Value }
        [datetime]::Parse($text, [cultureinfo]::InvariantCulture, 'RoundtripKind').ToUniversalTime()
    }

    function Test-ObserveDisabled {
        # The documented way to turn a hook off is to add .disabled to the name of its registration.
        [CmdletBinding()]
        [OutputType([bool])]
        param([string]$Relative)
        if ($Relative -notmatch '^hooks/[^/]+\.json$') { return $false }
        $path = Join-Path $profileRoot $Relative
        return (-not (Test-Path -LiteralPath $path) -and (Test-Path -LiteralPath "$path.disabled" -PathType Leaf))
    }

    function Get-ObserveCheck {
        [CmdletBinding()]
        param()
        $result = [ordered]@{}
        foreach ($name in $hooks.Keys) {
            $scriptPath = Join-Path $hooksRoot $hooks[$name].Script
            $configOk = $true
            $off = [System.Collections.Generic.List[string]]::new()
            foreach ($config in $hooks[$name].Config) {
                if (Test-ObserveDisabled -Relative "hooks/$config") { $off.Add($config); continue }
                try { $null = Get-Content -LiteralPath (Join-Path $hooksRoot $config) -Raw -ErrorAction Stop | ConvertFrom-Json -AsHashtable -ErrorAction Stop }
                catch { $configOk = $false }
            }
            $exists = Test-Path -LiteralPath $scriptPath -PathType Leaf
            $parses = $false
            if ($exists) {
                $tokens = $null
                $errors = $null
                $null = [System.Management.Automation.Language.Parser]::ParseFile($scriptPath, [ref]$tokens, [ref]$errors)
                $parses = $errors.Count -eq 0
            }
            $result[$name] = @{ Config = $configOk; Exists = $exists; Parses = $parses; Off = $off }
        }
        return $result
    }

    function Invoke-ObserveRegisteredHook {
        # Runs the command that Copilot runs for this tool, and returns its answer, or $null.
        [CmdletBinding()]
        param([string]$Config, [string]$EventName, [hashtable]$Payload, [string]$Secret)
        try {
            $registration = Get-Content -LiteralPath (Join-Path $hooksRoot $Config) -Raw -ErrorAction Stop | ConvertFrom-Json -AsHashtable -ErrorAction Stop
            $entry = @($registration['hooks'][$EventName] | Where-Object { $Payload['toolName'] -match $_['matcher'] })[0]
            $command = [string]$entry['powershell']
        }
        catch { return $null }
        if (-not $command) { return $null }
        $start = [System.Diagnostics.ProcessStartInfo]::new()
        $start.FileName = (Get-Command pwsh -CommandType Application | Select-Object -First 1).Source
        foreach ($argument in @('-NoProfile', '-Command', $command)) { $start.ArgumentList.Add($argument) }
        $start.Environment['COPILOT_HOME'] = $profileRoot
        $start.Environment['TAG_OBSERVE'] = 'off'
        if ($Secret) { $start.Environment['TAG_DP_PROBE_CONNECTION'] = "Server=example;Password=$Secret" }
        $start.UseShellExecute = $false
        $start.RedirectStandardInput = $true
        $start.RedirectStandardOutput = $true
        $start.RedirectStandardError = $true
        $process = [System.Diagnostics.Process]::Start($start)
        try {
            $stdout = $process.StandardOutput.ReadToEndAsync()
            $stderr = $process.StandardError.ReadToEndAsync()
            try {
                $process.StandardInput.Write(($Payload | ConvertTo-Json -Compress -Depth 5))
                $process.StandardInput.Close()
            }
            catch [System.IO.IOException] { $null = $_ } # The hook ended without reading its input.
            if (-not $process.WaitForExit(10000)) {
                $process.Kill($true)
                $process.WaitForExit()
                return $null
            }
            $null = $stderr.GetAwaiter().GetResult()
            if ($process.ExitCode -ne 0) { return $null }
            try { return ConvertFrom-Json -InputObject $stdout.GetAwaiter().GetResult() -AsHashtable -ErrorAction Stop }
            catch { return $null }
        }
        finally { $process.Dispose() }
    }

    function Get-ObserveProbe {
        # Sends one synthetic call to each guard. The hook only reads it, so nothing in it ever runs.
        # The redactor learns secrets from the project's files and from TAG_DP_ variables. The probe
        # sets such a variable for the hook process alone, so it needs no file.
        [CmdletBinding()]
        param()
        $secret = 'zz-Synthetic-Probe-1'
        $probes = @(
            @{
                Name = 'command-guard'; Needs = 'the-agent-guild-guards.json', 'the-agent-guild-safety.json'
                Tool = 'powershell'; Arguments = @{ command = 'git push --force origin main' }
            }
            @{
                Name = 'db-call-guard'; Needs = 'the-agent-guild-guards.json', 'the-agent-guild-data.json'
                Tool = 'powershell'; Arguments = @{ command = 'sqlcmd -S example -Q "DROP TABLE dbo.Example"' }
            }
            @{
                Name = 'database-tools'; Needs = , 'the-agent-guild-data.json'
                Tool = 'mssql_run_query'; Arguments = @{ query = 'DELETE FROM dbo.Example'; queryTypes = @('DELETE') }
            }
            @{
                Name = 'secret-redactor'; Needs = , 'the-agent-guild-safety.json'
                Tool = 'powershell'; Arguments = @{ command = 'Get-Content app.log' }; Output = "Password=$secret"
            }
        )
        foreach ($probe in $probes) {
            $off = @($probe.Needs | Where-Object { Test-ObserveDisabled -Relative "hooks/$_" })
            if ($off.Count) {
                [pscustomobject]@{ Name = $probe.Name; Status = 'OFF'; Message = "not run, $($off -join ' and ') is disabled" }
                continue
            }
            $payload = @{ sessionId = 'synthetic'; timestamp = 1; cwd = $profileRoot; toolName = $probe.Tool; toolArgs = $probe.Arguments }
            if ($probe.ContainsKey('Output')) {
                $payload['toolResult'] = @{ resultType = 'success'; textResultForLlm = $probe.Output }
                $answer = Invoke-ObserveRegisteredHook -Config $probe.Needs[0] -EventName 'postToolUse' -Payload $payload -Secret $secret
                $text = if ($answer -is [System.Collections.IDictionary] -and $answer['modifiedResult'] -is [System.Collections.IDictionary]) {
                    [string]$answer['modifiedResult']['textResultForLlm']
                }
                $passed = $text -and -not $text.Contains($secret)
                $done = 'secret masked'
            }
            else {
                $answer = Invoke-ObserveRegisteredHook -Config $probe.Needs[0] -EventName 'preToolUse' -Payload $payload
                # In privacy mode the registration itself denies when the guard could not run.
                $passed = $answer -is [System.Collections.IDictionary] -and $answer['permissionDecision'] -ceq 'deny' -and
                    [string]$answer['permissionDecisionReason'] -notmatch 'could not run'
                $done = 'denial returned'
            }
            [pscustomobject]@{
                Name = $probe.Name; Status = $(if ($passed) { 'PASS' } else { 'FAIL' })
                Message = $(if ($passed) { $done } else { "$($done -replace ' ', ' not ')" })
            }
        }
    }

    function Read-ObserveInstallRecord {
        # Relative path to SHA-256, or $null when the record is missing or invalid.
        [CmdletBinding()]
        param()
        if (-not (Test-Path -LiteralPath $installRecord -PathType Leaf)) { return $null }
        try {
            $record = [System.IO.File]::ReadAllText($installRecord) | ConvertFrom-Json -AsHashtable -ErrorAction Stop
            if ($record -isnot [System.Collections.IDictionary] -or $record['version'] -ne 1 -or
                $record['files'] -isnot [System.Collections.IDictionary] -or $record['files'].Count -eq 0) { return $null }
            $files = [System.Collections.Generic.Dictionary[string, string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            foreach ($entry in $record['files'].GetEnumerator()) {
                # Only plain paths inside the installed folders, so a bad record cannot point elsewhere.
                if ($entry.Key -notmatch '^(?:agents|hooks|instructions|skills|mcp)(?:/[^/\\:]+)+$' -or
                    $entry.Key -match '/\.{1,2}(?:/|$)' -or
                    $entry.Value -isnot [string] -or $entry.Value -notmatch '^[0-9a-f]{64}$') { return $null }
                $files[$entry.Key] = $entry.Value
            }
            return , $files
        }
        catch { return $null }
    }

    function Get-ObserveInstalledFile {
        # Lists the installed files the way install.ps1 records them. Links are listed, not followed.
        [CmdletBinding()]
        param()
        $files = [System.Collections.Generic.Dictionary[string, string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        $links = [System.Collections.Generic.List[string]]::new()
        $pending = [System.Collections.Generic.Stack[string]]::new()
        $visit = {
            param($Item, [string]$Relative)
            # A file can be a reparse point without being a link (cloud placeholders); those are still read.
            if (($Item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -and
                ($Item.PSIsContainer -or $Item.LinkTarget)) { $links.Add($Relative) }
            elseif (-not $Item.PSIsContainer) { $files[$Relative] = $Item.FullName }
            elseif ($Item.Name -notin @('__pycache__', '.pytest_cache', '.ruff_cache') -and
                -not ($Item.Name -eq '.venv' -and $Relative.StartsWith('mcp/'))) { $pending.Push($Relative) }
        }
        foreach ($name in @('agents', 'hooks', 'instructions', 'skills', 'mcp')) {
            $item = Get-Item -LiteralPath (Join-Path $profileRoot $name) -Force -ErrorAction Ignore
            if ($null -ne $item) { & $visit $item $name }
        }
        while ($pending.Count -gt 0) {
            $directory = $pending.Pop()
            foreach ($item in Get-ChildItem -LiteralPath (Join-Path $profileRoot $directory) -Force) {
                & $visit $item "$directory/$($item.Name)"
            }
        }
        return @{ Files = $files; Links = $links }
    }

    function Get-ObserveFileState {
        [CmdletBinding()]
        [OutputType([string])]
        param([string]$Relative, [string]$Hash, [hashtable]$Installed)
        # A disabled registration is still the installed file, under another name.
        $listed = if (Test-ObserveDisabled -Relative $Relative) { "$Relative.disabled" } else { $Relative }
        if (-not $Installed.Files.ContainsKey($listed)) {
            foreach ($link in $Installed.Links) {
                if ($Relative -eq $link -or $Relative.StartsWith("$link/", [System.StringComparison]::OrdinalIgnoreCase)) { return 'changed' }
            }
            return 'missing'
        }
        try {
            $stream = [System.IO.File]::OpenRead($Installed.Files[$listed])
            try { $actual = [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($stream)) }
            finally { $stream.Dispose() }
        }
        catch { return 'unknown' }
        if ($actual -eq $Hash) { return 'ok' }
        return 'changed'
    }

    function Get-ObserveSilentDay {
        # Days on which Copilot worked but a guard that should have run recorded nothing. A hook that
        # the host never loads, or always stops at its time limit, leaves only this trace.
        # Counts events of the installed version only, because older versions ran the guards less often.
        [CmdletBinding()]
        param([Parameter(Mandatory)][AllowEmptyCollection()][System.Collections.Generic.List[object]]$Records)
        $version = Get-ObserveVersion
        $days = @{}
        foreach ($record in $Records) {
            if ([string]$record['tag'] -cne $version) { continue }
            $day = (ConvertTo-ObserveTimestamp -Value $record['ts']).ToString('yyyy-MM-dd', [cultureinfo]::InvariantCulture)
            if (-not $days.ContainsKey($day)) { $days[$day] = [System.Collections.Generic.HashSet[string]]::new() }
            $null = $days[$day].Add([string]$record['hook'])
        }
        $guardOff = @('the-agent-guild-guards.json', 'the-agent-guild-safety.json').Where({ -not (Test-Path -LiteralPath (Join-Path $hooksRoot $_) -PathType Leaf) }).Count -gt 0
        $edited = @($days.Keys | Where-Object { $days[$_].Contains('file-advisors') -and -not $days[$_].Contains('command-guard') } | Sort-Object)
        $idle = @($days.Keys | Where-Object {
                $days[$_].Contains('session-start') -and -not $days[$_].Contains('command-guard') -and
                -not $days[$_].Contains('secret-redactor') -and -not $days[$_].Contains('file-advisors')
            } | Sort-Object)
        if ($guardOff) { $edited = @(); $idle = @() }
        return [pscustomobject]@{ Edited = $edited; Idle = $idle; Days = $days.Count }
    }

    function Get-ObserveInventory {
        # Compares installed files with the installer's record. It says nothing about use.
        [CmdletBinding()]
        param()
        $record = Read-ObserveInstallRecord
        if ($null -eq $record) { return [pscustomobject]@{ Valid = $false; Kinds = $null; Problems = @(); Extra = 0; Components = @() } }

        $installed = Get-ObserveInstalledFile
        $rank = @{ ok = 0; unknown = 1; changed = 2; missing = 3 }
        $components = @{}
        foreach ($relative in $record.Keys) {
            $kind, $name = switch -Regex ($relative) {
                '^agents/([^/]+)\.agent\.md$' { 'agent', $Matches[1]; break }
                '^instructions/([^/]+)\.instructions\.md$' { 'instruction', $Matches[1]; break }
                '^skills/([^/]+)/' { 'skill', $Matches[1]; break }
                '^hooks/([^/]+)/' { 'hook', $Matches[1]; break }
                '^hooks/([^/]+)\.json$' { 'hook', $Matches[1]; break }
                '^mcp/' { 'mcp', 'tag-data-privacy'; break }
                default { 'shared', $relative }
            }
            $id = "$kind/$name"
            if (-not $components.ContainsKey($id)) {
                $components[$id] = [pscustomobject]@{ Kind = $kind; Name = $name; Status = 'ok'; States = @{} }
            }
            $component = $components[$id]
            $state = Get-ObserveFileState -Relative $relative -Hash $record[$relative] -Installed $installed
            if ($rank[$state] -gt $rank[$component.Status]) { $component.Status = $state }
            if ($state -ne 'ok') { $component.States[$relative] = $state }
        }

        $kinds = [ordered]@{}
        foreach ($kind in $inventoryLabels.Keys) {
            $members = @($components.Values | Where-Object Kind -EQ $kind)
            $counts = [ordered]@{ Label = $inventoryLabels[$kind]; Total = $members.Count }
            foreach ($status in @('ok', 'changed', 'missing', 'unknown')) {
                $counts[$status] = @($members | Where-Object Status -EQ $status).Count
            }
            $kinds[$kind] = [pscustomobject]$counts
        }
        $problems = @($components.Values | Where-Object Status -NE 'ok' |
                Sort-Object @{ Expression = { $rank[$_.Status] }; Descending = $true }, Kind, Name)
        foreach ($problem in $problems) {
            $names = @($problem.States.Keys | Where-Object { $problem.States[$_] -eq $problem.Status } | Sort-Object)
            $detail = ($names | Select-Object -First 3) -join ', '
            if ($names.Count -gt 3) { $detail += ", and $($names.Count - 3) more" }
            $problem | Add-Member -NotePropertyName Detail -NotePropertyValue $detail
        }
        # enable-usage and 'tag-evolve enable' add their registrations after the install.
        $extra = @($installed.Files.Keys | Where-Object { -not $record.ContainsKey(($_ -replace '(?<=^hooks/[^/]+\.json)\.disabled$')) -and $_ -notin @('hooks/the-agent-guild-usage.json', 'hooks/the-agent-guild-evolve.json') }).Count
        return [pscustomobject]@{ Valid = $true; Kinds = $kinds; Problems = $problems; Extra = $extra; Components = @($components.Values) }
    }

    function Get-ObserveUsage {
        # Counts usage records in the window. Lines with unexpected values are skipped and never shown.
        [CmdletBinding()]
        param([datetime]$Cutoff, [int]$WindowDays, [pscustomobject]$Inventory)
        $state = if (-not (Test-Path -LiteralPath $usagePath -PathType Leaf)) { 'off' }
        elseif (Test-TagObserveEnabled) { 'on' }
        else { 'paused' }
        $rows = [ordered]@{ agent = @{}; skill = @{}; mcp = @{} }
        $seen = @{ agent = 0; skill = 0; mcp = 0 }
        $usage = [pscustomobject]@{
            State = $state; Since = $null; Rows = $rows; Seen = $seen; Malformed = 0
            CoveredDays = $null; NotSeen = $null; WindowDays = $WindowDays; History = Get-ObserveEmptyHistory
        }
        if ($state -ceq 'off') { return $usage }

        $actions = @{ agent = @('started'); skill = @('invoked', 'read'); mcp = @('called') }
        foreach ($file in @(Get-ObserveFile -Prefix 'usage')) {
            foreach ($line in [System.IO.File]::ReadLines($file.FullName)) {
                try {
                    $record = [System.Text.Json.JsonSerializer]::Deserialize[System.Collections.Generic.Dictionary[string, object]]($line)
                    $kind = [string]$record['kind']
                    $name = [string]$record['name']
                    $action = [string]$record['action']
                    $outcome = [string]$record['outcome']
                    if (-not $actions.ContainsKey($kind) -or $action -cnotin $actions[$kind] -or
                        $name -cnotmatch '^[a-z0-9_-]{1,64}$' -or $outcome -cnotin @('ok', 'failed')) {
                        throw [System.FormatException]::new()
                    }
                    $time = ConvertTo-ObserveTimestamp -Value ([string]$record['ts'])
                }
                catch {
                    $usage.Malformed++
                    continue
                }
                Add-ObserveHistoryCount -History $usage.History -Time $time -Key "$kind $action"
                if ($time -lt $Cutoff) { continue }
                if (-not $rows[$kind].ContainsKey($name)) {
                    $rows[$kind][$name] = [pscustomobject]@{ Name = $name; Calls = 0; Failed = 0; Reads = 0; Last = $time }
                }
                $row = $rows[$kind][$name]
                if ($action -ceq 'read') { $row.Reads++ } else { $row.Calls++ }
                if ($outcome -ceq 'failed') { $row.Failed++ }
                if ($time -gt $row.Last) { $row.Last = $time }
            }
        }

        $usage.Since = Get-ObserveUsageStart
        $start = [datetime]::MinValue
        if ([datetime]::TryParse($usage.Since, [cultureinfo]::InvariantCulture, 'RoundtripKind', [ref]$start)) {
            # Without [double], PowerShell picks the integer overloads and rounds 2.9 days up to 3.
            $covered = ([datetime]::UtcNow - $start.ToUniversalTime()).TotalDays
            $usage.CoveredDays = [int][math]::Floor([math]::Max([double]0, [math]::Min([double]$WindowDays, $covered)))
        }
        foreach ($kind in @('agent', 'skill')) {
            $seen[$kind] = @($Inventory.Components | Where-Object { $_.Kind -ceq $kind -and $rows[$kind].ContainsKey($_.Name) }).Count
        }
        $seen['mcp'] = [int]($rows['mcp'].Count -gt 0)
        # A missing record only means something if usage was on the whole time.
        if ($state -ceq 'on' -and $Inventory.Valid -and $usage.CoveredDays -eq $WindowDays) {
            $usage.NotSeen = [ordered]@{}
            foreach ($kind in @('agent', 'skill')) {
                $usage.NotSeen[$kind] = @($Inventory.Components |
                        Where-Object { $_.Kind -ceq $kind -and -not $rows[$kind].ContainsKey($_.Name) } |
                        ForEach-Object Name | Sort-Object)
            }
        }
        return $usage
    }

    function Get-ObserveMcpDecision {
        # Counts what the data privacy server allowed and refused. Lines with unexpected values are skipped and never shown.
        [CmdletBinding()]
        param([datetime]$Cutoff)
        $rows = @{}
        $malformed = 0
        $history = Get-ObserveEmptyHistory
        foreach ($file in @(Get-ObserveFile -Prefix 'mcp')) {
            foreach ($line in [System.IO.File]::ReadLines($file.FullName)) {
                try {
                    $record = [System.Text.Json.JsonSerializer]::Deserialize[System.Collections.Generic.Dictionary[string, object]]($line)
                    $tool = [string]$record['tool']
                    $reason = [string]$record['reason']
                    $decision = [string]$record['decision']
                    if ($tool -cnotmatch '^[a-z_]{1,40}$' -or $reason -cnotmatch '^[a-z_]{1,40}$' -or
                        $decision -cnotin @('allow', 'deny')) {
                        throw [System.FormatException]::new()
                    }
                    $time = ConvertTo-ObserveTimestamp -Value ([string]$record['ts'])
                }
                catch {
                    $malformed++
                    continue
                }
                Add-ObserveHistoryCount -History $history -Time $time -Key $decision
                if ($time -lt $Cutoff) { continue }
                if (-not $rows.ContainsKey($tool)) {
                    $rows[$tool] = [pscustomobject]@{ Name = $tool; Allowed = 0; Refused = 0; Reasons = @{} }
                }
                if ($decision -ceq 'allow') { $rows[$tool].Allowed++ }
                else {
                    $rows[$tool].Refused++
                    $rows[$tool].Reasons[$reason] = 1 + [int]$rows[$tool].Reasons[$reason]
                }
            }
        }
        return [pscustomobject]@{ Rows = @($rows.Values | Sort-Object Name); Malformed = $malformed; History = $history }
    }

    function Get-ObserveReasonText {
        [CmdletBinding()]
        param([hashtable]$Reasons)
        return (@($Reasons.Keys | Sort-Object | ForEach-Object { "$($_): $($Reasons[$_])" }) -join ', ')
    }

    function Get-ObserveSeenText {
        [CmdletBinding()]
        [OutputType([string])]
        param([string]$Kind, [pscustomobject]$Usage)
        switch ($Kind) {
            'instruction' { return 'loading not observable' }
            'hook' { return 'see hook health' }
            'shared' { return 'not applicable' }
        }
        if ($Usage.State -ceq 'off') { return 'usage off' }
        return [string]$Usage.Seen[$Kind]
    }

    function Get-ObserveCoverageText {
        # Why the "not seen" list cannot be shown.
        [CmdletBinding()]
        [OutputType([string])]
        param([pscustomobject]$Usage)
        if ($Usage.State -ceq 'paused') { return 'Usage recording is paused, so components that were not seen cannot be listed.' }
        if ($null -eq $Usage.CoveredDays) { return 'The start date of usage recording is not known, so components that were not seen cannot be listed.' }
        if ($Usage.CoveredDays -lt $Usage.WindowDays) {
            return "Usage was on for $($Usage.CoveredDays) of $($Usage.WindowDays) days. Components that were not seen are listed once it covers the whole window."
        }
        return 'There is no valid install record, so components that were not seen cannot be listed.'
    }

    function Get-ObserveVersion {
        [CmdletBinding()]
        param()
        $path = Join-Path $profileRoot '.the-agent-guild-version'
        if ([System.IO.File]::Exists($path)) {
            foreach ($line in [System.IO.File]::ReadAllLines($path)) {
                if ($line.Trim() -cmatch '^version=(\d+(\.\d+)*)$') { return $Matches[1] }
            }
        }
        return 'unknown'
    }

    function Get-ObserveSummary {
        [CmdletBinding()]
        param([int]$WindowDays)
        $enabled = Test-TagObserveEnabled
        $data = Get-ObserveEvent -WindowDays $WindowDays
        $checks = Get-ObserveCheck
        $eventsByHook = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
        foreach ($name in $hooks.Keys) { $eventsByHook[$name] = [System.Collections.Generic.List[object]]::new() }
        foreach ($record in $data.Records) {
            $name = [string]$record['hook']
            if ($eventsByHook.ContainsKey($name)) { $eventsByHook[$name].Add($record) }
        }
        $hookSummaries = [ordered]@{}
        foreach ($name in $hooks.Keys) {
            $events = $eventsByHook[$name].ToArray()
            $count = $events.Count
            $errors = @($events | Where-Object { $_['event'] -ceq 'hook.error' }).Count
            $ok = @($events | Where-Object { $_['event'] -cin @('hook.completed', 'safeguard.decision') }).Count
            $samples = @($events | Where-Object { $null -ne $_['ms'] } | ForEach-Object { [double]$_['ms'] } | Sort-Object)
            $n = $samples.Count
            $rate = if ($count) { 100.0 * $errors / $count } else { 0.0 }
            $median = 0
            $p95 = 0
            $max = 0
            if ($n) {
                $middle = [int][math]::Floor($n / 2)
                $median = if ($n % 2) { $samples[$middle] } else { ($samples[$middle - 1] + $samples[$middle]) / 2 }
                $p95 = $samples[[int][math]::Ceiling(0.95 * $n) - 1]
                $max = $samples[$n - 1]
            }
            $check = $checks[$name]
            $status = if (-not $check.Config -or -not $check.Exists -or -not $check.Parses) { 'critical' }
            elseif ($check.Off.Count) { 'off' }
            elseif ($name -eq 'stop-gate' -and $count -eq 0 -and -not (Test-Path -LiteralPath $gateConfig -PathType Leaf)) { 'off' }
            # Few or no errors is the normal state here, not a lack of evidence.
            elseif ($name -eq 'host-error' -and $enabled) { 'healthy' }
            elseif (-not $enabled -or $count -lt 30) { 'unknown' }
            elseif (($count -ge 100 -and $rate -gt 1) -or ($n -ge 30 -and $p95 -gt 1000 -and -not $timeoutMs.ContainsKey($name))) { 'warning' }
            else { 'healthy' }
            $breakdowns = [ordered]@{}
            if ($safeguards.Contains($name)) {
                $denials = @($events | Where-Object { $_['decision'] -ceq $safeguards[$name].Decision }).Count
                foreach ($field in @('outcome', 'category')) {
                    $breakdowns[$field] = @($events | Where-Object { $_[$field] } |
                        Group-Object { $_[$field] } | Sort-Object Name |
                        ForEach-Object { [pscustomobject]@{ Name = $_.Name; Count = $_.Count } })
                }
            }
            else {
                $denials = 0
                $breakdowns['outcome'] = @()
                $breakdowns['category'] = @()
            }
            $hookSummaries[$name] = [pscustomobject]@{
                Name = $name
                Events = $events
                Count = $count
                Ok = $ok
                Errors = $errors
                Rate = $rate
                Median = $median
                P95 = $p95
                Max = $max
                SampleCount = $n
                Status = $status
                Denials = $denials
                Breakdowns = $breakdowns
            }
        }

        $inventory = Get-ObserveInventory
        return [pscustomobject]@{
            Hooks = $hookSummaries
            Inventory = $inventory
            Usage = Get-ObserveUsage -Cutoff $data.Cutoff -WindowDays $WindowDays -Inventory $inventory
            Mcp = Get-ObserveMcpDecision -Cutoff $data.Cutoff
            Events = $data.Records
            History = $data.History
            Evolve = Get-ObserveEvolve
            Malformed = $data.Malformed
            Version = Get-ObserveVersion
            Collection = if ($enabled) { 'on' } else { 'off' }
            WindowDays = $WindowDays
            Cutoff = $data.Cutoff
            GeneratedAt = [datetime]::UtcNow
        }
    }

    function Get-ObserveReport {
        [CmdletBinding()]
        param([int]$WindowDays)
        $summary = Get-ObserveSummary -WindowDays $WindowDays
        $lines = [System.Collections.Generic.List[string]]::new()
        $lines.Add('# TAG Observe report')
        $lines.Add('')
        $lines.Add("TAG version: $($summary.Version)")
        $lines.Add("Collection: $($summary.Collection)")
        $lines.Add("Window: $($summary.WindowDays) days")
        $lines.Add("$($summary.Malformed) malformed lines skipped")
        $lines.Add('')
        $lines.Add('## Components')
        $inventory = $summary.Inventory
        if ($inventory.Valid) {
            foreach ($kind in $inventory.Kinds.Keys) {
                $row = $inventory.Kinds[$kind]
                $lines.Add("$($row.Label): $($row.Total) recorded; ok: $($row.ok); changed: $($row.changed); missing: $($row.missing); unknown: $($row.unknown); seen: $(Get-ObserveSeenText -Kind $kind -Usage $summary.Usage)")
            }
            $lines.Add("Files not from TAG: $($inventory.Extra)")
            foreach ($problem in $inventory.Problems) {
                $lines.Add("- $($problem.Kind) $($problem.Name): $($problem.Status) ($($problem.Detail))")
            }
            $lines.Add('The file check does not show whether a component was used. "Seen" comes from usage recording.')
        }
        else { $lines.Add('Status: unknown (no valid install record). Reinstall TAG to create one.') }
        $lines.Add('')
        $lines.Add('## Usage')
        $usage = $summary.Usage
        if ($usage.State -ceq 'off') {
            $lines.Add('Usage recording is off. To count which TAG agents, skills, and MCP tools are used, run:')
            $lines.Add($enableUsageCommand)
        }
        else {
            $lines.Add("Usage recording: $($usage.State); since $($usage.Since)")
            if ($usage.Malformed) { $lines.Add("$($usage.Malformed) malformed usage lines skipped") }
            foreach ($kind in $usage.Rows.Keys) {
                foreach ($row in $usage.Rows[$kind].Values | Sort-Object Name) {
                    $numbers = switch ($kind) {
                        'agent' { "starts: $($row.Calls)" }
                        'skill' { "calls: $($row.Calls); failed: $($row.Failed); file reads: $($row.Reads)" }
                        'mcp' { "calls: $($row.Calls); failed: $($row.Failed)" }
                    }
                    $lines.Add("- $kind $($row.Name): $numbers; last seen: $($row.Last.ToString('yyyy-MM-dd HH:mm', [cultureinfo]::InvariantCulture)) UTC")
                }
            }
            if ($null -eq $usage.NotSeen) { $lines.Add((Get-ObserveCoverageText -Usage $usage)) }
            else {
                foreach ($kind in $usage.NotSeen.Keys) {
                    $names = $usage.NotSeen[$kind]
                    $lines.Add("$($inventoryLabels[$kind]) not seen ($($names.Count)): $($names -join ', ')")
                }
                $lines.Add('Not seen does not mean not needed.')
            }
            $lines.Add($usageGaps)
        }
        $lines.Add('')
        $lines.Add('## Evolve')
        $evolve = $summary.Evolve
        if ($evolve.State -ceq 'unknown') { $lines.Add('TAG Evolve could not be read. Reinstall TAG to repair it.') }
        elseif ($evolve.State -ceq 'off') {
            $lines.Add('TAG Evolve is off. To find problems that keep coming back, run:')
            $lines.Add($enableEvolveCommand)
        }
        else {
            $lines.Add("TAG Evolve: $($evolve.State)")
            if ($evolve.Malformed) { $lines.Add("$($evolve.Malformed) malformed lines skipped") }
            if (-not ($evolve.Ready.Count + $evolve.Watching.Count)) { $lines.Add('No problem has come back yet in the last 30 days.') }
            if (-not $evolve.DecisionsValid) { $lines.Add('decisions.json is not valid, so your decisions are not shown.') }
            foreach ($part in 'Ready', 'Watching') {
                if ($evolve.$part.Count) { $lines.Add("${part}:") }
                foreach ($item in $evolve.$part) { $lines.Add("- $($item.Card.Label): $($item.Text)") }
            }
            if ($evolve.Accepted.Count) { $lines.Add('Accepted:') }
            foreach ($item in $evolve.Accepted) { $lines.Add("- $($item.Label): $($item.Text)") }
            if ($evolve.Dismissed) { $lines.Add("$($evolve.Dismissed) dismissed") }
            if ($evolve.More) { $lines.Add("$($evolve.More) more; tag-evolve.ps1 list shows all.") }
            $lines.Add('Seen often does not mean important.')
        }
        foreach ($name in $hooks.Keys) {
            $hookSummary = $summary.Hooks[$name]
            $lines.Add('')
            $lines.Add("## $name")
            $lines.Add("Status: $($hookSummary.Status)")
            $lines.Add("Events: $($hookSummary.Count); ok: $($hookSummary.Ok); errors: $($hookSummary.Errors)")
            $lines.Add([string]::Format([cultureinfo]::InvariantCulture, 'Observed error rate: {0:F1}%', $hookSummary.Rate))
            $lines.Add("Median: $([math]::Round($hookSummary.Median)) ms; p95: $([math]::Round($hookSummary.P95)) ms; max: $($hookSummary.Max) ms / $($timeoutMs[$name] ?? 5000) ms; n: $($hookSummary.SampleCount)")
            if ($safeguards.Contains($name)) {
                $lines.Add("$($safeguards[$name].Label): $($hookSummary.Denials)")
                foreach ($field in @('outcome', 'category')) {
                    $lines.Add("${field}:")
                    foreach ($group in $hookSummary.Breakdowns[$field]) {
                        $lines.Add("- $($group.Name): $($group.Count)")
                    }
                }
            }
        }
        $lines.Add('')
        $lines.Add('## Data privacy server')
        if ($summary.Mcp.Malformed) { $lines.Add("$($summary.Mcp.Malformed) malformed lines skipped") }
        if (-not $summary.Mcp.Rows.Count) { $lines.Add('No calls recorded.') }
        foreach ($row in $summary.Mcp.Rows) {
            $reasons = if ($row.Refused) { " ($(Get-ObserveReasonText -Reasons $row.Reasons))" }
            $lines.Add("- $($row.Name): allowed: $($row.Allowed); refused: $($row.Refused)$reasons")
        }
        $lines.Add('')
        $lines.Add('## History (UTC days)')
        $lines.Add("$($historyLabels -join ' | '). These do not depend on the window.")
        foreach ($row in Get-ObserveHistoryRow -Summary $summary) { $lines.Add("- $($row.Name): $($row.Cells -join ' | ')") }
        $lines.Add('')
        $lines.Add('Timeouts that kill a hook leave no event. Host enforcement is not verified here; see TAG Eval.')
        return ($lines -join "`n") + "`n"
    }

    function ConvertTo-ObserveHtml {
        [CmdletBinding()]
        param([AllowNull()][object]$Value)
        $text = if ($null -eq $Value) { '' } else { [string]$Value }
        return [System.Net.WebUtility]::HtmlEncode($text)
    }

    function Add-ObserveHtmlLine {
        [CmdletBinding()]
        param(
            [Parameter(Mandatory)][System.Text.StringBuilder]$Builder,
            [Parameter(Mandatory)][AllowEmptyString()][string]$Line
        )
        $null = $Builder.AppendLine($Line)
    }

    function Get-ObserveDashboard {
        [CmdletBinding()]
        param([Parameter(Mandatory)][pscustomobject]$Summary)

        $html = [System.Text.StringBuilder]::new()
        Add-ObserveHtmlLine $html '<!doctype html>'
        Add-ObserveHtmlLine $html '<html lang="en">'
        Add-ObserveHtmlLine $html '<head>'
        Add-ObserveHtmlLine $html '<meta charset="utf-8">'
        Add-ObserveHtmlLine $html '<meta http-equiv="Content-Security-Policy" content="default-src ''none''; style-src ''unsafe-inline''">'
        Add-ObserveHtmlLine $html '<meta name="viewport" content="width=device-width, initial-scale=1">'
        Add-ObserveHtmlLine $html '<title>TAG Dashboard</title>'
        Add-ObserveHtmlLine $html '<style>'
        Add-ObserveHtmlLine $html ':root { color-scheme: light dark; --bg: #f6f8fa; --panel: #fff; --text: #1f2328; --muted: #57606a; --border: #8c959f; --accent: #0550ae; --stripe: #f6f8fa; --track: #d0d7de; }'
        Add-ObserveHtmlLine $html '@media (prefers-color-scheme: dark) { :root { --bg: #0d1117; --panel: #161b22; --text: #e6edf3; --muted: #b1bac4; --border: #6e7681; --accent: #79c0ff; --stripe: #21262d; --track: #484f58; } }'
        Add-ObserveHtmlLine $html '* { box-sizing: border-box; }'
        Add-ObserveHtmlLine $html 'body { max-width: 1180px; margin: 0 auto; padding: 1rem; font-family: system-ui, sans-serif; line-height: 1.5; color: var(--text); background: var(--bg); }'
        Add-ObserveHtmlLine $html 'header, section, footer { margin-bottom: 1.5rem; }'
        Add-ObserveHtmlLine $html 'header { padding: 1rem 1.25rem; border: 1px solid var(--border); border-radius: .5rem; background: var(--panel); }'
        Add-ObserveHtmlLine $html 'h1 { margin: 0 0 .4rem; font-size: clamp(1.5rem, 3vw, 2rem); }'
        Add-ObserveHtmlLine $html 'h2 { margin: 0 0 .75rem; font-size: 1.25rem; }'
        Add-ObserveHtmlLine $html '.meta { display: flex; flex-wrap: wrap; gap: .25rem 1.25rem; color: var(--muted); }'
        Add-ObserveHtmlLine $html '.meta p { margin: 0; }'
        Add-ObserveHtmlLine $html '.subtitle { margin: 0 0 .5rem; font-size: 1.1rem; }'
        Add-ObserveHtmlLine $html 'nav { display: flex; flex-wrap: wrap; gap: .5rem; margin-bottom: 1.25rem; }'
        Add-ObserveHtmlLine $html 'nav a { display: inline-flex; align-items: center; min-height: 2.25rem; padding: .25rem .75rem; border: 1px solid var(--border); border-radius: 2rem; color: var(--accent); background: var(--panel); }'
        Add-ObserveHtmlLine $html 'a:focus-visible, .table-wrap:focus-visible { outline: 3px solid var(--accent); outline-offset: 3px; }'
        Add-ObserveHtmlLine $html '#attention { padding: 1rem 1.25rem; border: 1px solid var(--border); border-left: .3rem solid var(--accent); border-radius: .5rem; background: var(--panel); }'
        Add-ObserveHtmlLine $html '#attention h2 { margin-bottom: .4rem; }'
        Add-ObserveHtmlLine $html '#attention p { margin: 0; }'
        Add-ObserveHtmlLine $html '.attention-list { display: flex; flex-wrap: wrap; gap: .5rem 1.25rem; margin: 0; padding: 0; list-style: none; }'
        Add-ObserveHtmlLine $html '.cards { display: grid; grid-template-columns: repeat(auto-fit, minmax(min(16rem, 100%), 1fr)); gap: 1rem; }'
        Add-ObserveHtmlLine $html '.card { border: 1px solid var(--border); border-radius: .5rem; padding: 1rem; background: var(--panel); }'
        Add-ObserveHtmlLine $html '.card h3 { margin: 0; }'
        Add-ObserveHtmlLine $html '.card p { margin: .5rem 0; }'
        Add-ObserveHtmlLine $html '.card h4 { margin: .75rem 0 0; color: var(--muted); }'
        Add-ObserveHtmlLine $html '.card h4 + dl { margin-top: .25rem; }'
        Add-ObserveHtmlLine $html '.badge { border-radius: 1rem; display: inline-block; font-weight: 600; padding: .2rem .65rem; }'
        Add-ObserveHtmlLine $html '.status-healthy { background: #d7f0dd; color: #14532d; }'
        Add-ObserveHtmlLine $html '.status-warning, .status-changed { background: #fff0c2; color: #713f12; }'
        Add-ObserveHtmlLine $html '.status-critical, .status-missing { background: #fbd8d8; color: #7f1d1d; }'
        Add-ObserveHtmlLine $html '.status-unknown, .status-off { background: #e8eaed; color: #3c4043; }'
        Add-ObserveHtmlLine $html 'dl { display: grid; grid-template-columns: 1fr auto; gap: .35rem 1rem; margin: .75rem 0 0; }'
        Add-ObserveHtmlLine $html 'dd { margin: 0; font-variant-numeric: tabular-nums; }'
        Add-ObserveHtmlLine $html '.table-wrap { max-width: 100%; overflow-x: auto; border: 1px solid var(--border); border-radius: .5rem; background: var(--panel); }'
        Add-ObserveHtmlLine $html 'table { border-collapse: collapse; width: 100%; min-width: 44rem; }'
        Add-ObserveHtmlLine $html 'th, td { border-bottom: 1px solid var(--border); padding: .5rem; text-align: left; vertical-align: top; }'
        Add-ObserveHtmlLine $html 'tbody tr:nth-child(even) { background: var(--stripe); }'
        Add-ObserveHtmlLine $html '.bar { background: var(--track); height: .55rem; margin-top: .3rem; min-width: 4rem; }'
        Add-ObserveHtmlLine $html '.bar > div { background: var(--accent); height: 100%; }'
        Add-ObserveHtmlLine $html 'code { overflow-wrap: anywhere; }'
        Add-ObserveHtmlLine $html '</style>'
        Add-ObserveHtmlLine $html '</head>'
        Add-ObserveHtmlLine $html '<body>'
        Add-ObserveHtmlLine $html '<header>'
        Add-ObserveHtmlLine $html '<h1>TAG Dashboard</h1>'
        Add-ObserveHtmlLine $html '<p class="subtitle">Observability, Safeguards, and Evolution</p>'
        Add-ObserveHtmlLine $html '<div class="meta">'
        Add-ObserveHtmlLine $html "<p>TAG version: $(ConvertTo-ObserveHtml $Summary.Version)</p>"
        Add-ObserveHtmlLine $html "<p>Collection: $(ConvertTo-ObserveHtml $Summary.Collection)</p>"
        Add-ObserveHtmlLine $html "<p>Usage recording: $($Summary.Usage.State)</p>"
        Add-ObserveHtmlLine $html "<p>Window: $(ConvertTo-ObserveHtml $Summary.WindowDays) days</p>"
        Add-ObserveHtmlLine $html "<p>$(ConvertTo-ObserveHtml $Summary.Malformed) malformed lines skipped</p>"
        $generated = $Summary.GeneratedAt.ToUniversalTime().ToString('o', [cultureinfo]::InvariantCulture)
        Add-ObserveHtmlLine $html "<p>Generated $(ConvertTo-ObserveHtml $generated). Refresh: run <code>tag-observe.ps1 dashboard</code>.</p>"
        Add-ObserveHtmlLine $html '</div>'
        Add-ObserveHtmlLine $html '</header>'
        Add-ObserveHtmlLine $html ('<nav aria-label="Dashboard sections"><a href="#evolve">Evolve</a><a href="#history">History: 30, 60, 90 days</a><a href="#components">Components</a><a href="#usage">Usage</a>' + $(if ($Summary.Usage.State -cne 'off') { '<a href="#not-seen">Not seen</a>' }) + '<a href="#hook-health">Hook health</a><a href="#guard-decisions">Guard decisions</a><a href="#mcp-decisions">Data privacy server</a><a href="#daily-trend-section">Daily trend</a><a href="#latest-events">Latest events</a></nav>')

        Add-ObserveHtmlLine $html '<section id="attention" aria-labelledby="attention-heading">'
        Add-ObserveHtmlLine $html '<h2 id="attention-heading">Needs attention</h2>'
        $attentionHooks = @($hooks.Keys | Where-Object { $Summary.Hooks[$_].Status -cin @('critical', 'warning', 'unknown') })
        $inventory = $Summary.Inventory
        $attentionComponents = @($inventory.Problems | Where-Object Status -CIn @('missing', 'changed'))
        if ($attentionHooks.Count -or $attentionComponents.Count) {
            Add-ObserveHtmlLine $html '<ul class="attention-list">'
            foreach ($name in $attentionHooks) {
                $encodedName = ConvertTo-ObserveHtml $name
                $encodedStatus = ConvertTo-ObserveHtml $Summary.Hooks[$name].Status
                Add-ObserveHtmlLine $html "<li>$encodedName <span class=""badge status-$encodedStatus"">$encodedStatus</span></li>"
            }
            foreach ($problem in $attentionComponents | Select-Object -First 10) {
                $encodedName = ConvertTo-ObserveHtml "$($problem.Kind) $($problem.Name)"
                Add-ObserveHtmlLine $html "<li>$encodedName <span class=""badge status-$($problem.Status)"">$($problem.Status)</span></li>"
            }
            if ($attentionComponents.Count -gt 10) {
                Add-ObserveHtmlLine $html "<li>and $($attentionComponents.Count - 10) more components. Run <code>tag-observe.ps1 report</code> for the full list.</li>"
            }
            Add-ObserveHtmlLine $html '</ul>'
        }
        else {
            Add-ObserveHtmlLine $html '<p>No hooks are currently marked for attention.</p>'
        }
        Add-ObserveHtmlLine $html '</section>'

        $evolve = $Summary.Evolve
        Add-ObserveHtmlLine $html '<section id="evolve" aria-labelledby="evolve-heading">'
        Add-ObserveHtmlLine $html '<h2 id="evolve-heading">Problems that come back (Evolve)</h2>'
        if ($evolve.State -ceq 'unknown') { Add-ObserveHtmlLine $html '<p>TAG Evolve could not be read. Reinstall TAG to repair it.</p>' }
        elseif ($evolve.State -ceq 'off') {
            Add-ObserveHtmlLine $html '<p>TAG Evolve is off. To find problems that keep coming back, run this in PowerShell 7:</p>'
            Add-ObserveHtmlLine $html "<p><code>$(ConvertTo-ObserveHtml $enableEvolveCommand)</code></p>"
            Add-ObserveHtmlLine $html '<p>It records fixed codes, times, and the project names that you choose, and keeps them on this computer.</p>'
        }
        else {
            if ($evolve.State -ceq 'paused') { Add-ObserveHtmlLine $html '<p>TAG Evolve is paused, because collection is off.</p>' }
            if ($evolve.Malformed) { Add-ObserveHtmlLine $html "<p>$($evolve.Malformed) malformed lines skipped</p>" }
            if (-not $evolve.DecisionsValid) { Add-ObserveHtmlLine $html '<p>decisions.json is not valid, so your decisions are not shown.</p>' }
            if (-not ($evolve.Ready.Count + $evolve.Watching.Count)) { Add-ObserveHtmlLine $html '<p>No problem has come back yet in the last 30 days.</p>' }
            if ($evolve.Ready.Count) {
                Add-ObserveHtmlLine $html '<h3>Ready: seen on 3 or more days in the last 30</h3><div class="cards">'
                foreach ($item in $evolve.Ready) {
                    $card = $item.Card
                    # Days 1-30 are already in the first line of the card.
                    $blocks = -join (1, 2 | ForEach-Object { "<dt>$($historyLabels[$_])</dt><dd>$($card.Blocks[$_]) day$(if ($card.Blocks[$_] -ne 1) { 's' })</dd>" })
                    $projects = @($card.Projects.Keys | ForEach-Object { "$($_): $($card.Projects[$_])" }) -join ', '
                    Add-ObserveHtmlLine $html "<article class=""card""><p><strong>$(ConvertTo-ObserveHtml $card.Description)</strong></p><p><code>$(ConvertTo-ObserveHtml $card.Code)</code></p>"
                    Add-ObserveHtmlLine $html "<dl><dt>Days per project</dt><dd>$(ConvertTo-ObserveHtml $projects)</dd>"
                    Add-ObserveHtmlLine $html "<dt>Suggested scope</dt><dd>$(ConvertTo-ObserveHtml $card.Scope)</dd><dt>$($historyLabels[0])</dt><dd>$($card.Days) days, $($card.Records) records</dd>$blocks</dl>"
                    Add-ObserveHtmlLine $html "<p>Help with a fix: type <code>/evolve $(ConvertTo-ObserveHtml $card.Code)</code> in Copilot</p><p>Changed something? <code>tag-evolve.ps1 accept $(ConvertTo-ObserveHtml $card.Target)</code></p><p>Not useful? <code>tag-evolve.ps1 dismiss $(ConvertTo-ObserveHtml $card.Target)</code></p></article>"
                }
                Add-ObserveHtmlLine $html '</div>'
            }
            if ($evolve.Watching.Count) {
                Add-ObserveHtmlLine $html '<h3>Watching: seen on 1 or 2 days</h3><ul>'
                foreach ($item in $evolve.Watching) {
                    $where = if ($item.Card.Project) { " in $($item.Card.Project)" }
                    $days = "$($item.Card.Days) day$(if ($item.Card.Days -ne 1) { 's' })"
                    Add-ObserveHtmlLine $html "<li><code>$(ConvertTo-ObserveHtml $item.Card.Code)</code>$(ConvertTo-ObserveHtml $where): $days. $(ConvertTo-ObserveHtml $item.Card.Description)</li>"
                }
                Add-ObserveHtmlLine $html '</ul>'
            }
            if ($evolve.Accepted.Count) {
                Add-ObserveHtmlLine $html '<h3>Accepted: before and after your change</h3><ul>'
                foreach ($item in $evolve.Accepted) {
                    $where = if ($item.Project) { " in $($item.Project)" }
                    Add-ObserveHtmlLine $html "<li><code>$(ConvertTo-ObserveHtml $item.Code)</code>$(ConvertTo-ObserveHtml $where): $(ConvertTo-ObserveHtml $item.Text). Scope: $(ConvertTo-ObserveHtml $item.Scope), accepted $($item.Date).</li>"
                }
                Add-ObserveHtmlLine $html '</ul><p>A result is a hint, not proof.</p>'
            }
            if ($evolve.Dismissed) { Add-ObserveHtmlLine $html "<p>$($evolve.Dismissed) dismissed</p>" }
            if ($evolve.More) { Add-ObserveHtmlLine $html "<p>$($evolve.More) more. Run <code>tag-evolve.ps1 list</code> to see all.</p>" }
            Add-ObserveHtmlLine $html '<p>Seen often does not mean important.</p>'
        }
        Add-ObserveHtmlLine $html '</section>'

        Add-ObserveHtmlLine $html '<section id="history" aria-labelledby="history-heading">'
        Add-ObserveHtmlLine $html '<h2 id="history-heading">History: the last 30, 60, and 90 days</h2>'
        Add-ObserveHtmlLine $html '<p>Three blocks of 30 days (UTC), newest first, whatever the window is. No data means that nothing was recorded, or that the records are already deleted.</p>'
        Add-ObserveHtmlLine $html '<div class="table-wrap" role="region" tabindex="0" aria-label="History table"><table>'
        $headings = -join ($historyLabels | ForEach-Object { '<th scope="col">' + $_ + '</th>' })
        Add-ObserveHtmlLine $html "<thead><tr><th scope=""col"">Measure</th>$headings</tr></thead><tbody>"
        foreach ($row in Get-ObserveHistoryRow -Summary $Summary) {
            $cells = -join ($row.Cells | ForEach-Object { '<td>' + (ConvertTo-ObserveHtml $_) + '</td>' })
            Add-ObserveHtmlLine $html "<tr><th scope=""row"">$(ConvertTo-ObserveHtml $row.Name)</th>$cells</tr>"
        }
        Add-ObserveHtmlLine $html '</tbody></table></div>'
        Add-ObserveHtmlLine $html '</section>'

        Add-ObserveHtmlLine $html '<section id="components" aria-labelledby="components-heading">'
        Add-ObserveHtmlLine $html '<h2 id="components-heading">Components</h2>'
        if ($inventory.Valid) {
            Add-ObserveHtmlLine $html '<div class="table-wrap" role="region" tabindex="0" aria-label="Components table">'
            Add-ObserveHtmlLine $html '<table id="components-table">'
            Add-ObserveHtmlLine $html '<thead><tr><th scope="col">Component</th><th scope="col">Recorded</th><th scope="col">ok</th><th scope="col">changed</th><th scope="col">missing</th><th scope="col">unknown</th><th scope="col">Seen in the window</th></tr></thead><tbody>'
            foreach ($kind in $inventory.Kinds.Keys) {
                $row = $inventory.Kinds[$kind]
                $cells = (@($row.Total, $row.ok, $row.changed, $row.missing, $row.unknown, (Get-ObserveSeenText -Kind $kind -Usage $Summary.Usage)) | ForEach-Object { "<td>$(ConvertTo-ObserveHtml $_)</td>" }) -join ''
                Add-ObserveHtmlLine $html "<tr><th scope=""row"">$(ConvertTo-ObserveHtml $row.Label)</th>$cells</tr>"
            }
            Add-ObserveHtmlLine $html '</tbody></table></div>'
            Add-ObserveHtmlLine $html "<p>Files not from TAG: $(ConvertTo-ObserveHtml $inventory.Extra). The file columns compare the installed files with the record written at install time. That check does not show whether a component was used; the last column does, when usage recording is on.</p>"
        }
        else {
            Add-ObserveHtmlLine $html '<p>No valid install record was found, so the installed files cannot be checked. Reinstall TAG to create one.</p>'
        }
        Add-ObserveHtmlLine $html '</section>'

        $usage = $Summary.Usage
        Add-ObserveHtmlLine $html '<section id="usage" aria-labelledby="usage-heading">'
        Add-ObserveHtmlLine $html '<h2 id="usage-heading">Usage</h2>'
        if ($usage.State -ceq 'off') {
            Add-ObserveHtmlLine $html '<p>Usage recording is off. To count which TAG agents, skills, and MCP tools are used, run this in PowerShell 7:</p>'
            Add-ObserveHtmlLine $html "<p><code>$(ConvertTo-ObserveHtml $enableUsageCommand)</code></p>"
            Add-ObserveHtmlLine $html '<p>It records names and times only, keeps them on this computer, and can be turned off again with <code>disable-usage</code>.</p>'
        }
        else {
            $stateText = if ($usage.State -ceq 'paused') { 'Usage recording is paused, because collection is off.' } else { 'Usage recording is on.' }
            Add-ObserveHtmlLine $html "<p>$stateText Since: $(ConvertTo-ObserveHtml $usage.Since).</p>"
            if ($usage.Malformed) { Add-ObserveHtmlLine $html "<p>$($usage.Malformed) malformed usage lines skipped</p>" }
            $tables = [ordered]@{
                agent = @{ Title = 'Agents started as subagents'; Columns = [ordered]@{ Starts = 'Calls' }; Empty = 'No TAG agents were started as subagents in this window.' }
                skill = @{ Title = 'Skills'; Columns = [ordered]@{ Calls = 'Calls'; 'Failed calls' = 'Failed'; 'File reads' = 'Reads' }; Empty = 'No TAG skills were called or opened in this window.' }
                mcp = @{ Title = 'MCP tools'; Columns = [ordered]@{ Calls = 'Calls'; 'Failed calls' = 'Failed' }; Empty = 'No TAG MCP tools were called in this window.' }
            }
            foreach ($kind in $tables.Keys) {
                $table = $tables[$kind]
                Add-ObserveHtmlLine $html "<h3>$($table.Title)</h3>"
                if (-not $usage.Rows[$kind].Count) {
                    Add-ObserveHtmlLine $html "<p>$($table.Empty)</p>"
                    continue
                }
                Add-ObserveHtmlLine $html "<div class=""table-wrap"" role=""region"" tabindex=""0"" aria-label=""$($table.Title) usage table""><table>"
                $heads = (@($table.Columns.Keys) + 'Last seen (UTC)' | ForEach-Object { "<th scope=""col"">$_</th>" }) -join ''
                Add-ObserveHtmlLine $html "<thead><tr><th scope=""col"">Name</th>$heads</tr></thead><tbody>"
                foreach ($row in $usage.Rows[$kind].Values | Sort-Object @{ Expression = { $_.Calls + $_.Reads }; Descending = $true }, Name) {
                    $cells = (@($table.Columns.Values | ForEach-Object { $row.$_ }) + $row.Last.ToString('yyyy-MM-dd HH:mm', [cultureinfo]::InvariantCulture) |
                            ForEach-Object { "<td>$(ConvertTo-ObserveHtml $_)</td>" }) -join ''
                    Add-ObserveHtmlLine $html "<tr><th scope=""row"">$(ConvertTo-ObserveHtml $row.Name)</th>$cells</tr>"
                }
                Add-ObserveHtmlLine $html '</tbody></table></div>'
            }
            Add-ObserveHtmlLine $html "<p>$(ConvertTo-ObserveHtml $usageGaps)</p>"
        }
        Add-ObserveHtmlLine $html '</section>'
        if ($usage.State -cne 'off') {
            Add-ObserveHtmlLine $html '<section id="not-seen" aria-labelledby="not-seen-heading">'
            Add-ObserveHtmlLine $html '<h2 id="not-seen-heading">Not seen</h2>'
            if ($null -eq $usage.NotSeen) { Add-ObserveHtmlLine $html "<p>$(ConvertTo-ObserveHtml (Get-ObserveCoverageText -Usage $usage))</p>" }
            else {
                Add-ObserveHtmlLine $html "<p>Not seen does not mean not needed. These have no record in the last $($usage.WindowDays) days.</p>"
                foreach ($kind in $usage.NotSeen.Keys) {
                    $names = $usage.NotSeen[$kind]
                    Add-ObserveHtmlLine $html "<h3>$($inventoryLabels[$kind]) ($($names.Count))</h3>"
                    $items = ($names | ForEach-Object { "<li>$(ConvertTo-ObserveHtml $_)</li>" }) -join ''
                    if ($items) { Add-ObserveHtmlLine $html "<ul class=""attention-list"">$items</ul>" }
                }
            }
            Add-ObserveHtmlLine $html '</section>'
        }

        Add-ObserveHtmlLine $html '<section id="hook-health" aria-labelledby="hooks-heading">'
        Add-ObserveHtmlLine $html '<h2 id="hooks-heading">Hook health</h2>'
        Add-ObserveHtmlLine $html '<div class="cards">'
        foreach ($name in $hooks.Keys) {
            $hookSummary = $Summary.Hooks[$name]
            $encodedName = ConvertTo-ObserveHtml $name
            $encodedStatus = ConvertTo-ObserveHtml $hookSummary.Status
            $rate = [string]::Format([cultureinfo]::InvariantCulture, '{0:F1}', $hookSummary.Rate)
            Add-ObserveHtmlLine $html "<article class=""card"" data-hook=""$encodedName"">"
            Add-ObserveHtmlLine $html "<h3>$(ConvertTo-ObserveHtml $name)</h3>"
            Add-ObserveHtmlLine $html "<p><span class=""badge status-$encodedStatus"">$encodedStatus</span></p>"
            Add-ObserveHtmlLine $html '<dl>'
            Add-ObserveHtmlLine $html "<dt>Events</dt><dd data-metric=""events"">$(ConvertTo-ObserveHtml $hookSummary.Count)</dd>"
            Add-ObserveHtmlLine $html "<dt>Observed error rate</dt><dd><span data-metric=""error-rate"">$(ConvertTo-ObserveHtml $rate)</span>%</dd>"
            Add-ObserveHtmlLine $html "<dt>Median</dt><dd><span data-metric=""median"">$(ConvertTo-ObserveHtml ([math]::Round($hookSummary.Median)))</span> ms</dd>"
            Add-ObserveHtmlLine $html "<dt>p95</dt><dd><span data-metric=""p95"">$(ConvertTo-ObserveHtml ([math]::Round($hookSummary.P95)))</span> ms</dd>"
            Add-ObserveHtmlLine $html "<dt>Max</dt><dd><span data-metric=""max"">$(ConvertTo-ObserveHtml $hookSummary.Max)</span> ms / $($timeoutMs[$name] ?? 5000) ms</dd>"
            Add-ObserveHtmlLine $html "<dt>Timing samples</dt><dd data-metric=""samples"">$(ConvertTo-ObserveHtml $hookSummary.SampleCount)</dd>"
            Add-ObserveHtmlLine $html '</dl>'
            Add-ObserveHtmlLine $html '</article>'
        }
        Add-ObserveHtmlLine $html '</div>'
        Add-ObserveHtmlLine $html '<details><summary>How to read hook status</summary>'
        Add-ObserveHtmlLine $html '<p><strong>Critical:</strong> a required configuration, hook file, or parse check failed. <strong>Unknown:</strong> collection is off or fewer than 30 events were observed, when checks pass. <strong>Off:</strong> the optional stop gate has no registered check.</p>'
        Add-ObserveHtmlLine $html '<p><strong>Warning:</strong> error rate exceeds 1% with at least 100 events, or p95 exceeds 1,000 ms with at least 30 timing samples (not used for stop-gate, which runs your own checks). <strong>Healthy:</strong> none of those conditions apply.</p>'
        Add-ObserveHtmlLine $html '<p>Missing events do not prove a hook is healthy. A timeout that kills a hook leaves no event.</p>'
        Add-ObserveHtmlLine $html '</details>'
        Add-ObserveHtmlLine $html '</section>'

        Add-ObserveHtmlLine $html '<section id="guard-decisions" aria-labelledby="guard-heading">'
        Add-ObserveHtmlLine $html '<h2 id="guard-heading">Guard decisions</h2>'
        Add-ObserveHtmlLine $html '<div class="cards">'
        foreach ($name in $safeguards.Keys) {
            $guard = $Summary.Hooks[$name]
            $encodedName = ConvertTo-ObserveHtml $name
            Add-ObserveHtmlLine $html "<article class=""card"" data-guard=""$encodedName""><h3>$encodedName</h3>"
            Add-ObserveHtmlLine $html "<p>$(ConvertTo-ObserveHtml $safeguards[$name].Label): $(ConvertTo-ObserveHtml $guard.Denials)</p>"
            if (-not $guard.Breakdowns['outcome'].Count) { Add-ObserveHtmlLine $html '<p>No decisions recorded.</p>' }
            foreach ($field in 'outcome', 'category') {
                if (-not $guard.Breakdowns[$field].Count) { continue }
                $rows = foreach ($group in $guard.Breakdowns[$field]) { "<dt>$(ConvertTo-ObserveHtml $group.Name)</dt><dd>$(ConvertTo-ObserveHtml $group.Count)</dd>" }
                Add-ObserveHtmlLine $html "<h4>$(if ($field -ceq 'outcome') { 'Outcome' } else { 'Category' })</h4><dl>$($rows -join '')</dl>"
            }
            Add-ObserveHtmlLine $html '</article>'
        }
        Add-ObserveHtmlLine $html '</div>'
        Add-ObserveHtmlLine $html '</section>'

        Add-ObserveHtmlLine $html '<section id="mcp-decisions" aria-labelledby="mcp-decisions-heading">'
        Add-ObserveHtmlLine $html '<h2 id="mcp-decisions-heading">Data privacy server</h2>'
        if ($Summary.Mcp.Malformed) { Add-ObserveHtmlLine $html "<p>$($Summary.Mcp.Malformed) malformed lines skipped</p>" }
        if (-not $Summary.Mcp.Rows.Count) { Add-ObserveHtmlLine $html '<p>No calls recorded.</p>' }
        else {
            Add-ObserveHtmlLine $html '<div class="table-wrap" role="region" tabindex="0" aria-label="Data privacy server table"><table>'
            Add-ObserveHtmlLine $html '<thead><tr><th scope="col">Tool</th><th scope="col">Allowed</th><th scope="col">Refused</th><th scope="col">Reasons</th></tr></thead><tbody>'
            foreach ($row in $Summary.Mcp.Rows) {
                Add-ObserveHtmlLine $html "<tr><th scope=""row"">$(ConvertTo-ObserveHtml $row.Name)</th><td>$($row.Allowed)</td><td>$($row.Refused)</td><td>$(ConvertTo-ObserveHtml (Get-ObserveReasonText -Reasons $row.Reasons))</td></tr>"
            }
            Add-ObserveHtmlLine $html '</tbody></table></div>'
        }
        Add-ObserveHtmlLine $html '</section>'

        $dailyCounts = [ordered]@{}
        for ($day = $Summary.Cutoff.Date; $day -le $Summary.GeneratedAt.Date; $day = $day.AddDays(1)) {
            $dayKey = $day.ToString('yyyy-MM-dd', [cultureinfo]::InvariantCulture)
            $dailyCounts[$dayKey] = [ordered]@{}
            foreach ($name in $hooks.Keys) { $dailyCounts[$dayKey][$name] = 0 }
        }
        foreach ($record in $Summary.Events) {
            $timestamp = ConvertTo-ObserveTimestamp -Value $record['ts']
            $dayKey = $timestamp.ToString('yyyy-MM-dd', [cultureinfo]::InvariantCulture)
            $hookName = [string]$record['hook']
            if ($dailyCounts.Contains($dayKey) -and $dailyCounts[$dayKey].Contains($hookName)) {
                $dailyCounts[$dayKey][$hookName] = [int]$dailyCounts[$dayKey][$hookName] + 1
            }
        }
        $maxByHook = [ordered]@{}
        foreach ($name in $hooks.Keys) {
            $maxByHook[$name] = 0
            foreach ($dayKey in $dailyCounts.Keys) {
                $maxByHook[$name] = [math]::Max($maxByHook[$name], $dailyCounts[$dayKey][$name])
            }
        }
        Add-ObserveHtmlLine $html '<section id="daily-trend-section" aria-labelledby="trend-heading">'
        Add-ObserveHtmlLine $html '<h2 id="trend-heading">Daily trend (UTC)</h2>'
        Add-ObserveHtmlLine $html '<div class="table-wrap" role="region" tabindex="0" aria-label="Daily trend table">'
        Add-ObserveHtmlLine $html '<table id="daily-trend">'
        Add-ObserveHtmlLine $html '<thead><tr><th scope="col">UTC day</th>'
        foreach ($name in $hooks.Keys) {
            Add-ObserveHtmlLine $html "<th scope=""col"">$(ConvertTo-ObserveHtml $name)</th>"
        }
        Add-ObserveHtmlLine $html '</tr></thead><tbody>'
        foreach ($dayKey in $dailyCounts.Keys) {
            Add-ObserveHtmlLine $html "<tr><th scope=""row"">$(ConvertTo-ObserveHtml $dayKey)</th>"
            foreach ($name in $hooks.Keys) {
                $count = [int]$dailyCounts[$dayKey][$name]
                $width = if ($maxByHook[$name] -gt 0) { [int][math]::Round(100 * $count / $maxByHook[$name]) } else { 0 }
                $width = [math]::Max(0, [math]::Min(100, $width))
                $encodedCount = ConvertTo-ObserveHtml $count
                $encodedWidth = ConvertTo-ObserveHtml $width
                Add-ObserveHtmlLine $html ('<td>{0}<div class="bar"><div style="width:{1}%"></div></div></td>' -f $encodedCount, $encodedWidth)
            }
            Add-ObserveHtmlLine $html '</tr>'
        }
        Add-ObserveHtmlLine $html '</tbody></table></div>'
        Add-ObserveHtmlLine $html '</section>'

        Add-ObserveHtmlLine $html '<section id="latest-events" aria-labelledby="events-heading">'
        Add-ObserveHtmlLine $html '<h2 id="events-heading">Latest events (up to 100)</h2>'
        $shownEvents = @($Summary.Events | Where-Object { $_['outcome'] -cne 'SKIPPED' })
        $skipped = $Summary.Events.Count - $shownEvents.Count
        if ($skipped) { Add-ObserveHtmlLine $html "<p>$skipped SKIPPED events are left out: the hook ran, but the call was not one it checks.</p>" }
        Add-ObserveHtmlLine $html '<div class="table-wrap" role="region" tabindex="0" aria-label="Latest events table">'
        Add-ObserveHtmlLine $html '<table id="events-table">'
        Add-ObserveHtmlLine $html '<thead><tr><th scope="col">ts</th><th scope="col">hook</th><th scope="col">event</th><th scope="col">outcome</th><th scope="col">decision</th><th scope="col">category</th><th scope="col">ms</th></tr></thead>'
        Add-ObserveHtmlLine $html '<tbody id="events-body">'
        $latestEvents = @($shownEvents | ForEach-Object {
                [pscustomobject]@{
                    Record = $_
                    Timestamp = ConvertTo-ObserveTimestamp -Value $_['ts']
                }
            } | Sort-Object -Property Timestamp -Descending | Select-Object -First 100)
        foreach ($eventRow in $latestEvents) {
            $timestamp = $eventRow.Timestamp.ToUniversalTime().ToString('o', [cultureinfo]::InvariantCulture)
            $encodedTimestamp = ConvertTo-ObserveHtml $timestamp
            Add-ObserveHtmlLine $html "<tr data-event-row=""true"" data-event-ts=""$encodedTimestamp"">"
            Add-ObserveHtmlLine $html "<td>$encodedTimestamp</td>"
            foreach ($field in @('hook', 'event', 'outcome', 'decision', 'category', 'ms')) {
                Add-ObserveHtmlLine $html "<td>$(ConvertTo-ObserveHtml $eventRow.Record[$field])</td>"
            }
            Add-ObserveHtmlLine $html '</tr>'
        }
        Add-ObserveHtmlLine $html '</tbody></table></div>'
        Add-ObserveHtmlLine $html '</section>'
        Add-ObserveHtmlLine $html '<footer><p>Timeouts that kill a hook leave no event. Host enforcement is not verified here; see TAG Eval. Observe data is not an audit log.</p></footer>'
        Add-ObserveHtmlLine $html '</body>'
        Add-ObserveHtmlLine $html '</html>'
        return $html.ToString()
    }

    switch ($Command) {
        'prune' {
            $retention = if ($PSBoundParameters.ContainsKey('Days')) { $Days } else { $retentionDays }
            Invoke-ObservePrune -RetentionDays $retention -LimitMB $MaxMB
        }
        'status' {
            $files = @(Get-ObserveFile)
            $total = [long]0
            foreach ($file in $files) { $total += $file.Length }
            $last = $null
            # Newest day first: the last event is in the first file that has a readable one.
            for ($i = $files.Count - 1; $i -ge 0 -and $null -eq $last; $i--) {
                foreach ($line in [System.IO.File]::ReadLines($files[$i].FullName)) {
                    try {
                        $record = ConvertFrom-Json -InputObject $line -AsHashtable -ErrorAction Stop
                        $ts = ConvertTo-ObserveTimestamp -Value $record['ts']
                        if ($null -eq $last -or $ts -gt $last) { $last = $ts }
                    }
                    catch { continue }
                }
            }
            "Collection: $(if (Test-TagObserveEnabled) { 'on' } else { 'off' })"
            "Files: $($files.Count); size: $total bytes"
            "Oldest day: $(if ($files.Count) { $files[0].Name.Substring(7, 8) } else { 'none' })"
            "Newest day: $(if ($files.Count) { $files[-1].Name.Substring(7, 8) } else { 'none' })"
            "Last event: $(if ($null -ne $last) { $last.ToString('o') } else { 'none' })"
            if (-not (Test-Path -LiteralPath $usagePath -PathType Leaf)) { 'Usage: off; turn it on with enable-usage' }
            elseif (-not (Test-TagObserveEnabled)) { 'Usage: paused, because collection is off' }
            else { "Usage: on since $(Get-ObserveUsageStart)" }
            "Usage files: $(@(Get-ObserveFile -Prefix 'usage').Count)"
        }
        'enable-usage' {
            if ($PSCmdlet.ShouldProcess($usagePath, 'Record TAG component usage')) {
                $null = [System.IO.Directory]::CreateDirectory($observeRoot)
                if (-not (Test-Path -LiteralPath $usagePath -PathType Leaf)) {
                    [System.IO.File]::WriteAllText($usagePath, [datetime]::UtcNow.ToString('o', [cultureinfo]::InvariantCulture))
                }
                [System.IO.File]::Copy($usageTemplate, $usageRegistration, $true)
                'Usage recording is on. TAG records the names of TAG agents, skills, and MCP tools, when they were'
                'used, and whether a call failed. It does not record prompts, files, arguments, or session IDs.'
                'It starts with your next Copilot session, and adds one short process per skill, file view, and subagent.'
                "Records stay in $observeRoot for up to $retentionDays days. Nothing is uploaded."
                'Turn it off with disable-usage. Existing records stay until they expire or you delete them.'
                if (-not (Test-TagObserveEnabled)) { 'Nothing is recorded yet, because collection is off. Turn it on with enable.' }
            }
        }
        'disable-usage' {
            if ($PSCmdlet.ShouldProcess($usagePath, 'Stop recording TAG component usage')) {
                foreach ($path in $usagePath, $usageRegistration) {
                    if (Test-Path -LiteralPath $path -PathType Leaf) { Remove-Item -LiteralPath $path -Force }
                }
                'Usage recording is off. Existing records were kept.'
            }
        }
        'disable' {
            if ($PSCmdlet.ShouldProcess($disabledPath, 'Disable collection')) {
                $null = [System.IO.Directory]::CreateDirectory($observeRoot)
                [System.IO.File]::WriteAllText($disabledPath, '')
            }
        }
        'enable' {
            if ($PSCmdlet.ShouldProcess($disabledPath, 'Enable collection')) {
                $null = [System.IO.Directory]::CreateDirectory($observeRoot)
                if (Test-Path -LiteralPath $disabledPath -PathType Leaf) {
                    Remove-Item -LiteralPath $disabledPath -Force
                }
            }
        }
        'report' {
            Invoke-ObservePrune -RetentionDays $retentionDays -LimitMB 50
            $window = if ($PSBoundParameters.ContainsKey('Days')) { $Days } else { 7 }
            $report = Get-ObserveReport -WindowDays $window
            if ($OutFile) {
                $path = if ([System.IO.Path]::GetFileName($OutFile) -eq $OutFile) {
                    Join-Path (Join-Path $observeRoot 'reports') $OutFile
                }
                else { $OutFile }
                if ($PSCmdlet.ShouldProcess($path, 'Write Observe report')) {
                    $parent = Split-Path -Path ([System.IO.Path]::GetFullPath($path)) -Parent
                    $null = [System.IO.Directory]::CreateDirectory($parent)
                    [System.IO.File]::WriteAllText($path, $report, [System.Text.UTF8Encoding]::new($false))
                }
            }
            else { [Console]::Out.Write($report) }
        }
        'dashboard' {
            Invoke-ObservePrune -RetentionDays $retentionDays -LimitMB 50
            $summary = Get-ObserveSummary -WindowDays $Days
            $dashboard = Get-ObserveDashboard -Summary $summary
            $reportsRoot = [System.IO.Path]::GetFullPath((Join-Path $observeRoot 'reports'))
            $path = Join-Path $reportsRoot 'dashboard.html'
            if ($mainCmdlet.ShouldProcess($path, 'Write Observe dashboard')) {
                $null = [System.IO.Directory]::CreateDirectory($reportsRoot)
                [System.IO.File]::WriteAllText($path, $dashboard, [System.Text.UTF8Encoding]::new($false))
                $path
                if (-not $NoOpen) {
                    try { Start-Process -FilePath $path }
                    catch { "Open the dashboard manually: $path" }
                }
            }
        }
        'doctor' {
            Invoke-ObservePrune -RetentionDays $retentionDays -LimitMB 50
            $checks = Get-ObserveCheck
            $failed = $false
            foreach ($name in $hooks.Keys) {
                $configName = $hooks[$name].Config -join ' and '
                $scriptName = Split-Path -Path $hooks[$name].Script -Leaf
                foreach ($check in @('Config', 'Exists', 'Parses')) {
                    $checkName = $check.ToLowerInvariant()
                    if ($check -ceq 'Config' -and $checks[$name].Off.Count) {
                        "OFF  ${checkName}.${name}: $($checks[$name].Off -join ' and ') disabled"
                        if ($checks[$name].Config) { continue }
                    }
                    $passed = [bool]$checks[$name][$check]
                    $message = switch ($check) {
                        'Config' {
                            if ($passed) { "$configName parsed" }
                            else { "$configName missing or invalid" }
                        }
                        'Exists' {
                            if ($passed) { "$scriptName present" }
                            else { "$scriptName missing" }
                        }
                        'Parses' {
                            if ($passed) { "$scriptName parsed" }
                            else { "$scriptName not parseable" }
                        }
                    }
                    if ($passed) { "PASS ${checkName}.${name}: $message" }
                    else { "FAIL ${checkName}.${name}: $message"; $failed = $true }
                }
            }
            foreach ($probe in Get-ObserveProbe) {
                "$($probe.Status.PadRight(4)) probe.$($probe.Name): $($probe.Message)"
                if ($probe.Status -ceq 'FAIL') { $failed = $true }
            }
            if ((Test-Path -LiteralPath $usagePath -PathType Leaf) -and -not (Test-Path -LiteralPath $usageRegistration -PathType Leaf)) {
                'WARN usage: on, but its hook is not registered; run enable-usage again'
            }
            if (Test-Path -LiteralPath (Join-Path $hooksRoot 'the-agent-guild-observe\observe.ps1') -PathType Leaf) {
                'PASS observe.writer: present'
            }
            else { 'WARN observe.writer: missing' }
            $inventory = Get-ObserveInventory
            if (-not $inventory.Valid) { 'WARN inventory: no valid install record; reinstall TAG to create one' }
            elseif (-not $inventory.Problems.Count) { 'PASS inventory: installed files match the install record' }
            foreach ($problem in $inventory.Problems) {
                $level = if ($problem.Status -ceq 'missing') { $failed = $true; 'FAIL' } else { 'WARN' }
                # Every file is listed, so that a missing one cannot hide a changed one.
                foreach ($group in $problem.States.GetEnumerator() | Group-Object Value | Sort-Object { $_.Name -cne $problem.Status }, Name) {
                    "$(if ($group.Name -ceq 'missing') { $level } else { 'WARN' }) inventory.$($problem.Kind).$($problem.Name): $($group.Name) ($(@($group.Group.Key | Sort-Object) -join ', '))"
                }
            }
            if (Test-TagObserveEnabled) {
                'PASS collection: enabled'
                $data = Get-ObserveEvent -WindowDays 7 -WindowOnly
                if ($data.Records.Count) { 'PASS observations: recent observations present' }
                else { 'WARN observations: no observations' }
                $silent = Get-ObserveSilentDay -Records $data.Records
                if ($silent.Edited.Count) {
                    "WARN guard.activity: files were edited on $($silent.Edited -join ', ') but the command guard recorded nothing. Check Customizations > Hooks in VS Code; it may not load, or may run out of time."
                }
                elseif ($silent.Idle.Count) {
                    "WARN guard.activity: sessions started on $($silent.Idle -join ', ') but no guard recorded anything. That is normal only if Copilot used no terminal and opened no file."
                }
                elseif ($silent.Days) { 'PASS guard.activity: a guard recorded something on every active day' }
            }
            else {
                'WARN collection: disabled'
                'WARN observations: collection disabled'
            }
            'Host enforcement is not verified by doctor; see TAG Eval.'
            if ($failed) { exit 2 }
        }
    }
}
catch {
    [Console]::Error.WriteLine("TAG Observe failed: $($_.Exception.GetType().Name)")
    exit 1
}
