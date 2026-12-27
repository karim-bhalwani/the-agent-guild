#Requires -Version 7.4
# Turns TAG Evolve records into cards for tag-evolve.ps1 and tag-observe.ps1. Hooks do not load this file.
# It needs observe.ps1 and evolve.ps1 to be loaded first, and it uses no regular expressions.
. (Join-Path $PSScriptRoot 'evolve-decisions.ps1')

function Get-TagEvolveFile {
    # The day files, oldest first. Other files in the folder are left alone.
    [CmdletBinding()]
    param()
    $folder = [System.IO.DirectoryInfo]::new((Get-TagEvolveRoot))
    if (-not $folder.Exists) { return }
    foreach ($file in $folder.GetFiles('evolve-*.jsonl') | Sort-Object Name) {
        $day = [datetime]::MinValue
        if ($file.Name.Length -eq 21 -and
            [datetime]::TryParseExact($file.Name.Substring(7, 8), 'yyyyMMdd', [cultureinfo]::InvariantCulture, 'None', [ref]$day)) {
            [pscustomobject]@{ Day = $day; File = $file }
        }
    }
}

function Invoke-TagEvolvePrune {
    # Keeps 90 days and 10 MB; the oldest day goes first.
    [CmdletBinding(SupportsShouldProcess)]
    param([datetime]$Now = [datetime]::UtcNow)
    $files = @(Get-TagEvolveFile)
    $total = [long]0
    foreach ($item in $files) { $total += $item.File.Length }
    foreach ($item in $files) {
        if ($item.Day -ge $Now.Date.AddDays(-90) -and $total -le 10MB) { continue }
        if ($PSCmdlet.ShouldProcess($item.File.FullName, 'Delete Evolve record file')) {
            $total -= $item.File.Length
            $item.File.Delete()
        }
    }
}

function Get-TagEvolveDescription {
    # What happened, as a fact. It does not guess a cause.
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][string]$Code)
    $texts = @{
        'view/parent-missing' = 'Copilot tried to open a path in a folder that does not exist.'
        'view/file-missing' = 'Copilot tried to open a file that does not exist, in a folder that does.'
        'view/range-on-existing-file' = 'Opening a range of lines failed, and the file exists.'
        'view/file-present' = 'Opening a file or folder failed, and it exists.'
        'view/other' = 'Opening a file failed, and TAG could not check the path.'
        'edit/parent-missing' = 'Copilot tried to edit a file in a folder that does not exist.'
        'edit/file-missing' = 'Copilot tried to edit a file that does not exist, in a folder that does.'
        'edit/file-present' = 'An edit failed, and the file exists.'
        'edit/other' = 'An edit failed, and TAG could not check the path.'
        'create/parent-missing' = 'Creating a file failed, and its folder does not exist.'
        'create/file-present' = 'Creating a file failed, and a file with that name exists.'
        'create/other' = 'Creating a file failed for another reason.'
        'apply_patch/failed' = 'Applying a patch failed.'
        'powershell/failed' = 'The terminal tool itself failed. A command that ends with an error does not count.'
        'skill/failed' = 'Loading a skill failed.'
        'mcp/failed' = 'A call to the TAG data privacy server failed or was refused.'
        'other/failed' = 'Another tool failed. TAG does not record its name.'
        'check/syntax' = 'A changed PowerShell or JSON file had a syntax error.'
        'check/secret' = 'A changed file seemed to hold a credential.'
        'check/local-links' = 'A changed Markdown file had a link to a file that does not exist.'
        'check/skill-contract' = 'Copilot would not load a skill after a change to it.'
        'ruff/invalid-syntax' = 'A changed Python file had a syntax error.'
        'gate/check-failed' = 'The check that you registered for this project failed when Copilot wanted to stop.'
    }
    if ($texts.ContainsKey($Code)) { return $texts[$Code] }
    return "Ruff found $($Code.Substring($Code.IndexOf('/') + 1)) in a changed Python file."
}

function Get-TagEvolveScope {
    # Where a fix would belong. $Projects holds the days per project in the last 30 days.
    [CmdletBinding()]
    [OutputType([string])]
    param([string]$Code, [System.Collections.IDictionary]$Projects)
    $named = @($Projects.Keys | Where-Object { $_ -cne 'unnamed' } | Sort-Object { -$Projects[$_] })
    if (-not $named.Count) { return 'scope unknown' }
    $others = 0
    foreach ($name in $named | Select-Object -Skip 1) { $others += $Projects[$name] }
    if ($named.Count -eq 1 -or ($Projects[$named[0]] -ge 3 -and $others -le 1)) { return "the $($named[0]) project" }
    if ($Code.StartsWith('ruff/', [System.StringComparison]::Ordinal)) { return 'Python files' }
    return 'all projects'
}

function Get-TagEvolveSummary {
    # The cards, and the days per block of 30 UTC days. A card counts days, because many failures on one day are one problem.
    [CmdletBinding()]
    param([datetime]$Now = [datetime]::UtcNow)
    $groups = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
    $recorded = @(foreach ($i in 0..2) { , [System.Collections.Generic.HashSet[datetime]]::new() })
    $active = @(foreach ($i in 0..2) { , [System.Collections.Generic.HashSet[datetime]]::new() })
    # All days with a record, per project: the active days for before-and-after results.
    $activity = @{}
    $malformed = 0
    foreach ($item in Get-TagEvolveFile) {
        if ($item.Day -lt $Now.Date.AddDays(-90)) { continue }
        foreach ($line in [System.IO.File]::ReadLines($item.File.FullName)) {
            try {
                $record = [System.Text.Json.JsonSerializer]::Deserialize[System.Collections.Generic.Dictionary[string, object]]($line)
                $code = [string]$record['code']
                $project = [string]$record['project']
                if (-not (Test-TagEvolveCode -Source ([string]$record['source']) -Code $code) -or -not (Test-TagEvolveName -Name $project)) {
                    throw [System.FormatException]::new()
                }
                $day = [datetime]::Parse([string]$record['ts'], [cultureinfo]::InvariantCulture, 'RoundtripKind').ToUniversalTime().Date
            }
            catch {
                $malformed++
                continue
            }
            $age = ($Now.Date - $day).Days
            if ($age -ge 90) { continue }
            $block = [int][math]::Max(0, [math]::Floor($age / 30))
            $null = $recorded[$block].Add($day)
            if (-not $activity.ContainsKey($project)) { $activity[$project] = [System.Collections.Generic.HashSet[datetime]]::new() }
            $null = $activity[$project].Add($day)
            if ($code -ceq 'session/start') { $null = $active[$block].Add($day); continue }
            # Each project has its own check, so its failures are not one problem.
            $owner = if ($code -ceq 'gate/check-failed') { $project } else { '' }
            $group = $null
            if (-not $groups.TryGetValue("$code|$owner", [ref]$group)) {
                $group = @{ Code = $code; Project = $owner; Records = 0; Projects = @{}; DayProjects = @{}; Blocks = @(foreach ($i in 0..2) { , [System.Collections.Generic.HashSet[datetime]]::new() }) }
                $groups["$code|$owner"] = $group
            }
            $null = $group.Blocks[$block].Add($day)
            if (-not $group.DayProjects.ContainsKey($project)) { $group.DayProjects[$project] = [System.Collections.Generic.HashSet[datetime]]::new() }
            $null = $group.DayProjects[$project].Add($day)
            if ($block -eq 0) {
                $group.Records++
                if (-not $group.Projects.ContainsKey($project)) { $group.Projects[$project] = [System.Collections.Generic.HashSet[datetime]]::new() }
                $null = $group.Projects[$project].Add($day)
            }
        }
    }
    $cards = foreach ($group in $groups.Values) {
        $projects = [ordered]@{}
        foreach ($name in $group.Projects.Keys | Sort-Object { -$group.Projects[$_].Count }, { $_ }) { $projects[$name] = $group.Projects[$name].Count }
        [pscustomobject]@{
            Code = $group.Code
            Project = $group.Project
            Label = if ($group.Project) { "$($group.Code) in $($group.Project)" } else { $group.Code }
            # The rest of an accept, dismiss, or forget command.
            Target = if ($group.Project) { "$($group.Code) -Name $($group.Project)" } else { $group.Code }
            DaysByProject = $group.DayProjects
            Description = Get-TagEvolveDescription -Code $group.Code
            Days = $group.Blocks[0].Count
            Records = $group.Records
            Projects = $projects
            Scope = Get-TagEvolveScope -Code $group.Code -Projects $projects
            Blocks = @($group.Blocks | ForEach-Object { $_.Count })
        }
    }
    $cards = @($cards | Sort-Object @{ Expression = 'Days'; Descending = $true }, @{ Expression = 'Records'; Descending = $true }, Code, Project)
    $decisionsValid = $true
    $decisions = @()
    try { $decisions = @(Read-TagEvolveDecision) } catch { $decisionsValid = $false }
    $decided = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    $accepted = [System.Collections.Generic.List[object]]::new()
    $dismissed = [System.Collections.Generic.List[object]]::new()
    foreach ($decision in $decisions) {
        if ($decision.Decision -ceq 'dismissed') {
            # A dismissed card can return after 90 days.
            if (($Now.Date - $decision.Date).Days -ge 90) { continue }
            $dismissed.Add($decision)
        }
        else {
            $group = $null
            $null = $groups.TryGetValue("$($decision.Code)|$($decision.Project)", [ref]$group)
            $range = @{ Scope = $decision.Scope; From = $decision.Date.AddDays(1); To = $Now.Date }
            $after = Get-TagEvolveDayCount -DaysByProject $(if ($group) { $group.DayProjects }) @range
            $afterActive = Get-TagEvolveDayCount -DaysByProject $activity @range
            $result = Get-TagEvolveResult -Days $decision.Days -ActiveDays $decision.ActiveDays -AfterDays $after -AfterActiveDays $afterActive
            $accepted.Add([pscustomobject]@{
                    Code = $decision.Code
                    Project = $decision.Project
                    Label = if ($decision.Project) { "$($decision.Code) in $($decision.Project)" } else { $decision.Code }
                    Description = Get-TagEvolveDescription -Code $decision.Code
                    Scope = $decision.Scope
                    Date = $decision.Date.ToString('yyyy-MM-dd', [cultureinfo]::InvariantCulture)
                    Days = $decision.Days
                    ActiveDays = $decision.ActiveDays
                    AfterDays = $after
                    AfterActiveDays = $afterActive
                    Result = $result.Result
                    Needed = $result.Needed
                    Text = $result.Text
                })
        }
        $null = $decided.Add("$($decision.Code)|$($decision.Project)")
    }
    $open = @($cards | Where-Object { -not $decided.Contains("$($_.Code)|$($_.Project)") })
    [pscustomobject]@{
        Ready = @($open | Where-Object { $_.Days -ge 3 })
        Watching = @($open | Where-Object { $_.Days -in 1, 2 })
        Accepted = $accepted.ToArray()
        Dismissed = $dismissed.ToArray()
        DecisionsValid = $decisionsValid
        Activity = $activity
        All = $cards
        RecordedDays = @($recorded | ForEach-Object { $_.Count })
        ActiveDays = @($active | ForEach-Object { $_.Count })
        Malformed = $malformed
    }
}

function Get-TagEvolveCount {
    # '1 day', '3 days'.
    [CmdletBinding()]
    [OutputType([string])]
    param([int]$Count, [string]$Word)
    return "$Count $Word$(if ($Count -ne 1) { 's' })"
}

function Get-TagEvolveCardText {
    # The numbers of one card. The report and the list print it, and the dashboard shows the same values.
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][pscustomobject]$Card)
    $projects = @($Card.Projects.Keys | ForEach-Object { "$($_): $($Card.Projects[$_])" }) -join ', '
    return "$(Get-TagEvolveCount $Card.Days 'day'), $(Get-TagEvolveCount $Card.Records 'record'); days per project: $projects; suggested scope: $($Card.Scope); days 1-30 | 31-60 | 61-90: $($Card.Blocks -join ' | ')"
}
