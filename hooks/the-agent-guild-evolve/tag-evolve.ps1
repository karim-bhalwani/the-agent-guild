#Requires -Version 7.4
# TAG Evolve: the user's commands. The command guard stops the agent from running those that change something.
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory, Position = 0)]
    [ValidateSet('status', 'list', 'enable', 'disable', 'project', 'accept', 'dismiss', 'forget', 'report', 'clear')]
    [string]$Command,
    [Parameter(Position = 1)]
    # 'list', 'add' or 'remove' for project; the code of the card for accept, dismiss and forget.
    [string]$Action,
    [string]$Name,
    [string]$Root,
    [string]$Scope,
    [switch]$Json,
    [switch]$ForMaintainer
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$utf8 = [System.Text.UTF8Encoding]::new($false)

function Exit-EvolveCommand {
    # Ends the command with a message for the user.
    [CmdletBinding()]
    param([string]$Message)
    [Console]::Error.WriteLine($Message)
    exit 1
}

function Get-EvolveVersion {
    [CmdletBinding()]
    param([string]$ProfileRoot)
    $path = [System.IO.Path]::Combine($ProfileRoot, '.the-agent-guild-version')
    if ([System.IO.File]::Exists($path)) {
        foreach ($line in [System.IO.File]::ReadAllLines($path)) {
            $version = $null
            if ($line.StartsWith('version=', [System.StringComparison]::Ordinal) -and [version]::TryParse($line.Substring(8).Trim(), [ref]$version)) { return "$version" }
        }
    }
    return 'unknown'
}

function Save-EvolveProject {
    # Writes a new file first, so that a stopped write cannot damage the old one.
    [CmdletBinding()]
    param([object[]]$Projects)
    $null = [System.IO.Directory]::CreateDirectory($evolveRoot)
    $path = [System.IO.Path]::Combine($evolveRoot, 'projects.json')
    $items = @($Projects | ForEach-Object { [ordered]@{ root = $_.Root; name = $_.Name } })
    $text = ConvertTo-Json -InputObject ([ordered]@{ version = 1; projects = $items }) -Depth 3
    [System.IO.File]::WriteAllText("$path.new", $text, $utf8)
    [System.IO.File]::Move("$path.new", $path, $true)
}

try {
    $hooksRoot = [System.IO.Path]::GetDirectoryName($PSScriptRoot)
    . (Join-Path $hooksRoot 'the-agent-guild-observe' 'observe.ps1')
    . (Join-Path $PSScriptRoot 'evolve.ps1')
    . (Join-Path $PSScriptRoot 'evolve-cards.ps1')
    $evolveRoot = Get-TagEvolveRoot
    $enabledPath = Join-Path $evolveRoot 'enabled'
    $profileRoot = [System.IO.Path]::GetDirectoryName([System.IO.Path]::GetDirectoryName($evolveRoot))
    $profileHooks = Join-Path $profileRoot 'hooks'
    $registration = Join-Path $profileHooks 'the-agent-guild-evolve.json'
    # Not named .json: VS Code also loads .json files in subfolders of hooks.
    $template = Join-Path $PSScriptRoot 'evolve-registration.json.template'
    $files = @(foreach ($item in Get-TagEvolveFile) { $item.File })
    $projects = $null
    if ($Command -in 'status', 'project') {
        try { $projects = @(Read-TagEvolveProject) }
        catch { if ($Command -ceq 'project') { Exit-EvolveCommand "projects.json is not valid, so nothing was changed. Correct or delete it: $evolveRoot" } }
    }

    # accept, dismiss, and forget: which card, and the decisions about the others.
    if ($Command -in 'accept', 'dismiss', 'forget') {
        if (-not $Action) { Exit-EvolveCommand "Give the code of a card, for example: tag-evolve.ps1 $Command view/file-missing" }
        $isGate = $Action -ceq 'gate/check-failed'
        if ($isGate -and -not (Test-TagEvolveName -Name $Name)) { Exit-EvolveCommand 'Each project has its own card for this code. Add -Name with the project.' }
        $owner = if ($isGate) { $Name } else { '' }
        try { $decisions = @(Read-TagEvolveDecision) }
        catch { Exit-EvolveCommand "decisions.json is not valid, so nothing was changed. Correct or delete it: $evolveRoot" }
        $mine = @($decisions | Where-Object { $_.Code -ceq $Action -and $_.Project -ceq $owner })
        $others = @($decisions | Where-Object { $_.Code -cne $Action -or $_.Project -cne $owner })
    }

    switch ($Command) {
        'status' {
            if (-not [System.IO.File]::Exists($enabledPath)) { 'Evolve: off; turn it on with enable' }
            else {
                $since = [datetime]::MinValue
                $known = [datetime]::TryParse([System.IO.File]::ReadAllText($enabledPath), [cultureinfo]::InvariantCulture, 'RoundtripKind', [ref]$since)
                $sinceText = if ($known) { $since.ToUniversalTime().ToString('yyyy-MM-dd HH:mm', [cultureinfo]::InvariantCulture) + ' UTC' } else { 'an unknown date' }
                if (Test-TagEvolveEnabled) { "Evolve: on since $sinceText" }
                else { "Evolve: paused, because Observe collection is off; on since $sinceText" }
                if (-not [System.IO.File]::Exists($registration)) { 'Its hook is not registered; run enable again' }
            }
            $size = [long]0
            foreach ($file in $files) { $size += $file.Length }
            "Record files: $($files.Count); size: $size bytes"
            if ($null -eq $projects) { 'Named projects: projects.json is not valid' }
            else { "Named projects: $(@($projects | Select-Object -ExpandProperty Name -Unique).Count)" }
        }
        'list' {
            Invoke-TagEvolvePrune
            $summary = Get-TagEvolveSummary
            if ($Json) {
                $toData = {
                    [ordered]@{
                        code = $_.Code; project = $_.Project; description = $_.Description; days = $_.Days; records = $_.Records
                        projects = $_.Projects; scope = $_.Scope; blocks = $_.Blocks
                    }
                }
                $toDecision = {
                    [ordered]@{
                        code = $_.Code; project = $_.Project; scope = $_.Scope; date = $_.Date; result = $_.Result; days = $_.Days; activeDays = $_.ActiveDays
                        afterDays = $_.AfterDays; afterActiveDays = $_.AfterActiveDays; needed = $_.Needed
                    }
                }
                ConvertTo-Json -Depth 4 -InputObject ([ordered]@{
                        version = 1; ready = @($summary.Ready | ForEach-Object $toData); watching = @($summary.Watching | ForEach-Object $toData)
                        accepted = @($summary.Accepted | ForEach-Object $toDecision)
                        dismissed = @($summary.Dismissed | ForEach-Object { [ordered]@{ code = $_.Code; project = $_.Project } })
                        activeDays = $summary.ActiveDays; malformed = $summary.Malformed; decisionsValid = $summary.DecisionsValid
                    })
                return
            }
            if (-not [System.IO.File]::Exists($enabledPath)) { 'Evolve is off, so nothing new is recorded.' }
            if ($summary.Malformed) { "$($summary.Malformed) malformed lines skipped" }
            if (-not $summary.DecisionsValid) { "decisions.json is not valid, so your decisions are not shown. Correct or delete it: $evolveRoot" }
            if ($summary.Accepted.Count) {
                ''
                'Accepted: days with the problem before and after your change'
                foreach ($item in $summary.Accepted) { "- $($item.Label): $($item.Text)"; "  $($item.Description) Scope: $($item.Scope). Accepted $($item.Date)." }
            }
            if ($summary.Dismissed.Count) { ''; "$($summary.Dismissed.Count) dismissed: $(@($summary.Dismissed | ForEach-Object { if ($_.Project) { "$($_.Code) in $($_.Project)" } else { $_.Code } }) -join ', ')" }
            if (-not ($summary.Ready.Count + $summary.Watching.Count)) { 'No problem has come back yet in the last 30 days.'; return }
            foreach ($part in @(@{ Title = 'Ready: seen on 3 or more days in the last 30'; Cards = $summary.Ready }, @{ Title = 'Watching: seen on 1 or 2 days'; Cards = $summary.Watching })) {
                if (-not $part.Cards.Count) { continue }
                ''
                $part.Title
                foreach ($card in $part.Cards) {
                    "- $($card.Label): $($card.Description)"
                    "  $(Get-TagEvolveCardText -Card $card)"
                    if ($card.Days -ge 3) { "  For help with a fix, type this in Copilot: /evolve $($card.Code)"; "  When you have changed something: tag-evolve.ps1 accept $($card.Target)"; "  To hide it for 90 days: tag-evolve.ps1 dismiss $($card.Target)" }
                }
            }
            ''
            'Seen often does not mean important.'
            if (@($summary.Ready + $summary.Watching | Where-Object { $_.Projects.Contains('unnamed') }).Count) {
                'Some records say "unnamed". Run tag-evolve.ps1 project add -Name my-project in a project folder. Older records keep "unnamed".'
            }
        }
        'enable' {
            if ($PSCmdlet.ShouldProcess($enabledPath, 'Record problems that come back')) {
                [System.IO.File]::Copy($template, $registration, $true)
                $null = [System.IO.Directory]::CreateDirectory($evolveRoot)
                if (-not [System.IO.File]::Exists($enabledPath)) {
                    [System.IO.File]::WriteAllText($enabledPath, [datetime]::UtcNow.ToString('o', [cultureinfo]::InvariantCulture), $utf8)
                }
                'TAG Evolve is on. It records fixed codes for failed tool calls and failed checks, with the time and'
                'the project name that you choose. It does not record prompts, commands, file names, or error text.'
                'It starts with your next Copilot session.'
                "Records stay in $evolveRoot for up to 90 days. Nothing is uploaded."
                'Name a project now, because older records cannot be named later. Run this in its folder:'
                '  tag-evolve.ps1 project add -Name my-project'
                'Turn it off with disable. Existing records stay until they expire or you run clear.'
                if (-not (Test-TagObserveEnabled)) { 'Nothing is recorded yet, because Observe collection is off. Turn it on with tag-observe.ps1 enable.' }
            }
        }
        'disable' {
            if ($PSCmdlet.ShouldProcess($enabledPath, 'Stop recording problems that come back')) {
                foreach ($path in $registration, $enabledPath) { if ([System.IO.File]::Exists($path)) { [System.IO.File]::Delete($path) } }
                'TAG Evolve is off. Existing records and project names were kept.'
            }
        }
        { $_ -in 'accept', 'dismiss' } {
            $summary = Get-TagEvolveSummary
            # An accepted card is not in Ready any more, but the user can start its measurement again.
            $card = @($summary.All | Where-Object { $_.Code -ceq $Action -and $_.Project -ceq $owner -and $_.Days -ge 3 }) | Select-Object -First 1
            if ($Command -ceq 'dismiss' -and $mine.Count -and $mine[0].Decision -ceq 'accepted') { Exit-EvolveCommand "You accepted $Action. To dismiss it, forget it first." }
            if (-not $card) { Exit-EvolveCommand "$Action is not a ready card. See tag-evolve.ps1 list." }
            $chosen = $card.Scope
            $from = [datetime]::UtcNow.Date.AddDays(-29)
            $today = [datetime]::UtcNow.Date
            if ($Command -ceq 'accept') {
                if ($Scope) {
                    $chosen = switch -CaseSensitive ($Scope) { 'all' { 'all projects' } 'python' { 'Python files' } default { "the $Scope project" } }
                }
                elseif ($chosen -ceq 'scope unknown') { Exit-EvolveCommand 'TAG does not know where this belongs, because no project has a name. Add -Scope all, -Scope python, or -Scope with a project name.' }
            }
            $range = @{ Scope = $chosen; From = $from; To = $today }
            $days = if ($chosen -ceq 'scope unknown' -or (Test-TagEvolveScope -Scope $chosen)) { Get-TagEvolveDayCount -DaysByProject $card.DaysByProject @range } else { 0 }
            if (-not $days) { Exit-EvolveCommand 'That project has no record of this problem in the last 30 days.' }
            if ($PSCmdlet.ShouldProcess($card.Label, "Save the decision '$Command'")) {
                $decision = [pscustomobject]@{
                    Code = $card.Code; Project = $owner; Decision = "$($Command)ed"; Scope = $chosen; Date = $today
                    Days = $days; ActiveDays = Get-TagEvolveDayCount -DaysByProject $summary.Activity @range; Records = $card.Records
                }
                Save-TagEvolveDecision -Decisions ($others + $decision)
                if ($Command -ceq 'accept') {
                    "Accepted $($card.Label) for $chosen. TAG changed nothing else: make your change today, in an instruction, a skill, or a check."
                    'From tomorrow, list shows the days before and after. Run accept again if you make the change later.'
                }
                else { "Dismissed $($card.Label). It can return after 90 days. To bring it back now: tag-evolve.ps1 forget $($card.Target)" }
            }
        }
        'forget' {
            if (-not $mine.Count) { Exit-EvolveCommand "There is no decision about $Action." }
            if ($PSCmdlet.ShouldProcess($Action, 'Forget this decision')) {
                Save-TagEvolveDecision -Decisions $others
                "The decision about $Action is forgotten. A change that you made yourself stays."
            }
        }
        'report' {
            if (-not $ForMaintainer) { Exit-EvolveCommand 'Use report -ForMaintainer for a file that you can send, or list to see your cards.' }
            $text = Get-TagEvolveMaintainerReport -Summary (Get-TagEvolveSummary) -Version (Get-EvolveVersion -ProfileRoot $profileRoot)
            $folder = Join-Path $evolveRoot 'reports'
            $path = Join-Path $folder "evolve-report-$([datetime]::UtcNow.ToString('yyyyMMdd', [cultureinfo]::InvariantCulture)).md"
            if ($PSCmdlet.ShouldProcess($path, 'Write the report')) {
                $null = [System.IO.Directory]::CreateDirectory($folder)
                [System.IO.File]::WriteAllText($path, $text, $utf8)
                $path
                'Nothing was sent. Read the file first, and send it only if you want to.'
            }
        }
        'project' {
            if (-not $Action) { $Action = 'list' }
            if ($Action -cnotin @('list', 'add', 'remove')) { Exit-EvolveCommand 'Use project list, project add, or project remove.' }
            if ($Action -ceq 'list') {
                if (-not $projects.Count) { 'No named projects. Records say "unnamed" until you run project add.' }
                foreach ($group in $projects | Group-Object Name | Sort-Object Name) { "$($group.Name): $($group.Count) folder$(if ($group.Count -ne 1) { 's' })" }
                return
            }
            if (-not (Test-TagEvolveName -Name $Name)) { Exit-EvolveCommand 'Give a -Name of 1 to 32 lower-case letters (a-z), digits, or hyphens.' }
            $folder = ''
            if ($Root -or $Action -ceq 'add') {
                $folder = [System.IO.Path]::TrimEndingDirectorySeparator([System.IO.Path]::GetFullPath($(if ($Root) { $Root } else { '.' }), (Get-Location -PSProvider FileSystem).ProviderPath))
            }
            if ($Action -ceq 'add') {
                if (-not [System.IO.Directory]::Exists($folder)) { Exit-EvolveCommand 'That folder does not exist.' }
                if ($PSCmdlet.ShouldProcess($folder, "Name this project $Name")) {
                    $others = @($projects | Where-Object { $_.Root -ne $folder })
                    Save-EvolveProject -Projects ($others + [pscustomobject]@{ Root = $folder; Name = $Name })
                    "Records from $folder now say $Name. Older records are not changed."
                }
                return
            }
            $left = @($projects | Where-Object { $_.Name -cne $Name -or ($folder -and $_.Root -ne $folder) })
            if ($left.Count -eq $projects.Count) { Exit-EvolveCommand "There is no project named $Name$(if ($folder) { ' in that folder' })." }
            if ($PSCmdlet.ShouldProcess($Name, 'Remove this project name')) {
                Save-EvolveProject -Projects $left
                "$Name was removed. Records that already have this name keep it."
            }
        }
        'clear' {
            if (-not $files.Count) { 'There are no Evolve records.'; return }
            if (-not $PSCmdlet.ShouldProcess($evolveRoot, "Delete $($files.Count) Evolve record files")) { return }
            # -Confirm already asked, and -Confirm:$false is the user's answer.
            if (-not $PSBoundParameters.ContainsKey('Confirm') -and
                -not $PSCmdlet.ShouldContinue("Delete all $($files.Count) Evolve record files? This cannot be undone.", 'TAG Evolve')) { return }
            foreach ($file in $files) { $file.Delete() }
            "Deleted $($files.Count) record files. The switch and the project names were kept."
        }
    }
}
catch {
    [Console]::Error.WriteLine("TAG Evolve failed: $($_.Exception.GetType().Name)")
    exit 1
}
