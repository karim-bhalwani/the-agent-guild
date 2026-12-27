#Requires -Version 7.4
# Opt-in usage records: which TAG agents, skills, and MCP tools were used.
# Needs observe.ps1 to be loaded first. Callers discard all output and errors.

function Get-TagUsageMcpTool {
    [CmdletBinding()]
    [OutputType([string])]
    param()

    'list_sources', 'list_tables', 'describe_table', 'list_relationships', 'check_query',
    'create_synthetic', 'query_synthetic', 'list_extracts', 'read_extract'
}

function Test-TagUsageEnabled {
    [CmdletBinding()]
    [OutputType([bool])]
    param()

    return ((Test-TagObserveEnabled) -and
        (Test-Path -LiteralPath (Join-Path (Get-TagObserveRoot) 'usage-enabled') -PathType Leaf))
}

function Get-TagUsageProperty {
    # A property of a JSON object, or $null. JsonDocument starts faster than ConvertFrom-Json.
    [CmdletBinding()]
    param([AllowNull()][object]$Element, [string]$Name)

    if ($Element -isnot [System.Text.Json.JsonElement] -or
        $Element.ValueKind -ne [System.Text.Json.JsonValueKind]::Object) { return $null }
    $value = [System.Text.Json.JsonElement]::new()
    if (-not $Element.TryGetProperty($Name, [ref]$value)) { return $null }
    if ($value.ValueKind -eq [System.Text.Json.JsonValueKind]::String) { return $value.GetString() }
    return $value
}

function Test-TagUsageComponent {
    # Only names that the installer recorded count, so other people's components are never written.
    [CmdletBinding()]
    [OutputType([bool])]
    param([string]$Kind, [AllowNull()][object]$Name)

    if ($Name -isnot [string]) { return $false }
    if ($Kind -ceq 'mcp') { return ($Name -cin @(Get-TagUsageMcpTool)) }
    if ($Name -cnotmatch '^[a-z0-9-]{1,64}$') { return $false }

    $recordPath = Join-Path (Split-Path (Get-TagObserveRoot) -Parent) 'install-manifest.json'
    $file = Get-Item -LiteralPath $recordPath -ErrorAction Ignore
    if ($null -eq $file -or $file.Length -gt 1MB) { return $false }
    $entry = if ($Kind -ceq 'agent') { "agents/$Name.agent.md" } else { "skills/$Name/SKILL.md" }
    $document = [System.Text.Json.JsonDocument]::Parse([System.IO.File]::ReadAllText($recordPath))
    try {
        $version = Get-TagUsageProperty -Element $document.RootElement -Name 'version'
        if ("$version" -cne '1') { return $false }
        $files = Get-TagUsageProperty -Element $document.RootElement -Name 'files'
        return ($null -ne (Get-TagUsageProperty -Element $files -Name $entry))
    }
    finally { $document.Dispose() }
}

function Write-TagUsageEvent {
    [CmdletBinding()]
    param([string]$Kind, [AllowNull()][object]$Name, [string]$Action, [string]$Outcome)

    if (-not (Test-TagUsageComponent -Kind $Kind -Name $Name)) { return }
    Add-TagObserveRecord -FilePrefix 'usage' -Field ([ordered]@{
            kind = $Kind; name = $Name; action = $Action; outcome = $Outcome
        })
}

function Get-TagUsageOutcome {
    [CmdletBinding()]
    [OutputType([string])]
    param([System.Text.Json.JsonElement]$Payload)

    $result = Get-TagUsageProperty -Element $Payload -Name 'toolResult'
    if ((Get-TagUsageProperty -Element $result -Name 'resultType') -ceq 'success') { return 'ok' }
    return 'failed'
}

function Add-TagRecorderUsage {
    # Records a skill call, a TAG MCP call, or a subagent start.
    [CmdletBinding()]
    param([string]$EventName, [AllowEmptyString()][string]$EventText)

    if (-not (Test-TagUsageEnabled) -or $EventText.Length -gt 1048576) { return }
    $document = [System.Text.Json.JsonDocument]::Parse($EventText)
    try {
        $payload = $document.RootElement
        if ($EventName -ceq 'subagentStart') {
            $agent = Get-TagUsageProperty -Element $payload -Name 'agentName'
            Write-TagUsageEvent -Kind 'agent' -Name $agent -Action 'started' -Outcome 'ok'
            return
        }

        # The host may ignore the registered matcher, so the tool name is checked here.
        $tool = Get-TagUsageProperty -Element $payload -Name 'toolName'
        if ($tool -isnot [string]) { return }
        $outcome = if ($EventName -ceq 'postToolUse') { Get-TagUsageOutcome -Payload $payload } else { 'failed' }
        if ($tool -ceq 'skill') {
            $arguments = Get-TagUsageProperty -Element $payload -Name 'toolArgs'
            $skill = Get-TagUsageProperty -Element $arguments -Name 'skill'
            Write-TagUsageEvent -Kind 'skill' -Name $skill -Action 'invoked' -Outcome $outcome
        }
        elseif ($tool -ceq 'view' -and $EventName -ceq 'postToolUse') { Add-TagSkillReadUsage -EventText $EventText }
        elseif ($tool.StartsWith('tag-data-privacy-', [System.StringComparison]::Ordinal)) {
            Write-TagUsageEvent -Kind 'mcp' -Name $tool.Substring(17) -Action 'called' -Outcome $outcome
        }
    }
    finally { $document.Dispose() }
}

function Add-TagSkillReadUsage {
    # Records a successful view of <profile>\skills\<name>\SKILL.md. Most agents open a skill this way.
    [CmdletBinding()]
    param([AllowEmptyString()][string]$EventText)

    if (-not (Test-TagUsageEnabled) -or $EventText.Length -gt 1048576) { return }
    $document = [System.Text.Json.JsonDocument]::Parse($EventText)
    try {
        $payload = $document.RootElement
        if ((Get-TagUsageProperty -Element $payload -Name 'toolName') -cne 'view' -or
            (Get-TagUsageOutcome -Payload $payload) -cne 'ok') { return }
        $arguments = Get-TagUsageProperty -Element $payload -Name 'toolArgs'
        $path = Get-TagUsageProperty -Element $arguments -Name 'path'
    }
    finally { $document.Dispose() }
    if ($path -isnot [string] -or -not [System.IO.Path]::IsPathFullyQualified($path)) { return }

    $profileRoot = Split-Path (Split-Path (Get-TagObserveRoot) -Parent) -Parent
    $skillsRoot = [System.IO.Path]::GetFullPath((Join-Path $profileRoot 'skills')) + '\'
    $full = [System.IO.Path]::GetFullPath($path)
    if (-not $full.StartsWith($skillsRoot, [System.StringComparison]::OrdinalIgnoreCase)) { return }
    $parts = $full.Substring($skillsRoot.Length).Split('\')
    if ($parts.Count -eq 2 -and $parts[1] -eq 'SKILL.md') {
        Write-TagUsageEvent -Kind 'skill' -Name $parts[0] -Action 'read' -Outcome 'ok'
    }
}
