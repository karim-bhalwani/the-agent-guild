#Requires -Version 7.4
# safety.pre-tool-guards: runs the database guard and the command guard in one process, before
# terminal commands, file edits, and the GitHub MCP tools that merge or delete. Each guard is loaded as
# a library and fails on its own.
# Returns deny or no decision; never allow, ask, or modified input. Always exits 0.
# Renaming hooks\the-agent-guild-data.json or -safety.json to *.disabled still turns that guard off.
[CmdletBinding()]
param([switch]$LibraryOnly)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$script:PreToolClock = [System.Diagnostics.Stopwatch]::StartNew()
# The host stops the process after 5 seconds. Starting PowerShell takes part of that.
$script:PreToolDeadline = 4000
$script:PreToolInputLimit = 1048576

function Get-PreToolRecord {
    # Runs one guard. Returns its output, plus what Observe records about it.
    param([string]$Hook, [scriptblock]$Decide, [scriptblock]$Convert)
    $started = $script:PreToolClock.ElapsedMilliseconds
    $record = @{ Hook = $Hook; Output = '{}'; Event = 'hook.error'; Outcome = 'failed'; Decision = 'none'; Category = '' }
    try {
        $result = & $Decide
        $record.Output = & $Convert $result
        $record.Event = 'safeguard.decision'
        $record.Outcome = $result.Outcome
        $record.Decision = $result.Decision
        $record.Category = $result.CategoryKey
    }
    catch { $record.Output = '{}' }
    $record.Milliseconds = $script:PreToolClock.ElapsedMilliseconds - $started
    $record
}

function Test-PreToolNeedsDatabaseGuard {
    # False only when the database guard would certainly answer SKIPPED, so loading it would waste time.
    # Every name that guard looks for contains one of these texts. Anything unclear counts as needed.
    param([AllowEmptyString()][string]$EventText)
    try { $payload = ConvertFrom-Json -InputObject $EventText -AsHashtable -NoEnumerate -ErrorAction Stop }
    catch { return $true }
    if ($payload -isnot [System.Collections.IDictionary] -or $payload['toolName'] -isnot [string]) { return $true }
    # Only terminal commands can hold a database call.
    if ($payload['toolName'] -cne 'powershell') { return $false }
    $toolArgs = $payload['toolArgs']
    if ($toolArgs -isnot [System.Collections.IDictionary] -or $toolArgs['command'] -isnot [string]) { return $true }
    # PowerShell drops quotes and backticks inside a word, and `u{71} stands for a letter.
    $text = $toolArgs['command'].Replace('"', '').Replace("'", '')
    if ($text.Contains('`u{') -or [regex]::IsMatch($text, '[^\x00-\x7F]')) { return $true }
    $text = $text.Replace('`', '')
    foreach ($part in 'sql', 'bcp', 'py', 'psycopg', 'tag-data-privacy', 'dba', 'odbc', 'oledb', 'database') {
        if ($text.Contains($part, [System.StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    $false
}

# Loading a guard with -LibraryOnly sets the variable of that name in this script too.
$asLibrary = [bool]$LibraryOnly
$hooksRoot = [System.IO.Path]::GetDirectoryName($PSScriptRoot)
$inputText = ''
$inputRead = $asLibrary
if (-not $asLibrary) {
    try {
        [Console]::InputEncoding = [System.Text.UTF8Encoding]::new($false)
        [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
        $buffer = [char[]]::new(8192)
        $builder = [System.Text.StringBuilder]::new()
        while ($builder.Length -le $script:PreToolInputLimit) {
            $read = [Console]::In.Read($buffer, 0, [Math]::Min($buffer.Length, $script:PreToolInputLimit + 1 - $builder.Length))
            if ($read -eq 0) { break }
            $null = $builder.Append($buffer, 0, $read)
        }
        $inputText = $builder.ToString()
        $inputRead = $true
    }
    catch { $null = $_ }
}

$script:PreToolHasDatabaseGuard = $false
$script:PreToolSkipsDatabaseGuard = $false
$script:PreToolHasCommandGuard = $false
$script:PreToolProblems = [System.Collections.Generic.List[string]]::new()
if ([System.IO.File]::Exists([System.IO.Path]::Combine($hooksRoot, 'the-agent-guild-data.json'))) {
    $databaseGuard = [System.IO.Path]::Combine($hooksRoot, 'the-agent-guild-data', 'db-call-guard.ps1')
    # A missing guard is reported even when this command does not need it.
    if (-not $asLibrary -and [System.IO.File]::Exists($databaseGuard) -and -not (Test-PreToolNeedsDatabaseGuard -EventText $inputText)) {
        $script:PreToolSkipsDatabaseGuard = $true
    }
    else {
        try {
            . $databaseGuard -LibraryOnly
            $script:PreToolHasDatabaseGuard = $true
        }
        catch { $script:PreToolProblems.Add('db-call-guard') }
    }
}
if ([System.IO.File]::Exists([System.IO.Path]::Combine($hooksRoot, 'the-agent-guild-safety.json'))) {
    try {
        . ([System.IO.Path]::Combine($PSScriptRoot, 'command-guard.ps1')) -LibraryOnly
        $script:PreToolHasCommandGuard = $true
    }
    catch { $script:PreToolProblems.Add('command-guard') }
}

function Get-PreToolRecordSet {
    # One record per guard that ran, in order. Stops at the first denial.
    param([AllowEmptyString()][string]$EventText, [bool]$PrivacyMode)
    foreach ($name in $script:PreToolProblems) {
        @{ Hook = $name; Output = '{}'; Event = 'hook.error'; Outcome = 'failed'; Decision = 'none'; Category = ''; Milliseconds = [long]0 }
    }
    $privacy = $PrivacyMode
    # Only terminal commands can hold a database call, so an edit skips that guard.
    $isTerminal = $EventText.Contains('"powershell"', [System.StringComparison]::Ordinal)
    if ($script:PreToolSkipsDatabaseGuard -and $isTerminal) {
        @{ Hook = 'db-call-guard'; Output = '{}'; Event = 'safeguard.decision'; Outcome = 'SKIPPED'; Decision = 'none'; Category = ''; Milliseconds = [long]0 }
    }
    if ($script:PreToolHasDatabaseGuard -and $isTerminal) {
        $record = Get-PreToolRecord -Hook 'db-call-guard' -Convert { ConvertTo-DbCallGuardOutput -Result $args[0] } `
            -Decide { Get-DbCallGuardDecision -EventText $EventText -PrivacyMode:$privacy }
        $record
        if ($record.Decision -eq 'deny') { return }
    }
    if ($script:PreToolHasCommandGuard) {
        $left = [int]($script:PreToolDeadline - $script:PreToolClock.ElapsedMilliseconds)
        Get-PreToolRecord -Hook 'command-guard' -Convert { ConvertTo-CommandGuardOutput -Result $args[0] } `
            -Decide { Get-CommandGuardDecision -EventText $EventText -DeadlineMilliseconds ([Math]::Min($script:CmdGuardDefaultDeadline, $left)) }
    }
}

if ($asLibrary) { return }

$records = @()
$output = '{}'
try {
    if ($inputRead) {
        $privacyMode = [System.IO.File]::Exists([System.IO.Path]::Combine([System.IO.Path]::GetDirectoryName($hooksRoot), 'tag-data-privacy', 'block-mssql-tool'))
        $records = @(Get-PreToolRecordSet -EventText $inputText -PrivacyMode $privacyMode)
        # Denials end the list, so there is at most one.
        foreach ($record in $records) { if ($record.Decision -eq 'deny') { $output = $record.Output } }
    }
}
catch { $output = '{}' }
[Console]::Out.WriteLine($output)
try {
    . ([System.IO.Path]::Combine($hooksRoot, 'the-agent-guild-observe', 'observe.ps1'))
    foreach ($record in $records) {
        Write-TagObserveEvent -Hook $record.Hook -Event $record.Event -Outcome $record.Outcome `
            -Decision $record.Decision -Category $record.Category -ElapsedMilliseconds $record.Milliseconds
    }
}
catch { $null = $_ }
exit 0
