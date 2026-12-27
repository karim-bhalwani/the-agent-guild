#Requires -Version 7.4
# The user's decisions about TAG Evolve cards, and the days before and after a change.
# evolve-cards.ps1 loads it. No regular expressions.

function Test-TagEvolveScope {
    # The texts that Get-TagEvolveScope gives, except 'scope unknown'.
    [CmdletBinding()]
    [OutputType([bool])]
    param([AllowNull()][object]$Scope)
    if ($Scope -isnot [string]) { return $false }
    if ($Scope -cin @('all projects', 'Python files')) { return $true }
    return [bool](Get-TagEvolveScopeProject -Scope $Scope)
}

function Get-TagEvolveScopeProject {
    # 'web-app' for 'the web-app project', otherwise ''.
    [CmdletBinding()]
    [OutputType([string])]
    param([string]$Scope)
    $ordinal = [System.StringComparison]::Ordinal
    if ($Scope.Length -le 12 -or -not $Scope.StartsWith('the ', $ordinal) -or -not $Scope.EndsWith(' project', $ordinal)) { return '' }
    $name = $Scope.Substring(4, $Scope.Length - 12)
    if (Test-TagEvolveName -Name $name) { return $name }
    return ''
}

function Read-TagEvolveDecision {
    # Throws when the file is there but not valid, so that nobody overwrites it.
    [CmdletBinding()]
    param()
    $path = [System.IO.Path]::Combine((Get-TagEvolveRoot), 'decisions.json')
    if (-not [System.IO.File]::Exists($path)) { return }
    $invalid = [System.FormatException]::new('decisions.json is not valid.')
    $data = ConvertFrom-Json -InputObject ([System.IO.File]::ReadAllText($path)) -AsHashtable -ErrorAction Stop
    if ($data -isnot [System.Collections.IDictionary] -or $data['version'] -ne 1 -or $data['decisions'] -isnot [array]) { throw $invalid }
    foreach ($item in $data['decisions']) {
        if ($item -isnot [System.Collections.IDictionary]) { throw $invalid }
        $code = $item['code']
        $known = $false
        if ($code -is [string]) { foreach ($source in 'tool', 'check', 'gate') { if (Test-TagEvolveCode -Source $source -Code $code) { $known = $true } } }
        $date = [datetime]::MinValue
        $isGate = $code -ceq 'gate/check-failed'
        if (-not $known -or $item['decision'] -cnotin @('accepted', 'dismissed') -or $item['project'] -isnot [string] -or
            ($isGate -and -not (Test-TagEvolveName -Name $item['project'])) -or (-not $isGate -and $item['project']) -or
            -not ((Test-TagEvolveScope -Scope $item['scope']) -or ($item['decision'] -ceq 'dismissed' -and $item['scope'] -ceq 'scope unknown')) -or
            $item['date'] -isnot [string] -or
            -not [datetime]::TryParseExact($item['date'], 'yyyy-MM-dd', [cultureinfo]::InvariantCulture, 'None', [ref]$date)) { throw $invalid }
        foreach ($field in 'days', 'activeDays', 'records') { if ($item[$field] -isnot [long] -or $item[$field] -lt 1) { throw $invalid } }
        if ($item['activeDays'] -lt $item['days']) { throw $invalid }
        [pscustomobject]@{
            Code = $code; Project = $item['project']; Decision = $item['decision']; Scope = $item['scope']; Date = $date
            Days = $item['days']; ActiveDays = $item['activeDays']; Records = $item['records']
        }
    }
}

function Save-TagEvolveDecision {
    # Writes a new file first, so that a stopped write cannot damage the old one.
    [CmdletBinding()]
    param([Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Decisions)
    $path = [System.IO.Path]::Combine((Get-TagEvolveRoot), 'decisions.json')
    $items = @(foreach ($item in $Decisions) {
            [ordered]@{
                code = $item.Code; project = $item.Project; decision = $item.Decision; scope = $item.Scope
                date = $item.Date.ToString('yyyy-MM-dd', [cultureinfo]::InvariantCulture); days = $item.Days; activeDays = $item.ActiveDays; records = $item.Records
            }
        })
    [System.IO.File]::WriteAllText("$path.new", (ConvertTo-Json -Depth 3 -InputObject ([ordered]@{ version = 1; decisions = $items })), [System.Text.UTF8Encoding]::new($false))
    [System.IO.File]::Move("$path.new", $path, $true)
}

function Get-TagEvolveDayCount {
    # Different days from $From to $To in the sets of one project, or of all projects.
    [CmdletBinding()]
    [OutputType([int])]
    param([AllowNull()][System.Collections.IDictionary]$DaysByProject, [string]$Scope, [datetime]$From, [datetime]$To)
    if ($null -eq $DaysByProject) { return 0 }
    $only = Get-TagEvolveScopeProject -Scope $Scope
    $days = [System.Collections.Generic.HashSet[datetime]]::new()
    foreach ($project in $DaysByProject.Keys) {
        if ($only -and $project -cne $only) { continue }
        foreach ($day in $DaysByProject[$project]) { if ($day -ge $From -and $day -le $To) { $null = $days.Add($day) } }
    }
    return $days.Count
}

function Get-TagEvolveResult {
    # Compares the days after a change with what the old rate would have given. A hint, not proof.
    [CmdletBinding()]
    param([int]$Days, [int]$ActiveDays, [int]$AfterDays, [int]$AfterActiveDays)
    # At least 5 active days, and enough of them that the old rate would have given 3 problem days.
    $needed = [math]::Max(5, [int][math]::Ceiling(3 * $ActiveDays / $Days)) - $AfterActiveDays
    $result = if ($needed -gt 0) { 'cannot tell yet' }
    elseif (2 * $AfterDays * $ActiveDays -le $Days * $AfterActiveDays) { 'better' }
    else { 'no change' }
    $text = "$result; before: $Days of $ActiveDays active days; after: $AfterDays of $AfterActiveDays"
    if ($needed -gt 0) { $text += "; about $needed more active day$(if ($needed -ne 1) { 's' }) needed" }
    return @{ Result = $result; Needed = [math]::Max(0, $needed); Text = $text }
}

function Get-TagEvolveMaintainerReport {
    # What the user may choose to send. No project names, folders, or paths.
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][pscustomobject]$Summary, [string]$Version)
    $lines = [System.Collections.Generic.List[string]]::new()
    foreach ($line in @(
            '# TAG Evolve report for the maintainer', '', "TAG version: $Version", "Active days in days 1-30, 31-60, 61-90: $($Summary.RecordedDays -join ', ')", ''
            'This file has no project names, folders, or paths. It was not sent anywhere.', ''
            '| Code | Days in the last 30 | Records in the last 30 | Days 1-30 | Days 31-60 | Days 61-90 | Decision | Result |'
            '| --- | --- | --- | --- | --- | --- | --- | --- |')) { $lines.Add($line) }
    $decisions = @{}
    foreach ($item in $Summary.Accepted) {
        $where = if (Get-TagEvolveScopeProject -Scope $item.Scope) { 'one project' } else { $item.Scope }
        $decisions["$($item.Code)|$($item.Project)"] = "accepted, $where | $($item.Text)"
    }
    foreach ($item in $Summary.Dismissed) { $decisions["$($item.Code)|$($item.Project)"] = 'dismissed | ' }
    foreach ($card in $Summary.All) {
        $key = "$($card.Code)|$($card.Project)"
        $decision = if ($decisions.ContainsKey($key)) { $decisions[$key] } else { ' | ' }
        $decisions.Remove($key)
        $lines.Add("| $($card.Code) | $($card.Days) | $($card.Records) | $($card.Blocks -join ' | ') | $decision |")
    }
    # Decisions about problems that have no record left.
    foreach ($key in $decisions.Keys | Sort-Object) { $lines.Add("| $($key.Substring(0, $key.IndexOf('|'))) | 0 | 0 | 0 | 0 | 0 | $($decisions[$key]) |") }
    $lines.Add('')
    $lines.Add('Results are hints. They show what happened, not why.')
    return ($lines -join "`n") + "`n"
}
